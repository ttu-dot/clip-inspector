import XCTest
#if os(macOS)
import SwiftUI
#endif

@testable import ClipInspector

final class ClipTests: XCTestCase {
  func sample(_ raw: [String: String]) -> Clip {
    var c = Clip(id: URL(fileURLWithPath: "/tmp/-🎬 片段' $.mov"), raw: raw)
    c.normalize()
    return c
  }
  func testUnitsAndSources() {
    let c = sample(["IFD0:Doc1:Make":"Canon","ExifIFD:Doc1:ISO":"400",
      "ExifIFD:Doc1:RecommendedExposureIndex":"400","Composite:Main:ISO":"3200",
      "Canon:Doc1:WhiteBalance":"9","ExifIFD:Doc1:WhiteBalance":"1",
      "ExifIFD:Doc1:ExposureTime":"1/30","Canon:Doc1:ExposureTime":"1/32",
      "ExifIFD:Doc1:FNumber":"5.6","Canon:Doc1:FNumber":"5.656854",
      "Canon:Doc1:FocalLength":"12.4","Canon:Doc1:FocalUnits":"1000",
      "Composite:Main:FocalLength35efl":"30","File:Main:FileType":"MOV","File:Doc1:FileType":"JPEG",
      "File:Doc1:ImageWidth":"80","Track1:Main:ImageWidth":"1920","Track1:Main:ImageHeight":"1080",
      "T:AudioBitrate":"256000","Q:AudioAvgBitrate":"0.256 Mbps","Q:VideoBitrate":"47.2 Mbps",
      "T:AudioSampleRate":"44100","T:AudioChannels":"2","T:VideoFrameRate":"60000/1001",
      "T:Seconds":"59.9999","T:大小":"1230000000","T:ChromaFormat":"2","T:BitDepthLuma":"10",
      "T:CompressorID":"hvc1","T:ExposureCompensation":"-1/3"])
    let expected = ["ISO":"400","白平衡":"手动（色温）","快门":"1/30 s","光圈":"f/5.6","等效焦距":"—",
      "封装":"MOV","分辨率":"1920 × 1080 px","音频码率":"0.256 Mbps","码率":"47.2 Mbps",
      "采样率":"44.1 kHz","声道":"2","回放 fps":"59.94 fps","时长":"01:00.000","大小":"1.23 GB",
      "色度":"4:2:2","位深":"10 bit","编码":"HEVC","曝光补偿":"-0.33 EV"]
    for (k,v) in expected { XCTAssertEqual(c[k],v,k) }
    XCTAssertEqual(c.fields["音频码率"]?.n,256000)
    XCTAssertEqual(c.raw["Q:AudioAvgBitrate"],"0.256 Mbps")
    XCTAssertEqual(displayNumber("时长",3600.125),"01:00:00.125")
    XCTAssertEqual(displayNumber("快门",1.25),"1.25 s")
    XCTAssertEqual(displayNumber("大小",1000),"1 KB")
    XCTAssertEqual(displayNumber("大小",1e6),"1 MB")
    XCTAssertEqual(sample(["X:FocalLength35efl":"24"])["等效焦距"],"—")
    var bad = c.raw
    bad["Canon:Doc1:ExposureTime"] = "1/125"
    bad["ExifIFD:Doc1:RecommendedExposureIndex"] = "100"
    bad["Canon:Doc1:WhiteBalance"] = "0"
    for k in ["快门","ISO","白平衡"] { XCTAssertTrue(sample(bad)[k].contains("冲突"),k) }
  }
  func testMovieConfiguration() {
    let avc = Data([1,100,0,40,255,225,0,2,103,0,1,0,1,104,253,248,248,0])
    let av = sample(videoProperties(["avcC":avc]))
    XCTAssertEqual(av["位深"],"8 bit")
    XCTAssertEqual(av["色度"],"4:2:0")
    for end in 0..<avc.count {
      XCTAssertTrue(videoProperties(["avcC":Data(avc.prefix(end))]).isEmpty)
    }
    var hevc = Data(repeating:0,count:23)
    hevc[0] = 1
    hevc[16] = 254
    hevc[17] = 250
    let hv = sample(videoProperties(["hvcC":hevc]))
    XCTAssertEqual(hv["位深"],"10 bit")
    XCTAssertEqual(hv["色度"],"4:2:2")
    XCTAssertEqual(hv["Gamma"],"—")
  }
  func testCanonLog() {
    let key = "Canon:Doc1:CanonLogVersion"
    for v in ["3","CLogV3"] {
      let c = sample([key:v,"Track1:Main:MatrixCoefficients":"1","Canon:Doc1:PictureStyle":"Neutral"])
      XCTAssertEqual(c["Gamma"],"C-Log3")
      XCTAssertEqual(c.raw[key],v)
      XCTAssertTrue(c.fields["Gamma"]?.source.contains("CanonLogVersion") == true)
      XCTAssertTrue(c.search.contains("C-Log3"))
    }
    for v in ["0","OFF","4","2147483647",""] {
      XCTAssertEqual(sample([key:v,"Canon:Doc1:ColorSpace2":"2","Track1:Main:TransferCharacteristics":"1"])["Gamma"],"—")
    }
    XCTAssertEqual(sample(["X:CanonLogVersion":"3"])["Gamma"],"—")
    XCTAssertEqual(sample([key:"3","XML:GammaEquation":"Canon Log 3"])["Gamma"],"C-Log3")
    XCTAssertTrue(sample([key:"3","XML:GammaEquation":"BT.709"])["Gamma"].contains("冲突"))
  }
  func testEquivalent() throws {
    var p = packet(nil)
    p[40] = 1
    p[47] += 6
    p += [0x80,4,0,2,0xba,0x28] // 2600 x 10^-5 metres
    var c = sample(["Composite:Main:FocalLength35efl":"39","ExifIFD:Doc1:FocalLengthIn35mmFormat":"45"])
    XCTAssertEqual(c["等效焦距"],"—")
    let lens = try XCTUnwrap(RTMD.parse(p))
    for i in 0...1 { c.applyPacket(i,lens) }
    c.normalize()
    XCTAssertEqual(c["等效焦距"],"26 mm")
    XCTAssertEqual(c.fields["等效焦距"]?.n,26)
    p[p.count-5] = 5
    XCTAssertNil(RTMD.parse(p)?.equivalentMM)
    var raw = ["IFD0:Make":"Canon","IFD0:Model":"Canon PowerShot V1","File:Main:FileType":"MP4",
      "Canon:ContinuousDrive":"2","Canon:DigitalZoom":"0","ExifIFD:FocalLength":"25.6",
      "Track1:Main:ImageWidth":"3840","Track1:Main:ImageHeight":"2160","Track1:Main:VideoFrameRate":"25"]
    XCTAssertTrue(sample(raw)["等效焦距"].contains("无额外裁切时约 52 mm"))
    XCTAssertNil(sample(raw).fields["等效焦距"]?.n)
    raw.removeValue(forKey:"ExifIFD:FocalLength")
    raw["ExifIFD:Doc1:FocalLength"] = "8.2"
    raw["ExifIFD:Doc1:Copy1:FocalLengthIn35mmFormat"] = "16"
    raw["Canon:Doc1:Copy1:FocalLength"] = "8.2"
    raw["File:Doc1:FileType"] = "JPEG"
    XCTAssertTrue(sample(raw)["等效焦距"].contains("约 17 mm"))
    for fps in ["50","59.94","60"] {
      raw["Track1:Main:VideoFrameRate"] = fps
      XCTAssertEqual(sample(raw)["等效焦距"],"—")
    }
    raw["Track1:Main:VideoFrameRate"] = "25"
    raw["Canon:MovieDigitalIS"] = "1"
    XCTAssertEqual(sample(raw)["等效焦距"],"—")
    raw["ExifIFD:FocalLengthIn35mmFormat"] = "21"
    XCTAssertEqual(sample(raw)["等效焦距"],"21 mm")
    XCTAssertEqual(sample(raw).raw["ExifIFD:Doc1:FocalLength"],"8.2")
    XCTAssertEqual(sample(["Sony:CropMode":"S35","EXIF:FocalLength":"35"])["等效焦距"],"—")
  }
  func testMissing() {
    let c = sample([
      "Track1:Main:VideoFrameRate": "30000/1001", "Main:ExposureTime": "1/60", "Main:ISO": "0",
      "Main:Model": "",
    ])
    for k in ["拍摄 fps", "ISO", "快门角度", "相机型号"] { XCTAssertEqual(c[k], "—") }
    XCTAssertEqual(c.fields["回放 fps"]!.n!, 29.97003, accuracy: 0.00001)
  }
  func testTimed() {
    let c = sample([
      "XML:Main:DeviceModelName": "Studio A", "XML:Main:VideoFormatVideoFrameCaptureFps": "50p",
      "Track3:Doc1:ExposureTime": "0.01", "Track3:Doc1:ISO": "200", "Track3:Doc2:Copy1:ISO": "1600",
      "Main:Model": "Studio B",
    ])
    XCTAssertTrue(c.search.contains("Studio A"))
    XCTAssertTrue(c["相机型号"].contains("冲突"))
    XCTAssertEqual(c["ISO"], "200–1600 · 采样范围")
    XCTAssertEqual(c["快门"], "1/100 s · 仅单点")
    XCTAssertEqual(c.fields["快门角度"]?.n, 180)
    XCTAssertEqual(sample(["M:ShutterSpeed": "0.01665"])["快门"], "0.01665 s")
  }
  func testFolder() throws {
    let d = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: d, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: d) }
    for i in 0..<200 { try Data().write(to: d.appendingPathComponent("-镜头 '$ \(i).mov")) }
    let s = d.appendingPathComponent("-镜头 '$ 10.srt")
    try Data(
      "1\n00:00:00,000 --> 00:00:00,100\n[iso: 400]\n\n2\n00:00:00,100 --> 00:00:00,200\n[iso: 800]"
        .utf8
    ).write(to: s)
    let start = Date()
    let files = try scan(d).1
    print("200 files, enumeration seconds", Date().timeIntervalSince(start))
    XCTAssertEqual(files.count, 200)
    let input = try XCTUnwrap(files.first { !$0.sides.isEmpty })
    XCTAssertEqual(input.url.lastPathComponent, "-镜头 '$ 10.mov")
    let fingerprint = input.fingerprint
    XCTAssertEqual(sample(sidecars(input.sides))["ISO"], "400–800 · 采样范围")
    XCTAssertNotNil(sidecars([s, s])["冲突:srt"])
    try Data().write(to: s)
    XCTAssertNotEqual(input.fingerprint, fingerprint)
    let x = d.appendingPathComponent("video.xml")
    try Data(#"<Root><Device modelName="Camera"/><VideoFrame captureFps="120p"/></Root>"#.utf8)
      .write(to: x)
    XCTAssertEqual(sample(sidecars([x]))["拍摄 fps"], "120 fps")
    try Data("<!DOCTYPE Root><Root/>".utf8).write(to: x)
    XCTAssertNotNil(sidecars([x])["错误:xml"])
  }

  func testConstantSamplesAndKelvin() {
    var raw = ["XML:Main:DeviceManufacturer": "Sony", "XML:Main:VideoFormatVideoFrameCaptureFps": "25p"]
    for i in 1...12 {
      raw["Track2:Doc\(i):ExposureTime"] = "1/50"
      raw["Track2:Doc\(i):ISO"] = "320"
      raw["Track2:Doc\(i):WhiteBalance"] = "6"
    }
    let c = sample(raw)
    XCTAssertEqual(c["ISO"], "320")
    XCTAssertEqual(c["快门"], "1/50 s")
    XCTAssertEqual(c["快门角度"], "180.00°")
    XCTAssertTrue(c.fields["快门"]!.source.contains("×12"))
    XCTAssertEqual(c["白平衡"], "自定义")
    XCTAssertEqual(c["色温"], "—")
    raw["Sony:Main:ColorTemperature"] = "0"
    XCTAssertEqual(sample(raw)["色温"], "—")
    raw["Sony:Main:ColorTemperature"] = "5650"
    XCTAssertEqual(sample(raw)["色温"], "5650 K")
  }

  func testStartupFallback() throws {
    let d = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: d, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: d) }
    let child = d.appendingPathComponent("child", isDirectory: true)
    try fm.createDirectory(at: child, withIntermediateDirectories: true)
    XCTAssertEqual(try startupScan(child, fallback: d).0, child)
    try fm.removeItem(at: child)
    XCTAssertEqual(try startupScan(child, fallback: d).0, d)
    XCTAssertThrowsError(try startupScan(child, fallback: child))
  }

  #if os(macOS)
  @MainActor func testModesAndLayout() async throws {
    _ = NSApplication.shared
    let old = defaults.object(forKey: "icons")
    defer { defaults.set(old, forKey: "icons") }
    let m = Browser()
    for icons in [false, true] {
      m.icons = icons
      XCTAssertEqual(Browser().icons, icons)
      let host = NSHostingController(rootView: WindowView(m: m))
      let size = host.sizeThatFits(in: NSSize(width: 1200, height: 740))
      XCTAssertGreaterThanOrEqual(size.width, 1199)
      XCTAssertGreaterThanOrEqual(size.height, 739)
      m.message = "读取失败"
      XCTAssertGreaterThanOrEqual(host.sizeThatFits(in: NSSize(width: 1200, height: 740)).height, 739)
      m.work?.cancel()
    }
    let missing = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
    let frame = await thumbnail(missing)
    XCTAssertNil(frame)
    m.rows = [sample(["M:Model":"B"]), sample(["M:Model":"A"])]
    XCTAssertEqual(m.visible("相机型号", ascending: true).first?["相机型号"], "A")
  }
  #endif

  // Synthetic camera local set. No camera media or identifiers are used.
  func packet(_ temperature: Int?) -> [UInt8] {
    var fields: [UInt8] = [
      0x81, 0x09, 0, 8, 0,0,0,1, 0,0,0,125,
      0x81, 0x0b, 0, 2, 1,144,
      0x81, 0x0d, 0, 1, 0
    ]
    fields += [0x32,0x10,0,16,6,14,43,52,4,1,1,6,14,6,4,1,1,1,5,8]
    if let k = temperature { fields += [0x81,0x0e,0,2,UInt8(k >> 8),UInt8(k & 255)] }
    var bytes: [UInt8] = [0,28] + Array(repeating: 0, count: 26)
    bytes += [6,14,43,52,2,83,1,1,12,2,1,1,2,1,0,0,131,0,0,UInt8(fields.count)]
    return bytes + fields
  }

  func movie(_ kelvin: Int) -> Data {
    func be(_ x: Int) -> Data {
      var v = UInt32(x).bigEndian
      return withUnsafeBytes(of: &v) { Data($0) }
    }
    func box(_ name: String, _ value: Data) -> Data {
      be(value.count + 8) + Data(name.utf8) + value
    }
    let sample = Data(packet(kelvin))
    let header = box("ftyp", Data("isom0000isom".utf8))
    let desc = box("stsd", be(0) + be(1) + box("rtmd", be(0)+be(1)))
    let size = box("stsz", be(0)+be(sample.count)+be(2))
    let offset = box("stco", be(0)+be(1)+be(header.count+8))
    let chunks = box("stsc", be(0)+be(1)+be(1)+be(2)+be(1))
    let table = box("stbl", desc + size + offset + chunks)
    let track = box("trak", box("mdia", box("minf", table)))
    return header + box("mdat", sample + sample) + box("moov", track)
  }

  func testCaptureCurve() throws {
    var bytes = packet(nil)
    let packet = try XCTUnwrap(RTMD.parse(bytes))
    var c = sample(["Codec:TransferCharacteristics":"BT.709","XML:PictureProfile":"PP7"])
    XCTAssertEqual(c["Gamma"], "—")
    for i in 0..<2 { c.applyPacket(i, packet) }
    c.normalize()
    XCTAssertEqual(c["Gamma"], "S-Log2")
    XCTAssertTrue(c.fields["Gamma"]?.source.contains("×2") == true)
    bytes[bytes.count - 8] ^= 1
    var other = sample([:])
    other.applyPacket(0, try XCTUnwrap(RTMD.parse(bytes)))
    other.normalize()
    XCTAssertEqual(other["Gamma"], "—")
    XCTAssertTrue(other.raw.keys.contains { $0.hasSuffix("CaptureGammaUL") })
    XCTAssertEqual(sample(["XML:GammaEquation":"S-Log3"])["Gamma"], "S-Log3")
    XCTAssertEqual(equation("060e2b34.0401010d.04010101.010b0000"), "HLG")
  }
  func testRTMD() throws {
    XCTAssertNil(RTMD.parse(packet(nil))?.kelvin)
    XCTAssertNil(RTMD.parse(packet(65535))?.kelvin)
    XCTAssertNil(RTMD.parse(packet(40000))?.kelvin)
    var unrelated = packet(5300)
    unrelated[40] = 1
    XCTAssertNil(RTMD.parse(unrelated)?.kelvin)
    XCTAssertNil(RTMD.parse(Array(packet(5200).dropLast())))
    XCTAssertEqual(RTMD.parse(packet(5200))?.kelvin, 5200)
    let u = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString+".mp4")
    defer { try? fm.removeItem(at: u) }
    try movie(5150).write(to: u)
    var temperatures: [Int] = []
    try RTMD.read(u) { _, p in temperatures.append(p.kelvin ?? 0) }
    XCTAssertEqual(temperatures, [5150,5150])
    let dynamic = sample(["RTMD:Doc1:0x810E:ColorTemperature":"3600",
                          "RTMD:Doc2:0x810E:ColorTemperature":"5000"])
    XCTAssertEqual(dynamic["色温"], "3600 K–5000 K · 采样范围")
  }

  #if os(macOS)
  #if DEBUG
  @MainActor func testWindowNavigationGeometry() async throws {
    _ = NSApplication.shared
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true).resolvingSymlinksInPath()
    let a = root.appendingPathComponent("A",isDirectory:true)
    let b = root.appendingPathComponent("B",isDirectory:true)
    for u in [a,b] { try fm.createDirectory(at:u,withIntermediateDirectories:true) }
    try movie(4800).write(to:a.appendingPathComponent("first.mp4"))
    try movie(5000).write(to:a.appendingPathComponent("second.mp4"))
    let keys = ["icons","recent","tool","launchMode","customPath"]
    let saved = keys.map { defaults.object(forKey:$0) }
    defer {
      try? fm.removeItem(at:root)
      for (key,v) in zip(keys,saved) { defaults.set(v,forKey:key) }
    }
    defaults.set("custom",forKey:"launchMode")
    defaults.set(a.path,forKey:"customPath")
    defaults.set(ProcessInfo.processInfo.environment["CLIP_TEST_TOOL"],forKey:"tool")
    for scheme in [ColorScheme.light,.dark] {
      let m = Browser()
      let host = NSHostingView(rootView: WindowView(m:m).environment(\.colorScheme,scheme))
      let win = NSWindow(contentRect:NSRect(x:40,y:40,width:1100,height:710),
                         styleMask:[.titled,.resizable],backing:.buffered,defer:false)
      win.isReleasedWhenClosed = false
      win.contentView = host
      win.orderFrontRegardless()
      defer { win.orderOut(nil); win.close(); m.cancel() }
      func views(_ v:NSView) -> [NSView] { [v] + v.subviews.flatMap { views($0) } }
      func check(_ dir: URL) async throws {
        try await Task.sleep(nanoseconds:120_000_000)
        await m.work?.value
        try await Task.sleep(nanoseconds:150_000_000)
        win.contentView?.layoutSubtreeIfNeeded()
        win.displayIfNeeded()
        XCTAssertEqual(m.folder?.path,dir.path)
        let children = views(host)
        func rect(_ id:String) throws -> NSRect {
          let v = try XCTUnwrap(children.first { $0.identifier?.rawValue == id },id)
          return v.convert(v.bounds,to:nil)
        }
        let bar = try rect("controls")
        XCTAssertEqual(bar.height,44,accuracy:1)
        XCTAssertEqual(bar.maxY,win.contentLayoutRect.maxY,accuracy:2)
        let panel = try rect("details")
        XCTAssertEqual(panel.maxY,bar.minY,accuracy:2)
        XCTAssertGreaterThan(panel.height,450)
        if dir == a {
          XCTAssertNotNil(m.current)
          let title = try rect("filename")
          XCTAssertGreaterThan(title.height,5)
          XCTAssertLessThanOrEqual(title.maxY,bar.minY)
          XCTAssertGreaterThan(title.maxY,bar.minY-35)
        } else { XCTAssertNil(m.current) }
        if m.icons {
          let tiles = try rect("tiles")
          XCTAssertEqual(tiles.maxY,bar.minY,accuracy:2)
        } else {
          let table = try XCTUnwrap(children.compactMap { $0 as? NSTableView }.first { $0.tableColumns.count > 5 })
          let header = try XCTUnwrap(table.headerView)
          let frame = header.convert(header.bounds,to:nil)
          XCTAssertGreaterThan(frame.height,5)
          XCTAssertLessThanOrEqual(frame.maxY,bar.minY+1)
          XCTAssertGreaterThan(frame.maxY,bar.minY-12)
          XCTAssertEqual(table.numberOfRows,dir == a ? 2 : 0)
        }
      }
      for icons in [false,true] {
        m.icons = icons
        win.setContentSize(NSSize(width:900,height:545))
        try await check(a)
        m.selection = m.rows.last?.id
        try await check(a)
        m.open(b)
        try await check(b)
        win.setContentSize(NSSize(width:1220,height:810))
        m.go(true)
        try await check(a)
        m.go(false)
        try await check(b)
        m.open(a)
        try await check(a)
        m.refresh()
        try await check(a)
      }
    }
  }
  #endif
  @MainActor func testTableAppearance() async throws {
    _ = NSApplication.shared
    let browser = Browser()
    func find(_ view: NSView) -> NSTableView? {
      if let t = view as? NSTableView { return t }
      for child in view.subviews { if let t = find(child) { return t } }
      return nil
    }
    XCTAssertNil(Finish.system.scheme)
    for finish in [Finish.silver, Finish.graphite] {
      let host = NSHostingView(rootView: GridView(model: browser)
        .environment(\.colorScheme, try XCTUnwrap(finish.scheme)))
      host.frame = NSRect(x: 0, y: 0, width: 640, height: 320)
      host.layoutSubtreeIfNeeded()
      let table = try XCTUnwrap(find(host))
      XCTAssertEqual(table.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]),
                     finish == .silver ? .aqua : .darkAqua)
      let color = try XCTUnwrap(table.backgroundColor.usingColorSpace(.sRGB))
      XCTAssertEqual(color.redComponent > 0.5, finish == .silver)
    }
  }
  @MainActor func testAutomaticReadAndNavigation() async throws {
    let keys = ["favorites", "recent", "tool"]
    let saved = keys.map { defaults.object(forKey: $0) }
    defer { for (key, value) in zip(keys,saved) { defaults.set(value, forKey: key) } }
    defaults.removeObject(forKey: "favorites")
    if let tool = ProcessInfo.processInfo.environment["CLIP_TEST_TOOL"] {
      defaults.set(tool, forKey: "tool")
    }
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
      .resolvingSymlinksInPath()
    let dir = root.appendingPathComponent("Inputs", isDirectory: true)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let file = dir.appendingPathComponent("selected.mp4")
    try movie(5200).write(to: file)
    try Data().write(to: dir.appendingPathComponent("bad.mov"))
    let m = Browser()
    defer { m.cancel() }
    await m.navigation.add([dir,root,dir,file])
    XCTAssertEqual(FolderTree().favorites, [dir.path,root.path])
    m.navigation.favorites.swapAt(0,1)
    XCTAssertEqual(FolderTree().favorites, [root.path,dir.path])
    m.navigation.remove(dir.path)
    XCTAssertEqual(FolderTree().favorites, [root.path])
    XCTAssertTrue(fm.fileExists(atPath: file.path))
    for k in [5200, 5900] {
      if k != 5200 { try (movie(k) + Data([0])).write(to: file) }
      m.open(file)
      await m.work?.value
      XCTAssertEqual(m.selection?.lastPathComponent, "selected.mp4")
      for _ in 0..<200 {
        if m.current?["色温"] == "\(k) K" { break }
        try await Task.sleep(nanoseconds: 50_000_000)
      }
      print("Synthetic selection", m.current?.id.lastPathComponent ?? "-", m.current?.status ?? "-", m.rows.map { $0.status })
      XCTAssertEqual(m.current?["快门"], "1/125 s")
      XCTAssertEqual(m.current?["Gamma"], "S-Log2")
      XCTAssertEqual(m.current?["ISO"], "400")
      XCTAssertEqual(m.current?["色温"], "\(k) K")
      XCTAssertEqual(m.navigation.selected, dir.path)
      XCTAssertTrue(m.navigation.expanded.contains(root.path))
      XCTAssertTrue(m.navigation.children[root.path]?.contains(dir.path) == true)
    }
    m.open(dir)
    m.open(root)
    await m.work?.value
    XCTAssertEqual(m.navigation.selected, root.path)
    XCTAssertTrue(m.rows.isEmpty)
  }
  #endif
}
