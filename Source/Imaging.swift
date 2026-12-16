import AppKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import Vision

struct Imaging {
  static func cg(_ url: URL) throws -> CGImage {
    guard let s = CGImageSourceCreateWithURL(url as CFURL, nil),
      let image = CGImageSourceCreateThumbnailAtIndex(
        s, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceCreateThumbnailWithTransform: true,
          kCGImageSourceThumbnailMaxPixelSize: 100000, kCGImageSourceShouldCache: false,
        ] as CFDictionary)
    else { throw ArchiveError("이미지를 읽을 수 없습니다.") }
    return image
  }
  static func xml(_ s: String) -> String {
    s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
      .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
      .replacingOccurrences(of: "'", with: "&apos;")
  }
  static func xmp(_ f: Frame, _ r: Roll) -> Data {
    var attrs: [(String, String)] = [
      ("fa:RollID", r.id), ("fa:FrameNumber", String(f.number)), ("fa:Film", r.film),
      ("fa:FilmSpeed", r.filmSpeed ?? ""), ("fa:FilmFormat", r.normalizedFormat),
      ("fa:Development", r.development ?? ""),
      ("fa:Camera", r.camera), ("fa:Storage", r.storage), ("fa:Lens", f.lens),
      ("fa:Aperture", f.aperture), ("fa:Shutter", f.shutter), ("fa:Notes", f.notes),
    ]
    if !f.capturedAt.isEmpty { attrs.append(("exif:DateTimeOriginal", f.capturedAt)) }
    if let lat = f.latitude, let lon = f.longitude {
      attrs.append(("exif:GPSLatitude", gpsXMP(lat, positive: "N", negative: "S")))
      attrs.append(("exif:GPSLongitude", gpsXMP(lon, positive: "E", negative: "W")))
    }
    let body = attrs.map { "\($0.0)=\"\(xml($0.1))\"" }.joined(separator: "\n  ")
    return Data(
      """
      <?xml version="1.0" encoding="UTF-8"?>
      <x:xmpmeta xmlns:x="adobe:ns:meta/">
       <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
        <rdf:Description rdf:about="" xmlns:fa="https://filmarchive.local/ns/1.0/" xmlns:exif="http://ns.adobe.com/exif/1.0/" \(body) />
       </rdf:RDF>
      </x:xmpmeta>
      """.utf8)
  }
  static func gpsXMP(_ v: Double, positive: String, negative: String) -> String {
    let a = abs(v)
    return String(
      format: "%d,%.6f%@", Int(a), (a - Double(Int(a))) * 60, v >= 0 ? positive : negative)
  }
  static func exportJPEG(source: URL, to out: URL, frame: Frame, roll: Roll) throws {
    guard !FileManager.default.fileExists(atPath: out.path) else {
      throw ArchiveError("출력 파일이 이미 있습니다. 다른 이름을 선택하세요.")
    }
    guard let src = CGImageSourceCreateWithURL(source as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(src, 0, nil),
      let dst = CGImageDestinationCreateWithURL(
        out as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
    else { throw ArchiveError("JPEG 내보내기 준비 실패") }
    var props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any] ?? [:]
    var exif = props[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
    if !frame.capturedAt.isEmpty, let date = ISO8601DateFormatter().date(from: frame.capturedAt) {
      let df = DateFormatter()
      df.locale = Locale(identifier: "en_US_POSIX")
      df.timeZone = TimeZone(secondsFromGMT: 0)
      df.dateFormat = "yyyy:MM:dd HH:mm:ss"
      exif[kCGImagePropertyExifDateTimeOriginal as String] = df.string(from: date)
      exif["OffsetTimeOriginal"] = "+00:00"
    }
    if !frame.lens.isEmpty { exif[kCGImagePropertyExifLensModel as String] = frame.lens }
    if let a = Double(frame.aperture), a > 0 { exif[kCGImagePropertyExifFNumber as String] = a }
    let s = frame.shutter.split(separator: "/").compactMap { Double($0) }
    if s.count == 2, s[0] > 0, s[1] > 0 {
      exif[kCGImagePropertyExifExposureTime as String] = s[0] / s[1]
    } else if s.count == 1, s[0] > 0 {
      exif[kCGImagePropertyExifExposureTime as String] = s[0]
    }
    exif[kCGImagePropertyExifUserComment as String] =
      "Roll \(roll.id), frame \(frame.number). \(frame.notes)"
    props[kCGImagePropertyExifDictionary as String] = exif
    var tiff = props[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
    if !roll.camera.isEmpty { tiff[kCGImagePropertyTIFFModel as String] = roll.camera }
    props[kCGImagePropertyTIFFDictionary as String] = tiff
    if let lat = frame.latitude, let lon = frame.longitude {
      var gps = props[kCGImagePropertyGPSDictionary as String] as? [String: Any] ?? [:]
      gps[kCGImagePropertyGPSLatitude as String] = abs(lat)
      gps[kCGImagePropertyGPSLatitudeRef as String] = lat >= 0 ? "N" : "S"
      gps[kCGImagePropertyGPSLongitude as String] = abs(lon)
      gps[kCGImagePropertyGPSLongitudeRef as String] = lon >= 0 ? "E" : "W"
      props[kCGImagePropertyGPSDictionary as String] = gps
    }
    props[kCGImageDestinationLossyCompressionQuality as String] = 0.97
    CGImageDestinationAddImage(dst, image, props as CFDictionary)
    guard CGImageDestinationFinalize(dst) else {
      try? FileManager.default.removeItem(at: out)
      throw ArchiveError("JPEG 기록 실패")
    }
  }
  static func png(_ image: CGImage, to url: URL) throws {
    guard
      let dst = CGImageDestinationCreateWithURL(
        url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw ArchiveError("PNG 저장 실패") }
    CGImageDestinationAddImage(dst, image, nil)
    guard CGImageDestinationFinalize(dst) else { throw ArchiveError("PNG 저장 실패") }
  }
  static func label(_ r: Roll, to url: URL) throws {
    let filter = CIFilter(name: "CIQRCodeGenerator")!
    filter.setValue(Data("filmarchive://roll/\(r.id)".utf8), forKey: "inputMessage")
    filter.setValue("M", forKey: "inputCorrectionLevel")
    guard let ci = filter.outputImage,
      let qr = CIContext().createCGImage(
        ci.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
        from: ci.extent.applying(CGAffineTransform(scaleX: 8, y: 8)))
    else { throw ArchiveError("QR 생성 실패") }
    let image = NSImage(size: NSSize(width: 1000, height: 420))
    image.lockFocus()
    NSColor.white.setFill()
    NSRect(x: 0, y: 0, width: 1000, height: 420).fill()
    NSGraphicsContext.current?.imageInterpolation = .none
    NSImage(cgImage: qr, size: .zero).draw(in: NSRect(x: 30, y: 40, width: 340, height: 340))
    let text = "\(r.title)\n\(r.filmDescription) · \(r.camera)\n보관: \(r.storage)\n\n\(r.id)"
    (text as NSString).draw(
      in: NSRect(x: 400, y: 45, width: 570, height: 330),
      withAttributes: [.font: NSFont.systemFont(ofSize: 25), .foregroundColor: NSColor.black])
    image.unlockFocus()
    guard let data = image.tiffRepresentation, let rep = NSBitmapImageRep(data: data),
      let png = rep.representation(using: .png, properties: [:])
    else { throw ArchiveError("라벨 저장 실패") }
    try png.write(to: url, options: .atomic)
  }
  static func detect(_ source: CGImage) throws -> [CGRect] {
    let request = VNDetectRectanglesRequest()
    request.maximumObservations = 100
    request.minimumConfidence = 0.45
    request.minimumSize = 0.08
    request.minimumAspectRatio = 0.45
    request.maximumAspectRatio = 1.0
    request.quadratureTolerance = 18
    try VNImageRequestHandler(cgImage: source).perform([request])
    let w = CGFloat(source.width)
    let h = CGFloat(source.height)
    var boxes = (request.results ?? []).map { o -> CGRect in
      let b = o.boundingBox
      return CGRect(x: b.minX * w, y: (1 - b.maxY) * h, width: b.width * w, height: b.height * h)
        .integral
    }
    // Remove nested detections, then order top-to-bottom and left-to-right.
    boxes = boxes.filter { a in
      !boxes.contains { b in
        b != a && b.contains(a) && b.width * b.height > a.width * a.height * 1.05
      }
    }
    let row = (boxes.map(\.height).sorted().dropFirst(boxes.count / 2).first ?? h) * 0.5
    return boxes.sorted { a, b in abs(a.midY - b.midY) < row ? a.minX < b.minX : a.minY < b.minY }
  }
  static func split(_ source: CGImage, count: Int, vertical: Bool) -> [CGRect] {
    let w = CGFloat(source.width)
    let h = CGFloat(source.height)
    return (0..<count).map { i in
      vertical
        ? CGRect(x: 0, y: h * CGFloat(i) / CGFloat(count), width: w, height: h / CGFloat(count))
          .integral
        : CGRect(x: w * CGFloat(i) / CGFloat(count), y: 0, width: w / CGFloat(count), height: h)
          .integral
    }
  }
}
