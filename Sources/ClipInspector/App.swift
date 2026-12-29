#if os(macOS)
  import SwiftUI
  import AVKit
  let defaults = UserDefaults.standard
  func copyText(_ s: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(s, forType: .string)
  }
  @MainActor final class Browser: ObservableObject {
    @Published var folder: URL?
    @Published var recent = defaults.stringArray(forKey: "recent") ?? []
    @Published var dirs: [URL] = []
    @Published var rows: [Clip] = []
    @Published var selection: URL?
    @Published var query = ""
    @Published var message = "打开文件夹，或把视频拖到这里"
    @Published var version = ""
    @Published var player: AVPlayer?
    @Published var playback = ""
    @Published var back: [URL] = []
    @Published var forward: [URL] = []
    var work: Task<Void, Never>?, extra: Task<Void, Never>?, preview: Task<Void, Never>?
    var inputs = [URL: Input]()
    var engine: Engine { Engine(custom: defaults.string(forKey: "tool") ?? "") }
    var current: Clip? { rows.first { $0.id == selection } }
    func choose() {
      let p = NSOpenPanel()
      p.canChooseDirectories = true
      p.canChooseFiles = true
      if p.runModal() == .OK, let u = p.url { open(u) }
    }
    func check() async -> String {
      do {
        return String(decoding: try await engine.run(["-ver"]), as: UTF8.self).trimmingCharacters(
          in: .whitespacesAndNewlines)
      } catch { return error.localizedDescription }
    }
    func open(_ url: URL, history: Bool = true, force: Bool = false) {
      guard url.isFileURL else { return }
      work?.cancel()
      extra?.cancel()
      extra = nil
      stop()
      selection = nil
      rows = []
      dirs = []
      inputs = [:]
      query = ""
      message = "正在扫描…"
      work = Task {
        let scanTask = Task.detached { () throws -> (URL, [URL], [Input]) in
          let dir =
            try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
            ? url : url.deletingLastPathComponent()
          let result = try scan(dir)
          return (dir, result.0, result.1)
        }
        do {
          let (dir, sub, list) = try await withTaskCancellationHandler(
            operation: { try await scanTask.value }, onCancel: { scanTask.cancel() })
          try Task.checkCancellation()
          if history, let folder, folder != dir {
            back.append(folder)
            forward = []
          }
          folder = dir
          dirs = sub
          recent = [dir.path] + Array(recent.filter { $0 != dir.path }.prefix(9))
          defaults.set(recent, forKey: "recent")
          inputs = Dictionary(uniqueKeysWithValues: list.map { ($0.url, $0) })
          rows = list.map { Clip(id: $0.url) }
          selection = list.first { $0.url.path == url.path }?.url ?? list.first?.url
          message = list.isEmpty ? "没有支持的视频文件" : "正在读取…"
          let v = await check()
          let e = engine
          try Task.checkCancellation()
          version = v
          var todo = Array(list.indices)
          await withTaskGroup(of: (Int, Clip).self) { tasks in
            var active = 0
            var done = 0
            while !Task.isCancelled && (!todo.isEmpty || active > 0) {
              while active < 2 && !todo.isEmpty {
                let i = todo.remove(at: todo.firstIndex { list[$0].url == selection } ?? 0)
                rows[i].status = "读取中…"
                active += 1
                tasks.addTask {
                  do {
                    return (
                      i,
                      try await readClip(list[i], engine: e, version: v, deep: false, force: force)
                    )
                  } catch {
                    return (
                      i, Clip(id: list[i].url, status: "读取失败 · " + error.localizedDescription)
                    )
                  }
                }
              }
              guard let (i, c) = await tasks.next(), !Task.isCancelled else { break }
              rows[i] = c
              active -= 1
              done += 1
              message = "已处理 \(done) / \(list.count)"
            }
          }
        } catch { if !Task.isCancelled { message = error.localizedDescription } }
      }
    }
    func refresh() { if let folder { open(folder, history: false, force: true) } }
    func go(_ previous: Bool) {
      guard let folder else { return }
      if previous, let u = back.popLast() {
        forward.append(folder)
        open(u, history: false)
      } else if !previous, let u = forward.popLast() {
        back.append(folder)
        open(u, history: false)
      }
    }
    func inspect() {
      guard let id = selection, let input = inputs[id],
        let i = rows.firstIndex(where: { $0.id == id }), extra == nil
      else { return }
      rows[i].status = "深度读取中…"
      extra = Task {
        do {
          let c = try await readClip(
            input, engine: engine, version: version, deep: true, force: true)
          if !Task.isCancelled { rows[i] = c }
        } catch { if !Task.isCancelled { rows[i].status = error.localizedDescription } }
        if !Task.isCancelled { extra = nil }
      }
    }
    func stop() {
      preview?.cancel()
      player?.pause()
      player = nil
      playback = ""
    }
    func play() {
      if let p = player {
        if p.rate == 0 { p.play() } else { p.pause() }
        return
      }
      guard let u = selection else { return }
      preview = Task {
        let a = AVURLAsset(url: u)
        let ok = try? await a.load(.isPlayable)
        guard !Task.isCancelled else { return }
        if ok == true {
          player = AVPlayer(playerItem: AVPlayerItem(asset: a))
          player?.play()
        } else {
          playback = "系统无法预览此视频，仍可查看元数据"
        }
      }
    }
  }
  @MainActor struct GridView: NSViewRepresentable {
    @ObservedObject var model: Browser
    func makeCoordinator() -> Coordinator { Coordinator(model) }
    func makeNSView(context: Context) -> NSScrollView {
      let scroll = NSScrollView()
      let table = NSTableView()
      table.columnAutoresizingStyle = .noColumnAutoresizing
      table.usesAlternatingRowBackgroundColors = true
      table.allowsColumnReordering = true
      table.allowsColumnResizing = true
      let menu = NSMenu()
      let names = [
        "缩略图", "文件名", "相机型号", "拍摄时间", "时长", "回放 fps", "拍摄 fps", "快门", "ISO", "光圈", "焦距", "状态", "品牌",
        "镜头", "白平衡", "色温", "快门角度", "编码", "分辨率", "大小", "修改",
      ]
      for (i, name) in names.enumerated() {
        let col = NSTableColumn(identifier: .init(name))
        col.title = name
        col.width = ["文件名", "拍摄时间", "状态"].contains(name) ? 182 : 118
        col.isHidden = i == 0 || i >= 12
        if i > 0 { col.sortDescriptorPrototype = NSSortDescriptor(key: name, ascending: true) }
        table.addTableColumn(col)
        let item = menu.addItem(
          withTitle: name, action: #selector(Coordinator.toggle(_:)), keyEquivalent: "")
        item.target = context.coordinator
        item.representedObject = col
      }
      table.headerView?.menu = menu
      table.autosaveName = "ClipColumns"
      table.autosaveTableColumns = true
      context.coordinator.table = table
      for item in menu.items {
        item.state = (item.representedObject as? NSTableColumn)?.isHidden == true ? .off : .on
      }
      table.sortDescriptors = [
        NSSortDescriptor(
          key: defaults.string(forKey: "sort") ?? "文件名", ascending: !defaults.bool(forKey: "desc"))
      ]
      table.delegate = context.coordinator
      table.dataSource = context.coordinator
      scroll.documentView = table
      scroll.hasVerticalScroller = true
      scroll.hasHorizontalScroller = true
      return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) { context.coordinator.reload() }
    @MainActor class Coordinator: NSObject, NSTableViewDelegate, NSTableViewDataSource {
      let model: Browser
      weak var table: NSTableView?
      var data: [Clip] = []
      var updating = false
      init(_ model: Browser) { self.model = model }
      @objc func toggle(_ sender: NSMenuItem) {
        guard let col = sender.representedObject as? NSTableColumn else { return }
        col.isHidden.toggle()
        sender.state = col.isHidden ? .off : .on
        reload()
      }
      func reload() {
        guard let table else { return }
        updating = true
        defer { updating = false }
        let d = table.sortDescriptors.first
        let key = d?.key ?? "文件名"
        data = model.rows.filter {
          model.query.isEmpty || $0.search.localizedCaseInsensitiveContains(model.query)
            || $0.id.lastPathComponent.localizedCaseInsensitiveContains(model.query)
        }
        data.sort { a, b in
          let x = a.fields[key]?.n
          let y = b.fields[key]?.n
          if (x == nil) != (y == nil) { return x != nil }
          let cmp =
            x != nil && x != y
            ? (x! < y! ? ComparisonResult.orderedAscending : .orderedDescending)
            : a[key].localizedStandardCompare(b[key])
          return cmp == (d?.ascending == false ? .orderedDescending : .orderedAscending)
        }
        table.rowHeight =
          table.tableColumns.contains { $0.title == "缩略图" && !$0.isHidden } ? 54 : 26
        table.reloadData()
        if let i = data.firstIndex(where: { $0.id == model.selection }) {
          table.selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false)
        } else {
          table.deselectAll(nil)
        }
      }
      func tableView(
        _ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]
      ) {
        if let d = tableView.sortDescriptors.first {
          defaults.set(d.key, forKey: "sort")
          defaults.set(!d.ascending, forKey: "desc")
        }
        reload()
      }
      func numberOfRows(in tableView: NSTableView) -> Int { data.count }
      func tableViewSelectionDidChange(_ notification: Notification) {
        if !updating, let i = table?.selectedRow, data.indices.contains(i) {
          model.selection = data[i].id
        }
      }
      func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView?
      {
        let c = data[row]
        let k = column?.title ?? ""
        if k == "缩略图" {
          let v = NSImageView()
          v.image = c.poster.flatMap { NSImage(data: $0) }
          return v
        }
        let label = NSTextField(labelWithString: c[k])
        label.lineBreakMode = .byTruncatingTail
        label.toolTip = label.stringValue
        return label
      }
    }
  }
#else
  @main struct Stub { static func main() {} }
#endif
