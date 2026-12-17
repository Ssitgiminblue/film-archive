import AppKit
import Foundation
import ImageIO
import JavaScriptCore
import Vision

@MainActor struct SelfTest {
  static func check(_ condition: @autoclosure () throws -> Bool, _ text: String) throws {
    if try !condition() { throw ArchiveError("TEST: \(text)") }
  }
  static func run() throws {
    for aspect: CGFloat in [2.0 / 3, 3.0 / 2, 1, 1.0 / 4, 4] {
      for bounds in [
        CGSize(width: 1200, height: 500), CGSize(width: 400, height: 700),
        CGSize(width: 320, height: 180),
      ] {
        let size = PhotoLayout.fit(aspect: aspect, inside: bounds)
        try check(
          size.width <= bounds.width + 0.001 && size.height <= bounds.height + 0.001,
          "photo fits both viewport dimensions")
        try check(abs(size.width / size.height - aspect) < 0.001, "photo aspect preserved")
      }
    }
    print("Portrait, landscape, square, panoramic photo fit and resized viewport bounds: PASS")
    var summaryRoll = Roll()
    summaryRoll.camera = "Nikon FM2"
    summaryRoll.film = "Kodak Verita"
    summaryRoll.filmSpeed = "200"
    var summaryFrame = Frame(rollID: summaryRoll.id, number: 7)
    summaryFrame.lens = "50mm"
    summaryFrame.aperture = "f/2.8"
    summaryFrame.shutter = "1/250"
    summaryFrame.notes = "first\nsecond"
    let summary = FrameSummary.text(frame: summaryFrame, roll: summaryRoll)
    try check(
      summary.contains("Nikon FM2") && summary.contains("f/2.8") && !summary.contains("f/f/")
        && !summary.contains("\n"), "single-line metadata summary")
    try RollNamingTests.run()
    try RollDraftTests.run()
    try HelperTests.run()
    try check(
      MapPoint(91, 0) == nil && MapPoint(.nan, 0) == nil && MapPoint(nil, 0) == nil,
      "invalid map coordinates")
    let mapHTML = GoogleMap.Coordinator.html(
      key: "test</script><script>alert(1)</script>", point: MapPoint(37.5, 127))
    try check(!mapHTML.contains("test</script>"), "map key HTML escaping")
    let script = mapHTML.components(separatedBy: "<script>")[1].components(
      separatedBy: "</script>")[0]
    let encoded = String(data: try JSONEncoder().encode(script), encoding: .utf8)!
    let context = JSContext()!
    context.evaluateScript("new Function(" + encoded + ")")
    try check(context.exception == nil, "embedded map JavaScript syntax")
    print("Map coordinate validation, HTML escaping, embedded JavaScript syntax: PASS")
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(
      "FilmArchive-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let s = try ArchiveStore(root: root.appendingPathComponent("Library"))
    var r = Roll()
    r.title = "테스트 <롤> & 보관"
    r.film = "Portra 400"
    r.camera = "Nikon F3"
    r.storage = "A/02"
    try s.save(r)
    let data = Data(
      "{\"schemaVersion\":1,\"rollID\":\"\(r.id)\",\"frames\":[{\"number\":1,\"capturedAt\":\"2026-10-27T14:30:00+09:00\",\"latitude\":37.5,\"longitude\":126.9,\"lens\":\"50mm\",\"aperture\":\"2.8\",\"shutter\":\"1/250\",\"notes\":\"<scene> & test\"}]}"
        .utf8)
    try check(try s.importJSON(data, roll: r) == 1, "JSON import count")
    var f = try s.frames(r.id)[0]
    let invalid = Data(
      "{\"schemaVersion\":1,\"rollID\":\"\(r.id)\",\"frames\":[{\"number\":2},{\"number\":3,\"latitude\":91,\"longitude\":0}]}"
        .utf8)
    do {
      _ = try s.importJSON(invalid, roll: r)
      throw ArchiveError("invalid GPS accepted")
    } catch let e as ArchiveError {
      try check(e.message != "invalid GPS accepted", "GPS rejection")
    }
    try check(try s.frames(r.id).count == 1, "invalid import atomic")
    do {
      try s.save(Frame(rollID: r.id, number: 1))
      throw ArchiveError("duplicate accepted")
    } catch let e as ArchiveError {
      try check(e.message != "duplicate accepted", "unique frame constraint")
    }
    let cs = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
      data: nil, width: 900, height: 220, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(NSColor.black.cgColor)
    ctx.fill(CGRect(x: 0, y: 0, width: 900, height: 220))
    for i in 0..<3 {
      ctx.setFillColor(NSColor.white.cgColor)
      ctx.fill(CGRect(x: 20 + i * 295, y: 20, width: 270, height: 180))
    }
    let img = ctx.makeImage()!
    let source = root.appendingPathComponent("source.png")
    try Imaging.png(img, to: source)
    let hash = try OriginalWriter.digest(source)
    guard let thumb = PreviewCache.decode(source, pixels: 160) else {
      throw ArchiveError("preview decode failed")
    }
    try check(max(thumb.width, thumb.height) <= 160, "preview pixel limit")
    try check(
      abs(Double(thumb.width) / Double(thumb.height) - 900.0 / 220.0) < 0.15, "preview aspect ratio"
    )
    try check(
      PreviewCache.decode(root.appendingPathComponent("missing.png"), pixels: 160) == nil,
      "missing preview fails safely")
    print("Downsampled preview size, aspect ratio, missing file handling: PASS")
    f.image = try s.copyImage(source)
    f.originalPath = source.path
    try s.save(f)
    let out = root.appendingPathComponent("metadata.jpg")
    try Imaging.exportJPEG(source: source, to: out, frame: f, roll: r)
    try check(try OriginalWriter.digest(source) == hash, "source preserved")
    let jpg = CGImageSourceCreateWithURL(out as CFURL, nil)!
    let props = CGImageSourceCopyPropertiesAtIndex(jpg, 0, nil) as! [String: Any]
    let gps = props[kCGImagePropertyGPSDictionary as String] as! [String: Any]
    let exif = props[kCGImagePropertyExifDictionary as String] as! [String: Any]
    try check(
      abs((gps[kCGImagePropertyGPSLatitude as String] as? Double ?? 0) - 37.5) < 0.001,
      "EXIF GPS round trip")
    try check(
      exif[kCGImagePropertyExifDateTimeOriginal as String] as? String == "2026:10:27 05:30:00",
      "EXIF UTC timestamp")
    try check(XMLParser(data: Imaging.xmp(f, r)).parse(), "valid escaped XMP")
    // Exercise actual bundled ExifTool and atomic replacement on a temporary JPEG.
    var originalFrame = f
    originalFrame.originalPath = out.path
    originalFrame.notes = "원본 기록 테스트"
    originalFrame.latitude = -33.9
    originalFrame.longitude = 151.2
    let jpegBefore = try OriginalWriter.digest(out)
    let pixelsBefore = CGImageSourceCreateImageAtIndex(jpg, 0, nil)!.dataProvider!.data! as Data
    let originalBackup = try OriginalWriter.write(originalFrame, roll: r)
    try check(try OriginalWriter.digest(originalBackup) == jpegBefore, "original backup SHA256")
    let updated = CGImageSourceCreateWithURL(out as CFURL, nil)!
    let pixelsAfter = CGImageSourceCreateImageAtIndex(updated, 0, nil)!.dataProvider!.data! as Data
    try check(pixelsBefore == pixelsAfter, "lossless original pixels")
    let updatedProps = CGImageSourceCopyPropertiesAtIndex(updated, 0, nil) as! [String: Any]
    let updatedGPS = updatedProps[kCGImagePropertyGPSDictionary as String] as! [String: Any]
    try check(
      updatedGPS[kCGImagePropertyGPSLatitudeRef as String] as? String == "S",
      "original GPS hemisphere")
    let boxes = Imaging.split(img, count: 3, vertical: false)
    try check(boxes.count == 3 && boxes[2].maxX == 900, "split boundary")
    let detected = try Imaging.detect(img)
    print("Vision synthetic rectangle candidates: \(detected.count)")
    let label = root.appendingPathComponent("label.png")
    try Imaging.label(r, to: label)
    let qr = try Imaging.cg(label)
    let request = VNDetectBarcodesRequest()
    request.symbologies = [.qr]
    try VNImageRequestHandler(cgImage: qr).perform([request])
    try check(
      request.results?.first?.payloadStringValue == "filmarchive://roll/\(r.id)", "QR decode")
    let backup = root.appendingPathComponent("Backup")
    try s.snapshot(to: backup)
    let restored = try ArchiveStore(root: backup)
    try check(try restored.frames(r.id)[0].image == f.image, "snapshot DB")
    try check(
      FileManager.default.fileExists(
        atPath: backup.appendingPathComponent("images/\(f.image)").path), "snapshot image")
    try check(
      !FileManager.default.fileExists(atPath: backup.appendingPathComponent("oauth.json").path),
      "credentials excluded")
    let archive = root.appendingPathComponent("snapshot.zip")
    let zipProcess = Process()
    zipProcess.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    zipProcess.arguments = ["-c", "-k", "--keepParent", backup.path, archive.path]
    try zipProcess.run()
    zipProcess.waitUntilExit()
    try check(zipProcess.terminationStatus == 0, "ZIP creation")
    let extracted = root.appendingPathComponent("Extracted")
    let unzipProcess = Process()
    unzipProcess.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    unzipProcess.arguments = ["-x", "-k", archive.path, extracted.path]
    try unzipProcess.run()
    unzipProcess.waitUntilExit()
    try check(unzipProcess.terminationStatus == 0, "ZIP extraction")
    let fromZip = try ArchiveStore(root: extracted.appendingPathComponent("Backup"))
    try check(try fromZip.frames(r.id)[0].notes == f.notes, "ZIP restore payload")
    try check(
      try OriginalWriter.digest(fromZip.imageURL(f)!) == OriginalWriter.digest(s.imageURL(f)!),
      "ZIP restore image SHA256")
    print("ZIP creation, extraction, restored DB and image hash: PASS")
    print(
      "DB, import validation/atomicity, unique frame numbers, image copy, EXIF, XMP, QR, crop, snapshot: PASS"
    )
  }
}
