import XCTest

@testable import ClipInspector

final class ClipTests: XCTestCase {
  func sample(_ raw: [String: String]) -> Clip {
    var c = Clip(id: URL(fileURLWithPath: "/tmp/-🎬 片段' $.mov"), raw: raw)
    c.normalize()
    return c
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
    XCTAssertEqual(c["ISO"], "200–1600 · 样本 ×2")
    XCTAssertEqual(c["快门"], "1/100 s · 样本 ×1")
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
    XCTAssertEqual(sample(sidecars(input.sides))["ISO"], "400–800 · 样本 ×2")
    XCTAssertNotNil(sidecars([s, s])["冲突:srt"])
    try Data().write(to: s)
    XCTAssertNotEqual(input.fingerprint, fingerprint)
    let x = d.appendingPathComponent("video.xml")
    try Data(#"<Root><Device modelName="Camera"/><VideoFrame captureFps="120p"/></Root>"#.utf8)
      .write(to: x)
    XCTAssertEqual(sample(sidecars([x]))["拍摄 fps"], "120")
    try Data("<!DOCTYPE Root><Root/>".utf8).write(to: x)
    XCTAssertNotNil(sidecars([x])["错误:xml"])
  }
}
