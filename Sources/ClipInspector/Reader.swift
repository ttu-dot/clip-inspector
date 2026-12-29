import Foundation

#if os(macOS)
  import AVFoundation
  import AppKit
  import CryptoKit
#endif
// ISO/IEC 14496-15 decoder configuration records, not container pixel depth.
func videoProperties(_ atoms: [String:Any]) -> [String:String] {
  if let h = atoms["hvcC"] as? Data, h.count >= 23, h.first == 1 {
    let b = Array(h.prefix(23))
    return ["AV:hvcC:ChromaFormat":String(b[16] & 3),
            "AV:hvcC:BitDepthLuma":String(8 + (b[17] & 7))]
  }
  guard let data = atoms["avcC"] as? Data, (7...1048576).contains(data.count) else { return [:] }
  let b = Array(data)
  guard b[0] == 1, [100,110,122,144].contains(b[1]) else { return [:] }
  var offset = 6
  func skip(_ count: Int) -> Bool {
    guard count > 0 else { return false }
    for _ in 0..<count {
      guard offset + 2 <= b.count else { return false }
      let length = Int(b[offset])*256 + Int(b[offset+1])
      guard length > 0, offset + 2 + length <= b.count else { return false }
      offset += 2 + length
    }
    return true
  }
  guard skip(Int(b[5] & 31)), offset < b.count else { return [:] }
  let count = Int(b[offset])
  offset += 1
  guard skip(count), offset + 4 <= b.count, b[offset] & 0xfc == 0xfc,
        b[offset+1] & 0xf8 == 0xf8, b[offset+2] & 0xf8 == 0xf8 else { return [:] }
  return ["AV:avcC:ChromaFormat":String(b[offset] & 3),
          "AV:avcC:BitDepthLuma":String(8 + (b[offset+1] & 7))]
}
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
    includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isPackageKey],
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
      .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isPackageKey,
    ])
    if p?.isSymbolicLink == true || p?.isPackage == true { continue }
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

  func readClip(_ input: Input, engine: Engine, version: String, deep: Bool, force: Bool,
    progress: @escaping @MainActor @Sendable (Clip) -> Void)
    async throws -> Clip
  {
    let u = input.url
    let key = input.fingerprint + engine.path + version + "map10"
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
    if deep && ["mp4", "mov", "m4v"].contains(u.pathExtension.lowercased()) {
      // Stop after the first complete local set for the fast preview.
      try? RTMD.read(u, maximum: 1) { i, packet in
        c.applyPacket(i, packet)
      }
      if !c.raw.keys.filter({ $0.hasPrefix("RTMD:") }).isEmpty {
        c.status = "自动读取中…"
        c.normalize()
        await progress(c)
      }
      try Task.checkCancellation()
      try? RTMD.read(u) { i, packet in c.applyPacket(i, packet) }
    }
    let asset = AVURLAsset(url: u)
    if let d = try? await asset.load(.duration), d.seconds.isFinite {
      c.raw["AV:Seconds"] = String(d.seconds)
    }
    if let tracks = try? await asset.loadTracks(withMediaType: .video), let t = tracks.first {
      if let rate = try? await t.load(.estimatedDataRate), rate > 0 {
        c.raw["AV:EstimatedVideoRate"] = String(rate)
      }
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
        if let atoms = CMFormatDescriptionGetExtension(f,
             extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String:Any] {
          c.raw.merge(videoProperties(atoms)) { a,_ in a }
        }
        var type = CMFormatDescriptionGetMediaSubType(f).bigEndian
        c.raw["AV:Codec"] = withUnsafeBytes(of: &type) { String(bytes: $0, encoding: .ascii) }
      }
    }
    try Task.checkCancellation()
    if let tracks = try? await asset.loadTracks(withMediaType: .audio), let t = tracks.first,
       let rate = try? await t.load(.estimatedDataRate), rate > 0 {
      c.raw["AV:EstimatedAudioRate"] = String(rate)
    }
    c.raw.merge(sidecars(input.sides)) { a, _ in a }
    do {
      c.raw.merge(try await engine.extract(u, deep: deep)) { a, _ in a }
      c.deep = deep
      c.status = deep ? "深度读取完成" : "快速读取完成"
    } catch {
      try Task.checkCancellation()
      if deep, !force, let prior { c = prior }
      else if deep, let basic = try? await engine.extract(u, deep: false) {
        c.raw.merge(basic) { a, _ in a }
      }
      c.status = "读取失败 · " + error.localizedDescription
    }
    try Task.checkCancellation()
    if c.raw.keys.contains(where: { $0.hasPrefix("冲突:") || $0.hasPrefix("错误:") }) {
      c.status += " · ⚠︎ 旁车异常"
    }
    try Task.checkCancellation()
    c.normalize()
    if !c.status.contains("失败") && key == input.fingerprint + engine.path + version + "map10" {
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

// A bounded reader for non-fragmented ISO BMFF rtmd sample tables. Never search
// arbitrary image bytes for a two-byte tag. Accept only the camera local set.
enum RTMD {
  struct Packet {
    var equivalentMM: Double?
    var gammaUL: String?
    var kelvin: Int?
    var wbMode: Int?
    var preset: Int?
    var iso: Int?
    var exposure: String?
  }
  static func parse(_ bytes: [UInt8]) -> Packet? {
    guard bytes.count >= 28 else { return nil }
    func word(_ i: Int) -> Int { Int(bytes[i]) * 256 + Int(bytes[i+1]) }
    var i = word(0)
    guard i >= 2 && i <= bytes.count - 17 else { return nil }
    let prefix: [UInt8] = [6,14,43,52,2,83,1,1,12,2,1,1]
    var result = Packet()
    var found = false
    while i + 17 <= bytes.count, bytes[i..<(i+12)].elementsEqual(prefix) {
      let group = word(i+14) == 0 ? word(i+12) : 0
      i += 16
      var size = Int(bytes[i])
      i += 1
      if size >= 128 {
        let n = size - 128
        guard (1...4).contains(n), i+n <= bytes.count else { return nil }
        size = 0
        for _ in 0..<n { size = size*256 + Int(bytes[i]); i += 1 }
      }
      let end = i + size
      guard end <= bytes.count else { return nil }
      if group != 0x0101 && group != 0x0201 && group != 0x7f01 { i = end; continue }
      while i < end {
        guard i + 4 <= end else { return nil }
        let tag = word(i), length = word(i+2)
        i += 4
        guard i + length <= end else { return nil }
        switch (group, tag, length) {
        case (0x0101, 0x8004, 2):
          // RDD 18 §5.1.1 LensSerialHalfFloat, signed decimal exponent, metres.
          let w = word(i)
          let exponent = Int(Int16(bitPattern: UInt16(w)) >> 12)
          let mm = Double(w & 0xfff) * pow(10.0,Double(exponent + 3))
          if w != 0xffff && mm > 0 && mm < 65535 { result.equivalentMM = mm }
        case (0x0201, 0x3210, 16):
          result.gammaUL = bytes[i..<(i+16)].map { String(format: "%02x", $0) }.joined()
        case (0x0201, 0x810e, 2):
          let k = word(i)
          // SMPTE RDD 18:2021 §5.4.20: big-endian UInt16 with MSB clear.
          if (1...0x7fff).contains(k) { result.kelvin = k }
        case (0x0201, 0x810d, 1): result.wbMode = Int(bytes[i])
        case (0x7f01, 0xe303, 1): result.preset = Int(bytes[i])
        case (0x0201, 0x810b, 2):
          if (1..<65535).contains(word(i)) { result.iso = word(i) }
        case (0x0201, 0x8109, 8):
          let a = word(i)*65536 + word(i+2), b = word(i+4)*65536 + word(i+6)
          if a > 0 && b > 0 && a < 0xffffffff && b < 0xffffffff {
            result.exposure = "\(a)/\(b)"
          }
        default: break
        }
        i += length
      }
      found = true
    }
    return found ? result : nil
  }

  // All offsets are checked against their containing box before a read.
  struct Box {
    let type: String
    let start: Int
    let end: Int
  }
  static func read(_ url: URL, maximum: Int = 120000, visit: (Int, Packet) -> Void) throws {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    let length = try handle.seekToEnd()
    guard length <= UInt64(Int.max) else { return }
    let root = Box(type: "", start: 0, end: Int(length))
    let invalid = Failure("RTMD 轨道结构不完整")
    var budget = 192 * 1024 * 1024
    let limit = Date().addingTimeInterval(15)
    func readBytes(_ offset: Int, _ count: Int, in box: Box) throws -> [UInt8] {
      try Task.checkCancellation()
      guard offset >= box.start, count >= 0, offset <= box.end - count,
        count <= budget, Date() < limit else { throw invalid }
      budget -= count
      try handle.seek(toOffset: UInt64(offset))
      guard let data = try handle.read(upToCount: count), data.count == count else { throw invalid }
      return Array(data)
    }
    func numberAt(_ p: Int, _ box: Box, _ n: Int = 4) throws -> Int {
      let v = try readBytes(p, n, in: box).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
      guard v <= UInt64(Int.max) else { throw invalid }
      return Int(v)
    }
    func children(_ box: Box) throws -> [Box] {
      var list: [Box] = [], i = box.start
      while box.end - i >= 8 {
        guard list.count < 16384 else { throw invalid }
        var size = try numberAt(i, box)
        let name = String(decoding: try readBytes(i+4, 4, in: box), as: UTF8.self)
        let header = size == 1 ? 16 : 8
        if size == 1 { size = try numberAt(i+8, box, 8) }
        if size == 0 { size = box.end - i }
        guard size >= header, size <= box.end - i else { throw invalid }
        list.append(Box(type: name, start: i+header, end: i+size))
        i += size
      }
      return list
    }
    let top = try children(root)
    guard let moov = top.first(where: { $0.type == "moov" }) else { return }
    let media = top.filter { $0.type == "mdat" }
    for track in try children(moov) where track.type == "trak" {
      guard let mdia = try children(track).first(where: { $0.type == "mdia" }),
        let minf = try children(mdia).first(where: { $0.type == "minf" }),
        let table = try children(minf).first(where: { $0.type == "stbl" }) else { continue }
      let boxes = try children(table)
      guard let desc = boxes.first(where: { $0.type == "stsd" }),
        try numberAt(desc.start+4, desc) == 1,
        try numberAt(desc.start+12, desc) == 0x72746d64,
        let sz = boxes.first(where: { $0.type == "stsz" }),
        let sc = boxes.first(where: { $0.type == "stsc" }),
        let co = boxes.first(where: { $0.type == "stco" || $0.type == "co64" }) else { continue }
      let fixed = try numberAt(sz.start+4, sz), count = try numberAt(sz.start+8, sz)
      let entries = try numberAt(sc.start+4, sc), chunks = try numberAt(co.start+4, co)
      let width = co.type == "co64" ? 8 : 4
      guard entries > 0, entries <= chunks, chunks <= count, count <= 10_000_000 else { throw invalid }
      var entry = 0, perChunk = 0, first = 1, index = 0
      for chunk in 1...chunks {
        if chunk == first {
          let p = sc.start+8+entry*12
          guard try numberAt(p, sc) == chunk, try numberAt(p+8, sc) == 1 else { throw invalid }
          perChunk = try numberAt(p+4, sc)
          entry += 1
          first = entry < entries ? try numberAt(p+12, sc) : chunks+1
          guard first > chunk, perChunk > 0 else { throw invalid }
        }
        var offset = try numberAt(co.start+8+(chunk-1)*width, co, width)
        guard let block = media.first(where: { $0.start <= offset && offset < $0.end }) else { throw invalid }
        for _ in 0..<perChunk {
          if index >= min(count, maximum) { return }
          let size = fixed == 0 ? try numberAt(sz.start+12+index*4, sz) : fixed
          guard size > 0 && size <= 1_048_576 else { throw invalid }
          if let packet = parse(try readBytes(offset, size, in: block)) { visit(index, packet) }
          offset += size
          index += 1
        }
      }
      return
    }
  }
}

extension Clip {
  mutating func applyPacket(_ i: Int, _ packet: RTMD.Packet) {
    let prefix = "RTMD:Doc\(i+1):"
    if let mm = packet.equivalentMM { raw[prefix + "0x8004:LensZoom35mm"] = String(mm) }
    if let ul = packet.gammaUL {
      raw[prefix + "0x3210:CaptureGammaUL"] = ul
      raw[prefix + "0x3210:CaptureGammaEquation"] = captureCurves[ul]
    }
    if let k = packet.kelvin { raw[prefix + "0x810E:ColorTemperature"] = String(k) }
    if let iso = packet.iso { raw[prefix + "0x810B:ISO"] = String(iso) }
    if let t = packet.exposure { raw[prefix + "0x8109:ExposureTime"] = t }
  }
}
