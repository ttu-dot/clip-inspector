import Foundation

#if os(macOS)
  import AVFoundation
  import AppKit
  import CryptoKit
#endif
let fm = FileManager.default
struct Input: Sendable {
  let url: URL
  var sides: [URL] = []
  var fingerprint: String {
    ([url] + sides.sorted { $0.path < $1.path }).map { u in
      let attributes = try? fm.attributesOfItem(atPath: u.path)
      let size = (attributes?[.size] as? NSNumber)?.int64Value ?? -1
      let modified = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? -1
      return
        "\(u.standardizedFileURL.path)|\(size)|\(modified)"
    }.joined(separator: "\n")
  }
}
func scan(_ folder: URL) throws -> ([URL], [Input]) {
  let files = try fm.contentsOfDirectory(
    at: folder,
    includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey],
    options: [.skipsHiddenFiles, .skipsPackageDescendants]
  ).sorted {
    $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
  }
  var dirs = [URL]()
  var media = [URL]()
  var sides = [String: [URL]]()
  for file in files {
    try Task.checkCancellation()
    let p = try? file.resourceValues(forKeys: [
      .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey,
    ])
    if p?.isSymbolicLink == true { continue }
    if p?.isDirectory == true {
      dirs.append(file)
      continue
    }
    guard p?.isRegularFile == true else { continue }
    switch file.pathExtension.lowercased() {
    case "mov", "mp4", "mxf", "m4v": media.append(file)
    case "xml", "srt":
      sides[file.deletingPathExtension().lastPathComponent, default: []].append(file)
    default: break
    }
  }
  return (
    dirs,
    media.map { Input(url: $0, sides: sides[$0.deletingPathExtension().lastPathComponent] ?? []) }
  )
}
struct Failure: LocalizedError {
  let message: String
  init(_ s: String) { message = s }
  var errorDescription: String? { message }
}
struct Engine: Sendable {
  var path: String
  var bundled: Bool
  init(custom: String = "") {
    let binary = Bundle.main.resourceURL?.appendingPathComponent("ExifTool/exiftool").path ?? ""
    let candidates =
      ["/opt/homebrew/bin/exiftool", "/usr/local/bin/exiftool"]
      + (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map {
        String($0) + "/exiftool"
      }
    bundled =
      custom.isEmpty && fm.fileExists(atPath: binary)
      && fm.isExecutableFile(atPath: "/usr/bin/perl")
    path =
      bundled
      ? binary
      : (custom.isEmpty ? candidates.first(where: fm.isExecutableFile(atPath:)) ?? "" : custom)
  }
  func run(_ args: [String]) async throws -> Data {
    guard path.hasPrefix("/"), URL(fileURLWithPath: path).lastPathComponent == "exiftool" else {
      throw Failure("请在设置选择可信的 exiftool 或安装 brew install exiftool")
    }
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(
      at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: dir) }
    let process = Process()
    process.currentDirectoryURL = dir
    process.environment = [
      "PATH": "/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin", "HOME": dir.path,
      "LANG": "en_US.UTF-8",
    ]
    process.executableURL = URL(fileURLWithPath: bundled ? "/usr/bin/perl" : path)
    process.arguments = (bundled ? [path] : []) + ["-config", ""] + args
    let output = dir.appendingPathComponent("out")
    let errors = dir.appendingPathComponent("err")
    for u in [output, errors] { try Data().write(to: u) }
    let stdout = try FileHandle(forWritingTo: output)
    let stderr = try FileHandle(forWritingTo: errors)
    defer {
      try? stdout.close()
      try? stderr.close()
    }
    process.standardOutput = stdout
    process.standardError = stderr
    try Task.checkCancellation()
    try process.run()
    defer { if process.isRunning { process.terminate() } }
    let end = Date().addingTimeInterval(args.contains("-ee") ? 120 : 20)
    while process.isRunning {
      if Date() > end || ((try? stdout.offset()) ?? 0) > 64_000_000 {
        throw Failure("ExifTool 超时或输出超过 64 MB")
      }
      try await Task.sleep(nanoseconds: 50_000_000)
    }
    guard process.terminationStatus == 0 else {
      throw Failure(
        "ExifTool \(process.terminationStatus) "
          + String(decoding: try Data(contentsOf: errors).prefix(500), as: UTF8.self))
    }
    guard try stdout.offset() <= 64_000_000 else { throw Failure("元数据过大") }
    return try Data(contentsOf: output)
  }
  func extract(_ u: URL, deep: Bool) async throws -> [String: String] {
    let data = try await run((deep ? ["-ee"] : []) + ["-j", "-G1:3:4", "-a", "-s", "-n", u.path])
    guard let row = (try JSONSerialization.jsonObject(with: data) as? [[String: Any]])?.first else {
      throw Failure("JSON 无效")
    }
    return row.mapValues { String(describing: $0) }
  }
}
#if os(macOS)
  let cache = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(
    "io.ttudot.clipinspector/v1")
  func thumbnail(_ url: URL) async -> Data? {
    guard !Task.isCancelled else { return nil }
    let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
    g.maximumSize = CGSize(width: 420, height: 240)
    g.appliesPreferredTrackTransform = true
    guard let frame = try? await g.image(at: .zero), !Task.isCancelled else { return nil }
    return NSBitmapImageRep(cgImage: frame.image).representation(using: .jpeg, properties: [:])
  }

  func readClip(_ input: Input, engine: Engine, version: String, deep: Bool, force: Bool)
    async throws -> Clip
  {
    let u = input.url
    let key = input.fingerprint + engine.path + version + "map5"
    let file = cache.appendingPathComponent(
      SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined())
    let prior = (try? Data(contentsOf: file)).flatMap {
      try? JSONDecoder().decode(Clip.self, from: $0)
    }
    if !force, let prior, prior.deep || !deep { return prior }
    var c = Clip(id: u)
    let info = try u.resourceValues(forKeys: [
      .fileSizeKey, .creationDateKey, .contentModificationDateKey,
    ])
    c.raw = ["系统:路径": u.path, "系统:扩展名": u.pathExtension, "系统:文件名": u.lastPathComponent]
    if let bytes = info.fileSize { c.raw["系统:大小"] = String(bytes) }
    if let d = info.creationDate { c.raw["系统:创建"] = d.ISO8601Format() }
    if let d = info.contentModificationDate { c.raw["系统:修改"] = d.ISO8601Format() }
    let asset = AVURLAsset(url: u)
    if let d = try? await asset.load(.duration), d.seconds.isFinite {
      c.raw["AV:Seconds"] = String(d.seconds)
    }
    if let tracks = try? await asset.loadTracks(withMediaType: .video), let t = tracks.first {
      if let fps = try? await t.load(.nominalFrameRate), fps > 0 {
        c.raw["AV:NominalFPS"] = String(fps)
      }
      if let size = try? await t.load(.naturalSize) {
        c.raw["AV:分辨率"] = "\(Int(size.width)) × \(Int(size.height))"
      }
      if let interval = try? await t.load(.minFrameDuration), interval.value > 0 {
        c.raw["AV:MinimumFrameDuration"] = "\(interval.value)/\(interval.timescale)"
      }
      if let descriptions = try? await t.load(.formatDescriptions), let f = descriptions.first {
        var type = CMFormatDescriptionGetMediaSubType(f).bigEndian
        c.raw["AV:Codec"] = withUnsafeBytes(of: &type) { String(bytes: $0, encoding: .ascii) }
      }
    }
    try Task.checkCancellation()
    c.raw.merge(sidecars(input.sides)) { a, _ in a }
    do {
      c.raw.merge(try await engine.extract(u, deep: deep)) { a, _ in a }
      c.deep = deep
      c.status = deep ? "深度读取完成" : "快速读取完成"
    } catch {
      if deep, let prior { c = prior }
      c.status = "读取失败 · " + error.localizedDescription
    }
    try Task.checkCancellation()
    if c.raw.keys.contains(where: { $0.hasPrefix("冲突:") || $0.hasPrefix("错误:") }) {
      c.status += " · ⚠︎ 旁车异常"
    }
    c.normalize()
    if !c.status.contains("失败") && key == input.fingerprint + engine.path + version + "map5" {
      try? fm.createDirectory(at: cache, withIntermediateDirectories: true)
      try? JSONEncoder().encode(c).write(to: file, options: .atomic)
    }
    return c
  }
#endif

func startupScan(_ requested: URL, fallback: URL) throws -> (URL, [URL], [Input]) {
  do {
    let (dirs, files) = try scan(requested)
    return (requested, dirs, files)
  } catch {
    try Task.checkCancellation()
    guard requested != fallback else { throw error }
    let (dirs, files) = try scan(fallback)
    return (fallback, dirs, files)
  }
}
