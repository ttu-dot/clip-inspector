#if os(macOS)
  import SwiftUI

  let defaults = UserDefaults.standard
  func copyText(_ s: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(s, forType: .string)
  }
  @MainActor final class FolderTree: ObservableObject {
    @Published var favorites = defaults.stringArray(forKey: "favorites") ?? [] {
      didSet { defaults.set(favorites, forKey: "favorites") }
    }
    @Published private(set) var expanded: Set<String> = []
    @Published private(set) var children: [String: [String]] = [:]
    @Published private(set) var errors: [String: String] = [:]
    @Published private(set) var selected = ""
    private var loading: [String: Task<Void, Never>] = [:]

    func add(_ urls: [URL]) async {
      let valid = await Task.detached {
        urls.compactMap { url -> String? in
          guard url.isFileURL else { return nil }
          let dir = url.resolvingSymlinksInPath()
          guard (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return nil }
          return dir.standardizedFileURL.path
        }
      }.value
      for path in valid where !favorites.contains(path) { favorites.append(path) }
    }

    func remove(_ path: String) { favorites.removeAll { $0 == path } }

    func toggle(_ path: String) {
      if expanded.remove(path) != nil { return }
      expanded.insert(path)
      load(path, force: true)
    }

    func reveal(_ dir: URL, children sub: [URL]) {
      let path = dir.standardizedFileURL.path
      loading.removeValue(forKey: path)?.cancel()
      children[path] = sub.map(\.path)
      if path == "/", children[path]?.contains("/Volumes") != true { children[path]?.append("/Volumes") }
      errors[path] = nil
      var cursor = URL(fileURLWithPath: path, isDirectory: true)
      while cursor.path != "/" {
        let child = cursor.path
        cursor.deleteLastPathComponent()
        let parent = cursor.path
        expanded.insert(parent)
        if children[parent] == nil { load(parent) }
        if children[parent]?.contains(child) != true { children[parent, default: []].append(child) }
      }
      expanded.insert(path)
      selected = path
    }

    private func load(_ path: String, force: Bool = false) {
      guard loading[path] == nil, force || children[path] == nil else { return }
      loading[path] = Task {
        let result = await Task.detached(priority: .utility) { () -> Result<[String], Error> in
          Result {
            let u = URL(fileURLWithPath: path, isDirectory: true)
            let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
            let entries = try fm.contentsOfDirectory(at: u, includingPropertiesForKeys: Array(keys),
              options: [.skipsHiddenFiles])
            var paths = entries.compactMap { item -> String? in
              guard let values = try? item.resourceValues(forKeys: keys),
                values.isDirectory == true, values.isSymbolicLink != true, values.isPackage != true
              else { return nil }
              return item.path
            }
            if path == "/", !paths.contains("/Volumes") { paths.append("/Volumes") }
            return paths.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
          }
        }.value
        guard !Task.isCancelled else { return }
        loading[path] = nil
        switch result {
        case .success(var paths):
          let prefix = path == "/" ? "/" : path + "/"
          if selected.hasPrefix(prefix), let name = selected.dropFirst(prefix.count).split(separator: "/").first {
            let active = prefix + String(name)
            if !paths.contains(active) { paths.append(active) }
          }
          children[path] = paths
          errors[path] = nil
        case .failure(let error): errors[path] = error.localizedDescription
        }
      }
    }
  }

  @MainActor final class Browser: ObservableObject {
    @Published var folder: URL?
    @Published var recent = defaults.stringArray(forKey: "recent") ?? []
    let navigation = FolderTree()
    private var pending = [Int]()
    private var jobs: [Int: Task<Void, Never>] = [:]
    private var urgent: Int?
    private var completed = 0
    private var bypass = false
    private var reading = false
    private var indices = [URL:Int]()
    @Published var rows: [Clip] = []
    @Published var selection: URL? {
      didSet { if selection != oldValue { schedule() } }
    }
    @Published var query = ""
    @Published var message = "打开文件夹，或把视频拖到这里"
    @Published var version = ""
    @Published var icons = defaults.bool(forKey: "icons") {
      didSet { defaults.set(icons, forKey: "icons") }
    }
    @Published var generation = UUID()
    @Published var back: [URL] = []
    @Published var forward: [URL] = []
    var work: Task<Void, Never>?
    private var items = [Input]()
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
    func open(_ url: URL, history: Bool = true, force: Bool = false, fallback: URL? = nil) {
      guard url.isFileURL else { return }
      cancel()
      bypass = force
      selection = nil
      rows = []
      indices = [:]
      items = []
      query = ""
      message = "正在扫描…"
      work = Task {
        let scanTask = Task.detached { () throws -> (URL, [URL], [Input]) in
          if let fallback { return try startupScan(url, fallback: fallback) }
          let dir =
            try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
            ? url : url.deletingLastPathComponent()
          let resolved = dir.resolvingSymlinksInPath()
          let result = try scan(resolved)
          return (resolved, result.0, result.1)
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
          navigation.reveal(dir, children: sub)
          recent = [dir.path] + Array(recent.filter { $0 != dir.path }.prefix(9))
          defaults.set(recent, forKey: "recent")
          items = list
          indices = Dictionary(uniqueKeysWithValues: list.indices.map { (list[$0].url, $0) })
          rows = list.map { Clip(id: $0.url) }
          selection = list.first { $0.url.lastPathComponent == url.lastPathComponent && url.path != dir.path }?.url ?? list.first?.url
          message = list.isEmpty ? "没有支持的视频文件" : "正在读取…"
          let v = await check()
          try Task.checkCancellation()
          version = v
          pending = Array(list.indices.reversed())
          completed = 0
          reading = true
          schedule()
        } catch { if !Task.isCancelled { folder = nil; message = error.localizedDescription } }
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
    func cancel() {
      work?.cancel()
      work = nil
      generation = UUID()
      reading = false
      jobs.values.forEach { $0.cancel() }
      jobs.removeAll()
      pending.removeAll()
      urgent = nil
    }

    // Reserve a third slot for a selection change while both workers are busy.
    private func schedule() {
      guard reading else { return }
      if let selected = selection, let i = indices[selected], let p = pending.firstIndex(of: i) {
        pending.remove(at: p)
        if jobs.count >= 3, let old = urgent {
          jobs.removeValue(forKey: old)?.cancel()
          rows[old].status = "等待读取"
          pending.append(old)
          urgent = nil
        }
        if jobs.count >= 2 { urgent = i }
        launch(i, priority: .userInitiated)
      }
      while jobs.count < 2, let i = pending.popLast() { launch(i, priority: .utility) }
    }

    private func launch(_ i: Int, priority: TaskPriority) {
      let token = generation, input = items[i], e = engine, v = version, force = bypass
      rows[i].status = "自动读取中…"
      jobs[i] = Task(priority: priority) {
        let result: Clip
        do {
          result = try await readClip(input, engine: e, version: v, deep: true, force: force) { partial in
            guard !Task.isCancelled, self.generation == token else { return }
            self.rows[i] = partial
          }
        } catch {
          result = Clip(id: input.url, status: "读取失败 · " + error.localizedDescription)
        }
        guard !Task.isCancelled, generation == token else { return }
        rows[i] = result
        jobs[i] = nil
        if urgent == i { urgent = nil }
        completed += 1
        message = "已处理 \(completed) / \(items.count)"
        schedule()
      }
    }

    func start() {
      if defaults.string(forKey: "sort") == "焦距" { defaults.set("等效焦距", forKey:"sort") }
      guard work == nil else { return }
      let app = Bundle.main.bundleURL.deletingLastPathComponent()
      let mode = defaults.string(forKey: "launchMode") ?? "last"
      let path = mode == "custom" ? defaults.string(forKey: "customPath") :
        (mode == "last" ? recent.first : nil)
      let requested = path.flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0, isDirectory: true) : nil }
      open(requested ?? app, history: false, fallback: app)
    }

    func visible(_ key: String, ascending: Bool) -> [Clip] {
      let matched = rows.filter {
        query.isEmpty || $0.search.localizedCaseInsensitiveContains(query)
          || $0.id.lastPathComponent.localizedCaseInsensitiveContains(query)
      }
      return matched.sorted { a, b in
        let x = a.fields[key]?.n, y = b.fields[key]?.n
        if (x == nil) != (y == nil) { return x != nil }
        if let x, let y, x != y { return ascending ? x < y : x > y }
        let cmp = a[key].localizedStandardCompare(b[key])
        return cmp == (ascending ? .orderedAscending : .orderedDescending)
      }
    }
  }
  func ink(_ rgb: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: 1)
  }
  final class FileRow: NSTableRowView {
    var odd = false
    var dark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    override func drawBackground(in dirtyRect: NSRect) {
      ink(dark ? (odd ? 0x282b32 : 0x202228) : (odd ? 0xeff2f7 : 0xffffff)).setFill()
      NSBezierPath(rect: bounds).fill()
    }
    override func drawSelection(in dirtyRect: NSRect) {
      ink(dark ? 0x365677 : 0xb7cde9).setFill()
      NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 1), xRadius: 4, yRadius: 4).fill()
    }
  }
  @MainActor struct GridView: NSViewRepresentable {
    @Environment(\.colorScheme) var scheme
    @ObservedObject var model: Browser
    func makeCoordinator() -> Coordinator { Coordinator(model) }
    func makeNSView(context: Context) -> NSScrollView {
      let scroll = NSScrollView()
      let table = NSTableView()
      table.columnAutoresizingStyle = .noColumnAutoresizing
      table.usesAlternatingRowBackgroundColors = false
      table.allowsColumnReordering = true
      table.allowsColumnResizing = true
      let menu = NSMenu()
      let names = [
        "文件名", "相机型号", "拍摄时间", "时长", "回放 fps", "拍摄 fps", "快门", "ISO", "光圈", "等效焦距", "状态", "品牌",
        "镜头", "白平衡", "色温", "快门角度", "编码", "分辨率", "大小", "修改",
      ]
      for (i, name) in names.enumerated() {
        let col = NSTableColumn(identifier: .init(name == "等效焦距" ? "焦距" : name))
        col.title = name
        col.width = name == "等效焦距" ? 275 : ["文件名", "拍摄时间", "状态"].contains(name) ? 182 : 118
        col.isHidden = i >= 11
        col.sortDescriptorPrototype = NSSortDescriptor(key: name, ascending: true)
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
          key: defaults.string(forKey: "sort") == "焦距" ? "等效焦距" : (defaults.string(forKey: "sort") ?? "文件名"), ascending: !defaults.bool(forKey: "desc"))
      ]
      table.delegate = context.coordinator
      table.dataSource = context.coordinator
      scroll.documentView = table
      scroll.hasVerticalScroller = true
      scroll.hasHorizontalScroller = true
      return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
      let dark = scheme == .dark
      scroll.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
      scroll.backgroundColor = ink(dark ? 0x202228 : 0xffffff)
      context.coordinator.table?.backgroundColor = scroll.backgroundColor
      context.coordinator.reload()
    }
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
        data = model.visible(key, ascending: d?.ascending ?? true)
        table.rowHeight = 26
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
      func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let view = FileRow()
        view.odd = row % 2 == 1
        return view
      }
      func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView?
      {
        let c = data[row]
        let k = column?.title ?? ""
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
