import Foundation

#if os(Linux)
  import FoundationXML
#endif
let groups = [
  (
    "拍摄",
    [
      "相机型号", "品牌", "拍摄时间", "镜头", "拍摄 fps", "快门", "快门角度", "ISO", "光圈", "等效焦距", "曝光补偿", "白平衡", "色温",
      "Gamma",
    ]
  ),
  ("视频", ["回放 fps", "分辨率", "时长", "编码", "Profile", "码率", "位深", "色度", "原色", "传递", "矩阵", "范围", "封装"]),
  ("音频", ["音频编码", "采样率", "声道", "音频码率"]),
  ("文件", ["文件名", "路径", "大小", "创建", "修改", "扩展名"]),
]
let aliases = [
  "相机型号": "DeviceModelName Model CameraModelName", "品牌": "DeviceManufacturer Make",
  "拍摄时间": "DateTimeOriginal CreationDateValue CreationDate", "镜头": "LensModel LensID",
  "拍摄 fps": "VideoFormatVideoFrameCaptureFps CaptureFrameRate RecordingFrameRate",
  "回放 fps": "VideoFrameRate NominalFPS", "快门": "ExposureTime ShutterSpeed",
  "ISO": "ISO RecommendedExposureIndex ISOSetting ISOSpeedRatings", "光圈": "FNumber Aperture", "等效焦距": "LensZoom35mm FocalLengthIn35mmFormat FocalLengthIn35mmFilm FocalLength35mmEquivalent",
  "曝光补偿": "ExposureCompensation", "白平衡": "WhiteBalance", "色温": "ColorTemperature ColorTemperatureSetting WhiteBalanceKelvin",
  "Gamma": "CaptureGammaEquation CanonLogVersion GammaEquation", "时长": "Seconds Duration",
  "编码": "VideoFormatVideoFrameVideoCodec CompressorID Codec", "Profile": "AVCProfile VideoProfile",
  "码率": "VideoAvgBitrate VideoBitrate EstimatedVideoRate",
  "位深": "BitDepthLuma BitsPerComponent", "色度": "ChromaFormat ChromaSubsampling",
  "原色": "ColorPrimaries", "传递": "TransferCharacteristics", "矩阵": "MatrixCoefficients",
  "范围": "VideoFullRangeFlag", "封装": "FileType", "音频编码": "AudioFormat",
  "采样率": "AudioSampleRate", "声道": "AudioChannels AudioFormatNumOfChannel",
  "音频码率": "AudioAvgBitrate AudioBitrate EstimatedAudioRate",
]
func number(_ s: String) -> Double? {
  let p = s.trimmingCharacters(in: CharacterSet(charactersIn: " pP")).components(separatedBy: "/")
  guard p.count <= 2, let a = Double(p[0]), let b = Double(p.count == 2 ? p[1] : "1"),
    (a / b).isFinite
  else { return nil }
  return a / b
}
private let units: [String: [String: Double]] = [
  "采样率":["khz":1000,"hz":1], "大小":["gb":1e9,"mb":1e6,"kb":1000,"b":1],
  "光圈":[:], "等效焦距":["mm":1], "快门":["ms":0.001,"s":1], "时长":["ms":0.001,"s":1],
  "色温":["k":1], "拍摄 fps":["fps":1], "回放 fps":["fps":1],
  "ISO":[:], "声道":[:], "曝光补偿":["ev":1], "位深":["bit":1]
]
func quantity(_ field: String, _ raw: String) -> Double? {
  var s = raw.lowercased().trimmingCharacters(in: .whitespaces)
  if field == "光圈", s.hasPrefix("f/") { s.removeFirst(2) }
  let suffixes = field.hasSuffix("码率") ?
    ["mbps":1e6,"mb/s":1e6,"mbit/s":1e6,"kbps":1e3,"kbit/s":1e3,"bps":1,"bit/s":1] : units[field] ?? [:]
  if field.hasSuffix("码率"), raw.contains("B/s") { return nil }
  for suffix in suffixes.keys.sorted(by: { $0.count > $1.count }) where s.hasSuffix(suffix) {
    return number(String(s.dropLast(suffix.count))).map { $0 * suffixes[suffix]! }
  }
  return number(s)
}
func displayNumber(_ field: String, _ n: Double) -> String {
  func decimal(_ value: Double, _ digits: Int = 3) -> String {
    var s = String(format: "%.*f", digits, value)
    while s.last == "0" { s.removeLast() }
    if s.last == "." { s.removeLast() }
    return s == "-0" ? "0" : s
  }
  switch field {
  case "快门":
    if n > 0 && n < 1 && abs(1/n - (1/n).rounded()) < 0.000001 {
      return String(format: "1/%.0f s", 1/n)
    }
    return decimal(n, 8) + " s"
  case "光圈": return "f/" + decimal(n, n < 1 ? 2 : 1)
  case "等效焦距": return decimal(n) + " mm"
  case "码率","音频码率": return decimal(n/1e6, n < 1000 ? 6 : 3) + " Mbps"
  case "采样率": return decimal(n/1000) + " kHz"
  case "位深": return decimal(n) + " bit"
  case "曝光补偿": return (n > 0 ? "+" : "") + decimal(n,2) + " EV"
  case "拍摄 fps","回放 fps": return decimal(n) + " fps"
  case "色温": return decimal(n) + " K"
  case "大小":
    for (scale, suffix) in [(1e9," GB"),(1e6," MB"),(1e3," KB")] where n >= scale {
      return decimal(n/scale, 2) + suffix
    }
    return decimal(n) + " B"
  case "时长":
    guard n >= 0 && n < 1e12 else { return "—" }
    let m = Int((n * 1000).rounded())
    let h = m / 3600000
    return (h > 0 ? String(format:"%02ld:",h) : "") +
      String(format:"%02ld:%02ld.%03ld",m/60000%60,m/1000%60,m%1000)
  default: return decimal(n)
  }
}
func namedValue(_ field: String, _ s: String) -> String {
  let key = s.lowercased()
  switch field {
  case "Gamma": return equation(s) ?? s
  case "编码":
    if key.hasPrefix("avc_") { return "AVC" }
    if key.hasPrefix("hevc_") { return "HEVC" }
    return ["avc1":"AVC","avc3":"AVC","h264":"AVC","hvc1":"HEVC","hev1":"HEVC",
            "apch":"ProRes 422 HQ","apcn":"ProRes 422","apcs":"ProRes 422 LT",
            "apco":"ProRes 422 Proxy","ap4h":"ProRes 4444","ap4x":"ProRes 4444 XQ"][key] ?? s
  case "音频编码": return ["twos":"LPCM","sowt":"LPCM","lpcm":"LPCM","alac":"ALAC"][key] ?? s
  case "色度": return ["0":"4:0:0","1":"4:2:0","2":"4:2:2","3":"4:4:4","420":"4:2:0","422":"4:2:2","444":"4:4:4"][s] ?? s
  case "范围": return ["1":"Full","0":"Limited"][s] ?? s
  case "传递": return ["1":"BT.709","2":"未指定","16":"PQ","18":"HLG"][s] ?? s
  case "原色","矩阵": return ["1":"BT.709","2":"未指定","9":"BT.2020"][s] ?? s
  default: return s
  }
}
struct Value: Codable {
  var text: String
  var source: String
  var n: Double?
}
struct Clip: Identifiable, Codable {
  let id: URL
  var raw: [String: String] = [:]
  var fields: [String: Value] = [:]
  var status = "等待读取"
  
  var deep = false
  var search = ""
  subscript(_ key: String) -> String {
    key == "文件名" ? id.lastPathComponent : key == "状态" ? status : fields[key]?.text ?? "—"
  }
  private func v1Reference() -> Int? {
    guard fields["相机型号"]?.text == "Canon PowerShot V1", fields["品牌"]?.text == "Canon",
          fields["封装"]?.text == "MP4", fields["分辨率"]?.text == "3840 × 2160 px",
          let rate = fields["回放 fps"], !rate.text.contains("冲突"), let fps = rate.n,
          [23.976,24,25,29.97,30].contains(where: { abs(fps - $0) < 0.001 }),
          fields["拍摄 fps"].map({ $0.n.map { abs($0-fps) < 0.001 } == true && !$0.text.contains("冲突") }) ?? true
    else { return nil }
    func matching(_ tag:String, _ group:String) -> Set<String> {
      Set(raw.compactMap { k,v in k.hasPrefix(group + ":") && k.hasSuffix(":" + tag) ? v : nil })
    }
    guard matching("ContinuousDrive","Canon") == ["2"], matching("DigitalZoom","Canon") == ["0"],
          raw.contains(where: { $0.key.hasPrefix("Track") && $0.key.hasSuffix(":VideoFrameRate") }),
          !raw.contains(where: { k,v in
            ["MovieDigitalIS","SubjectTrackingIS","MovieCrop","MovieCropping","DigitalIS"]
              .contains(String(k.split(separator:":").last ?? "")) && !["0","off","disabled"].contains(v.lowercased())
          }) else { return nil }
    let values = matching("FocalLength","ExifIFD").union(matching("FocalLength","Canon"))
    guard values.count == 1, let v = values.first, let mm = number(v) else { return nil }
    // Only the two published endpoints. No interpolation from rounded specifications.
    if abs(mm-8.2) < 0.0001 { return 17 }
    if abs(mm-25.6) < 0.0001 { return 52 }
    return nil
  }
  mutating func normalize() {
    fields = [:]
    var index = [String: [String]]()
    for k in raw.keys.sorted() {
      guard let tag = k.components(separatedBy: ":").last, let v = raw[k],
        !["", "unknown", "-", "n/a"].contains(v.lowercased())
      else { continue }
      if ["GammaEquation", "CaptureGammaEquation"].contains(tag), equation(v) == nil { continue }
      if ["FileType","ImageWidth","ImageHeight"].contains(tag) && k.contains(":Doc") { continue }
      if tag == "CanonLogVersion" && (!k.hasPrefix("Canon:") || canonLog(v) == nil) { continue }
      index[tag, default: []].append(k)
    }
    for field in groups.flatMap({ $0.1 }) {
      let tags = (aliases[field] ?? field).components(separatedBy: " ")
      let numeric = units[field] != nil || field.hasSuffix("码率")
      let canon = index["Make"]?.contains { raw[$0] == "Canon" } == true
      func value(_ key: String) -> String {
        let v = raw[key]!
        if field == "Gamma", key.hasSuffix(":CanonLogVersion"), let curve = canonLog(v) { return curve }
        if field == "白平衡" {
          if key.hasPrefix("Canon:"), v == "9" { return "手动（色温）" }
          if key.hasPrefix("ExifIFD:") { return ["1":"手动","0":"自动"][v] ?? v }
        }
        return namedValue(field, v)
      }
      var buckets = [String: [String]]()
      var order = [String]()
      for tag in tags {
        for key in index[tag] ?? [] {
          let parts = key.components(separatedBy: ":")
          let timed = key.hasPrefix("SRT:") || (parts.contains { $0.hasPrefix("Doc") }
            && (key.hasPrefix("Track") || key.hasPrefix("RTMD:") || key.hasPrefix("XML:Timed")))
          if field == "等效焦距" {
            // A JPEG's EXIF describes a still field of view, not the movie crop.
            if parts.contains(where: { $0.hasPrefix("Doc") }),
              ["ExifIFD","IFD0","IFD1","EXIF","XMP-exif"].contains(parts.first ?? "") { continue }
            guard !key.hasPrefix("Composite:"), let mm = quantity(field,raw[key]!),
                  mm > 0, mm < 65535 else { continue }
            if tag == "LensZoom35mm" && !key.hasPrefix("RTMD:") { continue }
          }
          if field == "镜头", tag == "LensID", number(raw[key]!) != nil { continue }
          if tag.hasPrefix("Estimated"), !order.isEmpty { continue }
          if field == "色度", tag == "ChromaSubsampling", number(raw[key]!) != nil { continue }
          let bucket = (parts.first ?? "") + ":" + tag + (timed ? " · 样本" : "")
          if numeric {
            guard let n = quantity(field, raw[key]!), n.isFinite, n > 0 || field == "曝光补偿" || (field == "大小" && n == 0) else { continue }
            if field == "色温", !(1000...50000).contains(n) { continue }
          }
          if buckets[bucket] == nil { order.append(bucket) }
          buckets[bucket, default: []].append(key)
        }
      }
      if order.contains(where: { !$0.hasPrefix("Composite:") }) {
        order.removeAll { $0.hasPrefix("Composite:") }
      }
      if canon {
        // Prefer EXIF rational exposure and f-number over Canon's quantized APEX.
        if let i = order.firstIndex(where: { $0.hasPrefix("ExifIFD:") }) {
          order.insert(order.remove(at: i), at: 0)
        }
        if field == "白平衡", let i = order.firstIndex(where: { $0.hasPrefix("Canon:") }) {
          order.insert(order.remove(at: i), at: 0)
        }
      }
      guard let first = order.first, let keys = buckets[first] else { continue }
      let values = keys.map(value)
      let nums = numeric ? values.compactMap { quantity(field, $0) } : []
      var label = values[0]
      func format(_ n: Double) -> String { displayNumber(field,n) }
      let timed = first.hasSuffix("样本")
      if numeric, let lo = nums.min(), let hi = nums.max() {
        label = format(lo) + (format(lo) == format(hi) ? "" : "–" + format(hi))
      } else if timed && Set(values).count > 1 {
        label = "多值"
      }
      if field == "白平衡", fields["品牌"]?.text == "Sony", first.hasPrefix("Track"), label == "6" {
        label = "自定义"
      }
      if first.hasPrefix("AV:Estimated") { label = "≈ " + label }
      let qualifier = !timed ? "" : keys.count == 1 ? " · 仅单点" :
        ((numeric ? Set(nums.map(format)).count : Set(values).count) > 1 ? " · 采样范围" : "")
      label += qualifier
      let sources = order.map { bucket in
        bucket.hasSuffix("样本") ? bucket + " ×" + String(buckets[bucket]?.count ?? 0) : bucket
      }
      let conflict =
        order.dropFirst().contains { b in
          if field == "编码"
            && b.components(separatedBy: ":").last != first.components(separatedBy: ":").last
          {
            return false
          }
          return buckets[b]!.contains { k in
            let v = value(k)
            if numeric, let n = quantity(field,v) {
              return !nums.contains { a in
                if canon && first.hasPrefix("ExifIFD:") && b.hasPrefix("Canon:") {
                  if field == "快门" && abs(log2(a/n)) <= 0.125 { return true }
                  if field == "光圈" && abs(2*log2(a/n)) <= 0.125 { return true }
                }
                if field == "时长" || field.hasSuffix("fps") { return abs(a-n) <= 0.0005 }
                return abs(a-n) < max(1e-10,abs(a)*1e-7)
              }
            }
            if field == "白平衡", values.contains("手动（色温）"), v == "手动" { return false }
            return !values.contains(v)
          }
        } || (!timed && (numeric ? Set(nums).count : Set(values).count) > 1)
      fields[field] = Value(
        text: label + (conflict ? " ⚠︎ 冲突" : ""), source: sources.joined(separator: ", "),
        n: numeric ? nums.min() : nil)
      if field == "快门", !conflict, let fps = fields["拍摄 fps"], !fps.text.contains("⚠"),
        !fps.text.contains("–"), let f = fps.n, let lo = nums.min(), let hi = nums.max(),
        hi * f <= 1.00001
      {
        let angle =
          String(format: "%.2f°", 360 * f * lo)
          + (hi == lo ? "" : String(format: "–%.2f°", 360 * f * hi))
        fields["快门角度"] = Value(
          text: angle + qualifier, source: "曝光秒数 × 拍摄 fps × 360", n: 360 * f * lo)
      }
    }
    if fields["分辨率"] == nil, let wk = index["ImageWidth"]?.first,
      let w = raw[wk] {
      let hk = String(wk.dropLast("ImageWidth".count)) + "ImageHeight"
      if let h = raw[hk] {
      fields["分辨率"] = Value(text: w + " × " + h, source: wk + " + " + hk)
      }
    }
    if var v = fields["分辨率"] {
      let dims = v.text.components(separatedBy: " × ").compactMap { Double($0) }
      if dims.count == 2 {
        v.text += " px"
        v.n = dims[0] * dims[1]
        fields["分辨率"] = v
      }
    }
    if fields["等效焦距"] == nil, let reference = v1Reference() {
      // The public specification describes the uncropped field of view only.
      let text = "—（无额外裁切时约 " + String(reference) + " mm，实际裁切未知）"
      fields["等效焦距"] = Value(text:text, source:"Canon PowerShot V1 · 4K 16:9 视频规格", n:nil)
    }
    search = ([id.lastPathComponent] + fields.values.map { $0.text } + raw.values).joined(
      separator: "\n")
  }
}
// Full labels only. The last four bytes alone do not identify the registry.
let captureCurves = [
  "060e2b34040101060e06040101010501": "S-Log",
  "060e2b34040101060e06040101010508": "S-Log2",
  "060e2b34040101010401010101020000": "BT.709",
  "060e2b34040101060401010101060000": "Linear",
  "060e2b340401010d04010101010a0000": "PQ",
  "060e2b340401010d04010101010b0000": "HLG",
]
// ExifTool Canon LogInfo entry 11. OFF carries no positive curve identity.
func canonLog(_ value: String) -> String? {
  switch value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
  case "1","clogv1": return "C-Log"
  case "2","clogv2": return "C-Log2"
  case "3","clogv3": return "C-Log3"
  default: return nil
  }
}
func equation(_ value: String) -> String? {
  let v = value.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
  let hex = v.replacingOccurrences(of: "urn:smpte:ul:", with: "").filter { !" .-".contains($0) }
  if let curve = captureCurves[hex] { return curve }
  return ["clog":"C-Log","clog2":"C-Log2","clog3":"C-Log3","canonlog3":"C-Log3",
          "slog":"S-Log", "slog2":"S-Log2", "slog3":"S-Log3", "bt709":"BT.709",
          "rec709":"BT.709", "hlg":"HLG", "pq":"PQ", "linear":"Linear"][hex]
}
final class SideXML: NSObject, XMLParserDelegate {
  var tags = [String: String]()
  var buffer = ""
  func parser(_ parser: XMLParser, foundCharacters string: String) { buffer += string }
  func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
    let key = String(name.split(separator: ":").last ?? "")
    if ["CaptureGammaEquation","GammaEquation"].contains(key), !buffer.isEmpty {
      tags["XML旁车:\(tags.count):\(key)"] = buffer
    }
    buffer = ""
  }
  func parser(
    _ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
    qualifiedName: String?, attributes a: [String: String] = [:]
  ) {
    buffer = ""
    for (key, val) in a {
      let tag =
        [
          "Device.modelName": "DeviceModelName", "Device.manufacturer": "DeviceManufacturer",
          "VideoFrame.captureFps": "VideoFormatVideoFrameCaptureFps",
          "GammaEquation.value":"GammaEquation", "CaptureGammaEquation.value":"CaptureGammaEquation",
          "CreationDate.value": "CreationDate",
        ][name + "." + key] ?? name + "." + key
      tags["XML旁车:\(tags.count):\(tag)"] = val
    }
  }
}
func sidecars(_ urls: [URL]) -> [String: String] {
  var out = [String: String]()
  for (ext, files) in Dictionary(grouping: urls, by: { $0.pathExtension.lowercased() }) {
    guard files.count == 1 else {
      out["冲突:" + ext] = "多个同名旁车，未采用"
      continue
    }
    let file = files[0]
    guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 16_000_000,
      let s = try? String(contentsOf: file, encoding: .utf8)
    else {
      out["错误:" + ext] = "旁车过大或不可读"
      continue
    }
    if ext == "xml" {
      let d = SideXML()
      let p = XMLParser(data: Data(s.utf8))
      p.delegate = d
      p.shouldResolveExternalEntities = false
      p.externalEntityResolvingPolicy = .never
      if !s.contains("<!DOCTYPE") && p.parse() {
        out.merge(d.tags) { a, _ in a }
      } else {
        out["错误:xml"] = "XML 无效或含 DTD"
      }
    } else {
      let pattern = try! NSRegularExpression(
        pattern: #"(?i)\[(iso|shutter|fnum|focal_len|ct)\s*:\s*([0-9./]+)\s*\]"#)
      for block in s.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n\n") {
        guard
          let time = block.split(separator: "\n").first(where: { $0.contains(" --> ") })?.prefix(
            12),
          String(time).range(of: #"^\d\d:\d\d:\d\d[,.]\d\d\d$"#, options: .regularExpression) != nil
        else { continue }
        for m in pattern.matches(in: block, range: NSRange(block.startIndex..., in: block)) {
          let key = (block as NSString).substring(with: m.range(at: 1)).lowercased()
          let tag = [
            "iso": "ISO", "shutter": "ExposureTime", "fnum": "FNumber", "focal_len": "FocalLength",
            "ct": "ColorTemperature",
          ][key]!
          out["SRT:\(time):\(out.count):\(tag)"] = (block as NSString).substring(
            with: m.range(at: 2))
        }
      }
    }
  }
  return out
}
