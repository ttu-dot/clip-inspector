#if os(macOS)
  import SwiftUI

  @MainActor struct Detail: View {
    @ObservedObject var model: Browser
    let clip: Clip
    @State private var all = false
    @State private var filter = ""
    @State private var collapsed: Set<Int> = []
    var summary: String {
      groups.flatMap { $0.1 }.map { "\($0)\t\(clip[$0])" }.joined(separator: "\n")
    }
    var body: some View {
      VStack(alignment: .leading, spacing: 10) {
        Text(clip.id.lastPathComponent).font(.headline).lineLimit(2)
        Text(clip.status).font(.caption).foregroundStyle(.secondary)
        HStack {
          Menu("复制") {
            Button("路径") { copyText(clip.id.path) }
            Button("常用字段") { copyText(summary) }
            Button("所有标签") {
              copyText(
                clip.raw.keys.sorted().map { "\($0)\t\(clip.raw[$0]!)" }.joined(separator: "\n"))
            }
          }
          Button("Finder") { NSWorkspace.shared.activateFileViewerSelecting([clip.id]) }
        }
        Picker("", selection: $all) {
          Text("常用").tag(false)
          Text("全部元数据").tag(true)
        }.pickerStyle(.segmented).labelsHidden()
        if all { TextField("搜索来源、标签、值", text: $filter) }
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 10) {
            if all {
              ForEach(
                clip.raw.keys.sorted().filter {
                  filter.isEmpty
                    || ($0 + " " + (clip.raw[$0] ?? "")).localizedCaseInsensitiveContains(filter)
                }, id: \.self
              ) { key in
                field(key, clip.raw[key] ?? "", "")
              }
            } else {
              ForEach(groups.indices, id: \.self) { i in
                DisclosureGroup(groups[i].0, isExpanded: binding(i)) {
                  ForEach(groups[i].1, id: \.self) { key in
                    field(key, clip[key], clip.fields[key]?.source ?? "")
                  }
                }
                Divider()
              }
            }
          }.textSelection(.enabled)
        }
      }.padding(12)
    }
    func binding(_ i: Int) -> Binding<Bool> {
      Binding(
        get: { !collapsed.contains(i) },
        set: { if $0 { collapsed.remove(i) } else { collapsed.insert(i) } })
    }
    func field(_ k: String, _ v: String, _ s: String) -> some View {
      VStack(alignment: .leading) {
        Text(k).font(.caption).foregroundStyle(.secondary)
        Text(v).monospacedDigit()
        if !s.isEmpty {
          DisclosureGroup("来源") { Text(s).textSelection(.enabled) }
            .font(.caption2).foregroundStyle(.secondary)
        }
      }.frame(maxWidth: .infinity, alignment: .leading).contextMenu {
        Button("复制值") { copyText(v) }
      }
    }
  }
  @MainActor struct Tile: View {
    let url: URL
    let selected: Bool
    @State private var image: NSImage?
    var body: some View {
      VStack(spacing: 6) {
        Color.black.opacity(0.12).aspectRatio(16 / 9, contentMode: .fit)
          .overlay {
            if let image { Image(nsImage: image).resizable().scaledToFit() }
            else { Image(systemName: "film").font(.title).foregroundStyle(.secondary) }
          }
          .clipShape(RoundedRectangle(cornerRadius: 6))
        Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
      }
      .padding(7)
      .background(selected ? Color.accentColor.opacity(0.22) : .clear,
                  in: RoundedRectangle(cornerRadius: 10))
      .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected ? Color.accentColor : .clear, lineWidth: 2))
      .contentShape(Rectangle())
      .task(id: url) {
        image = nil
        if let data = await thumbnail(url), !Task.isCancelled { image = NSImage(data: data) }
      }
    }
  }

  @MainActor struct Icons: View {
    @ObservedObject var model: Browser
    @FocusState private var focused: Bool
    @AppStorage("sort") private var key = "文件名"
    @AppStorage("desc") private var descending = false
    var body: some View {
      let files = model.visible(key, ascending: !descending).map(\.id)
      GeometryReader { geo in
        let columns = max(1, Int((geo.size.width - 20) / 176))
        ScrollViewReader { proxy in
          ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: 12) {
              ForEach(files, id: \.self) { url in
                Button {
                  model.selection = url
                  focused = true
                } label: {
                  Tile(url: url, selected: model.selection == url)
                }.buttonStyle(.plain).focusable(false).id(url)
              }
            }.padding(12)
          }
          .focusable().focused($focused).focusEffectDisabled()
          .onAppear {
            focused = true
            if let selected = model.selection { proxy.scrollTo(selected) }
          }
          .onMoveCommand { direction in
            guard !files.isEmpty else { return }
            let delta: Int
            switch direction {
            case .up: delta = -columns
            case .down: delta = columns
            case .left: delta = -1
            case .right: delta = 1
            default: return
            }
            let current = files.firstIndex { $0 == model.selection }
            let next = current.map { max(0, min(files.count - 1, $0 + delta)) } ?? 0
            model.selection = files[next]
            proxy.scrollTo(files[next])
          }
        }
      }
    }
  }

  @MainActor struct Sidebar: View {
    @ObservedObject var tree: FolderTree
    let browser: Browser
    @State private var targeting = false

    func row(_ path: String, favorite: Bool = false) -> some View {
      let url = URL(fileURLWithPath: path, isDirectory: true)
      let name = path == "/" ? "Mac" : (path == "/Volumes" ? "磁盘" : url.lastPathComponent)
      return Button {
        if path != tree.selected || browser.folder == nil { browser.open(url) }
        else { tree.reveal(url, children: (tree.children[path] ?? []).map { URL(fileURLWithPath: $0) }) }
      } label: {
        Label(name, systemImage: favorite ? "star.fill" : (path == "/" ? "desktopcomputer" : "folder"))
          .lineLimit(1).truncationMode(.middle)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.vertical, 4).padding(.horizontal, 3)
          .background(!favorite && tree.selected == path ? Color.accentColor.opacity(0.26) : .clear,
            in: RoundedRectangle(cornerRadius: 5))
          .contentShape(Rectangle())
      }.buttonStyle(.plain).help(path)
    }

    func branch(_ path: String) -> AnyView {
      let expanded = Binding(get: { tree.expanded.contains(path) }, set: { value in
        if value != tree.expanded.contains(path) { tree.toggle(path) }
      })
      return AnyView(DisclosureGroup(isExpanded: expanded) {
        if tree.expanded.contains(path) {
          if let issue = tree.errors[path] { Text(issue).font(.caption).foregroundStyle(.secondary) }
          ForEach(tree.children[path] ?? [], id: \.self) { child in branch(child) }
        }
      } label: {
        row(path).contextMenu {
          Button("加入收藏") { Task { await tree.add([URL(fileURLWithPath: path)]) } }
        }
      }.id(path))
    }

    var body: some View {
      VStack(spacing: 0) {
        VStack(alignment: .leading, spacing: 3) {
          HStack {
            Text("收藏夹").font(.caption.bold()).foregroundStyle(.secondary)
            Spacer()
            Button {
              if let u = browser.folder { Task { await tree.add([u]) } }
            } label: { Image(systemName: "plus") }
              .disabled(browser.folder == nil).help("收藏当前文件夹")
          }.padding(.horizontal, 12).padding(.top, 10)
          if tree.favorites.isEmpty {
            Text("拖入文件夹或点 +").font(.caption).foregroundStyle(.secondary).padding(12)
          } else {
            List {
              ForEach(tree.favorites, id: \.self) { path in
                row(path, favorite: true).contextMenu {
                  Button("从收藏夹移除") { tree.remove(path) }
                  Button("上移") { move(path, -1) }
                  Button("下移") { move(path, 1) }
                }
              }.onMove { from, to in tree.favorites.move(fromOffsets: from, toOffset: to) }
            }.listStyle(.sidebar).frame(height: min(175, CGFloat(tree.favorites.count) * 34 + 20))
          }
        }
        .background(targeting ? Color.accentColor.opacity(0.16) : .clear)
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
          guard !urls.isEmpty else { return false }
          Task { await tree.add(urls) }
          return true
        } isTargeted: { targeting = $0 }
        Divider()
        ScrollViewReader { proxy in
          List { Section("文件夹") { branch("/") } }.listStyle(.sidebar)
            .onChange(of: tree.selected, initial: true) {
              let path = tree.selected
              DispatchQueue.main.async { proxy.scrollTo(path, anchor: .center) }
            }
        }
        if !tree.selected.isEmpty {
          Divider()
          Text(tree.selected).font(.caption).lineLimit(3).truncationMode(.middle)
            .textSelection(.enabled).padding(8).help(tree.selected)
        }
      }
    }
    private func move(_ path: String, _ offset: Int) {
      guard let i = tree.favorites.firstIndex(of: path), tree.favorites.indices.contains(i + offset)
      else { return }
      tree.favorites.swapAt(i, i + offset)
    }
  }

  @MainActor struct WindowView: View {
    @ObservedObject var m: Browser
    var body: some View {
      HSplitView {
        Sidebar(tree: m.navigation, browser: m)
          .frame(minWidth: 150, idealWidth: 225, maxWidth: 440, maxHeight: .infinity)
        VStack(alignment: .leading) {
          ZStack {
            if m.icons { Icons(model: m).id(m.generation) }
            else { GridView(model: m) }
          }.frame(maxWidth: .infinity, maxHeight: .infinity)
          Text(m.message).foregroundStyle(.secondary).padding(.horizontal).padding(.bottom, 6)
        }.frame(minWidth: 320, idealWidth: 670, maxWidth: .infinity, maxHeight: .infinity)
        ZStack(alignment: .topLeading) {
          if let c = m.current {
            Detail(model: m, clip: c)
          } else {
            ContentUnavailableView("选择视频", systemImage: "film")
          }
        }.frame(minWidth: 290, idealWidth: 340, maxWidth: 650, maxHeight: .infinity, alignment: .topLeading)
      }
      .frame(minWidth: 840, maxWidth: .infinity, minHeight: 540, maxHeight: .infinity)
      .toolbar {
        Button("打开", systemImage: "folder.badge.plus", action: m.choose)
        Button("返回", systemImage: "chevron.left") { m.go(true) }.disabled(m.back.isEmpty)
        Button("前进", systemImage: "chevron.right") { m.go(false) }.disabled(m.forward.isEmpty)
        Button("刷新", systemImage: "arrow.clockwise", action: m.refresh)
        Picker("显示方式", selection: $m.icons) {
          Image(systemName: "list.bullet").tag(false).help("列表")
          Image(systemName: "square.grid.2x2").tag(true).help("图标")
        }.pickerStyle(.segmented).labelsHidden().frame(width: 86)
        TextField("搜索文件、机型或元数据", text: $m.query).frame(width: 215)
        SettingsLink { Image(systemName: "gearshape") }
      }
      .dropDestination(for: URL.self) { items, _ in
        guard let u = items.first, u.isFileURL else { return false }
        m.open(u)
        return true
      }
      .onAppear { m.start() }
      .onDisappear { m.cancel() }
    }
  }
  @main @MainActor struct Inspector: App {
    @StateObject private var m = Browser()
    @AppStorage("launchMode") var launchMode = "last"
    @AppStorage("customPath") var customPath = ""
    @AppStorage("tool") var tool = ""
    var body: some Scene {
      Window("Clip Inspector", id: "inspector") { WindowView(m: m) }
        .defaultSize(width: 1240, height: 770)
        .commands {
          CommandGroup(replacing: .newItem) {
            Button("打开文件夹或视频", action: m.choose).keyboardShortcut("o")
            Button("刷新", action: m.refresh).keyboardShortcut("r")
            Button("返回") { m.go(true) }.keyboardShortcut("[")
            Button("前进") { m.go(false) }.keyboardShortcut("]")
          }
        }
      Settings {
        Form {
          Picker("启动时打开", selection: $launchMode) {
            Text("上次打开的目录").tag("last")
            Text("应用所在目录").tag("app")
            Text("指定目录").tag("custom")
          }
          if launchMode == "custom" {
            Button("选择目录…") {
              let p = NSOpenPanel()
              p.canChooseFiles = false
              p.canChooseDirectories = true
              if p.runModal() == .OK, let u = p.url { customPath = u.path }
            }
            Text(customPath.isEmpty ? "尚未选择" : customPath).textSelection(.enabled)
          }
          Text("目录不可用时打开应用所在目录。").font(.caption).foregroundStyle(.secondary)
          Divider()
          Text("ExifTool · " + m.version)
          Text(tool.isEmpty ? "自动选择内置或系统版本" : tool).textSelection(.enabled)
          Button("选择可信的 exiftool…") {
            let p = NSOpenPanel()
            if p.runModal() == .OK, let u = p.url, u.lastPathComponent == "exiftool" {
              tool = u.path
              m.refresh()
              Task { m.version = await m.check() }
            }
          }
          Button("恢复自动选择") {
            tool = ""
            m.refresh()
            Task { m.version = await m.check() }
          }
          Button("清除本机缓存") { Task.detached { try? fm.removeItem(at: cache) } }
          Button("清空最近目录") {
            m.recent = []
            defaults.removeObject(forKey: "recent")
          }
        }.padding().frame(width: 430)
      }
    }
  }
#endif
