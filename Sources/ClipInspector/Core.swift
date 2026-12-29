import Foundation

#if os(Linux)
  import FoundationXML
#endif
let groups = [
  (
    "拍摄",
    [
      "相机型号", "品牌", "拍摄时间", "镜头", "拍摄 fps", "快门", "快门角度", "ISO", "光圈", "焦距", "曝光补偿", "白平衡", "色温",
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
  "ISO": "ISO ISOSetting ISOSpeedRatings", "光圈": "FNumber Aperture", "焦距": "FocalLength",
  "曝光补偿": "ExposureCompensation", "白平衡": "WhiteBalance", "色温": "ColorTemperature ColorTemperatureSetting WhiteBalanceKelvin",
  "Gamma": "CaptureGammaEquation GammaEquation", "时长": "Seconds Duration",
  "编码": "VideoFormatVideoFrameVideoCodec CompressorID Codec", "Profile": "AVCProfile VideoProfile",
  "码率": "VideoAvgBitrate VideoBitrate",
  "位深": "BitDepthLuma BitsPerComponent", "色度": "ChromaFormat ChromaSubsampling",
  "原色": "ColorPrimaries", "传递": "TransferCharacteristics", "矩阵": "MatrixCoefficients",
  "范围": "VideoFullRangeFlag", "封装": "FileType", "音频编码": "AudioFormat",
  "采样率": "AudioSampleRate", "声道": "AudioChannels AudioFormatNumOfChannel",
  "音频码率": "AudioAvgBitrate AudioBitrate",
]
func number(_ s: String) -> Double? {
  let p = s.trimmingCharacters(in: CharacterSet(charactersIn: " pP")).components(separatedBy: "/")
  guard p.count <= 2, let a = Double(p[0]), let b = Double(p.count == 2 ? p[1] : "1"),
    (a / b).isFinite
  else { return nil }
  return a / b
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
  mutating func normalize() {
    fields = [:]
    var index = [String: [String]]()
    for k in raw.keys.sorted() {
      guard let tag = k.components(separatedBy: ":").last, let v = raw[k],
        !["", "unknown", "-", "n/a"].contains(v.lowercased())
      else { continue }
      if ["GammaEquation", "CaptureGammaEquation"].contains(tag), equation(v) == nil { continue }
      index[tag, default: []].append(k)
    }
    for field in groups.flatMap({ $0.1 }) {
      let tags = (aliases[field] ?? field).components(separatedBy: " ")
      let numeric = ["ISO", "快门", "光圈", "焦距", "色温", "拍摄 fps", "回放 fps", "时长", "大小"].contains(field)
      var buckets = [String: [String]]()
      var order = [String]()
      for tag in tags {
        for key in index[tag] ?? [] {
          let parts = key.components(separatedBy: ":")
          let timed = parts.contains(where: { $0.hasPrefix("Doc") }) || key.hasPrefix("SRT:")
          let bucket = (parts.first ?? "") + ":" + tag + (timed ? " · 样本" : "")
          if field == "色温", !(1000...50000).contains(number(raw[key]!) ?? 0) { continue }
          if numeric && (number(raw[key]!) ?? 0) <= 0 { continue }
          if buckets[bucket] == nil { order.append(bucket) }
          buckets[bucket, default: []].append(key)
        }
      }
      guard let first = order.first, let keys = buckets[first] else { continue }
      let values = keys.compactMap { field == "Gamma" ? equation(raw[$0]!) : raw[$0] }
      let nums = values.compactMap(number)
      var label = values[0]
      func format(_ n: Double) -> String {
        if field == "快门" && n < 1 && abs(1 / n - (1 / n).rounded()) < 0.000001 {
          return String(format: "1/%.0f s", 1 / n)
        }
        return (field == "光圈" ? "F" : "") + String(format: "%.8g", n)
          + (["焦距": " mm", "时长": " s", "快门": " s", "色温": " K"][field] ?? "")
      }
      let timed = first.hasSuffix("样本")
      if numeric, let lo = nums.min(), let hi = nums.max() {
        label = format(lo) + (lo == hi ? "" : "–" + format(hi))
      } else if timed && Set(values).count > 1 {
        label = "多值"
      }
      if field == "白平衡", fields["品牌"]?.text == "Sony", first.hasPrefix("Track"), label == "6" {
        label = "自定义"
      }
      let qualifier = !timed ? "" : keys.count == 1 ? " · 仅单点" :
        (Set(values).count > 1 ? " · 采样范围" : "")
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
            let v = raw[k]!
            if numeric, let n = number(v) { return !nums.contains { abs($0 - n) < 0.00001 } }
            return !values.contains(field == "Gamma" ? equation(v) ?? v : v)
          }
        } || (!timed && Set(values).count > 1)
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
      let hk = index["ImageHeight"]?.first, let w = raw[wk], let h = raw[hk]
    {
      fields["分辨率"] = Value(text: w + " × " + h, source: wk + " + " + hk)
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
func equation(_ value: String) -> String? {
  let v = value.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
  let hex = v.replacingOccurrences(of: "urn:smpte:ul:", with: "").filter { !" .-".contains($0) }
  if let curve = captureCurves[hex] { return curve }
  return ["slog":"S-Log", "slog2":"S-Log2", "slog3":"S-Log3", "bt709":"BT.709",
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
