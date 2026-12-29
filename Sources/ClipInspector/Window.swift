#if os(macOS)
  import SwiftUI
  import AVKit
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
        ZStack {
          Color.black
          if let player = model.player {
            VideoPlayer(player: player)
          } else {
            if let data = clip.poster, let image = NSImage(data: data) {
              Image(nsImage: image).resizable().scaledToFit()
            }
            Button(action: model.play) {
              Image(systemName: "play.circle.fill").font(.largeTitle).foregroundStyle(.white)
            }.buttonStyle(.plain)
          }
        }.aspectRatio(16 / 9, contentMode: .fit)
        if !model.playback.isEmpty { Text(model.playback).foregroundStyle(.orange) }
        Text(clip.id.lastPathComponent).font(.headline).lineLimit(2)
        Text(clip.status).font(.caption).foregroundStyle(.secondary)
        HStack {
          Button("深度读取", action: model.inspect).disabled(
            model.extra != nil || clip.status.contains("等待") || clip.status.contains("读取中"))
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
        if !s.isEmpty { Text(s).font(.caption2).foregroundStyle(.secondary) }
      }.frame(maxWidth: .infinity, alignment: .leading).contextMenu {
        Button("复制值") { copyText(v) }
      }
    }
  }
  @MainActor struct WindowView: View {
    @ObservedObject var m: Browser
    var body: some View {
      HSplitView {
        List {
          Section("当前目录") {
            if let u = m.folder {
              Button("↑ 上一级") { m.open(u.deletingLastPathComponent()) }
              Text(u.path).font(.caption).textSelection(.enabled)
            }
            ForEach(m.dirs, id: \.self) { u in
              Label(u.lastPathComponent, systemImage: "folder").onTapGesture(count: 2) { m.open(u) }
            }
          }
          Section("最近打开") {
            ForEach(m.recent, id: \.self) { p in
              Button(URL(fileURLWithPath: p).lastPathComponent) { m.open(URL(fileURLWithPath: p)) }
                .help(p)
            }
          }
        }.listStyle(.sidebar).frame(minWidth: 130, idealWidth: 175, maxWidth: 360)
        VStack(alignment: .leading) {
          GridView(model: m)
          Text(m.message).foregroundStyle(.secondary).padding(.horizontal).padding(.bottom, 6)
        }.frame(minWidth: 320, idealWidth: 670)
        Group {
          if let c = m.current {
            Detail(model: m, clip: c)
          } else {
            ContentUnavailableView("选择视频", systemImage: "film")
          }
        }.frame(minWidth: 290, idealWidth: 340, maxWidth: 650)
      }
      .frame(minWidth: 840, minHeight: 540)
      .toolbar {
        Button("打开", systemImage: "folder.badge.plus", action: m.choose)
        Button("返回", systemImage: "chevron.left") { m.go(true) }.disabled(m.back.isEmpty)
        Button("前进", systemImage: "chevron.right") { m.go(false) }.disabled(m.forward.isEmpty)
        Button("刷新", systemImage: "arrow.clockwise", action: m.refresh)
        TextField("搜索文件、机型或元数据", text: $m.query).frame(width: 215)
        SettingsLink { Image(systemName: "gearshape") }
      }
      .dropDestination(for: URL.self) { items, _ in
        guard let u = items.first, u.isFileURL else { return false }
        m.open(u)
        return true
      }
      .onChange(of: m.selection) { m.stop() }
      .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemFailedToPlayToEndTime)) {
        _ in m.playback = "预览失败"
      }
      .task { m.version = await m.check() }
      .onDisappear {
        m.work?.cancel()
        m.extra?.cancel()
        m.extra = nil
        m.stop()
      }
    }
  }
  @main @MainActor struct Inspector: App {
    @StateObject private var m = Browser()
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
            Button("播放或暂停", action: m.play).keyboardShortcut(.space, modifiers: [])
          }
        }
      Settings {
        Form {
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
