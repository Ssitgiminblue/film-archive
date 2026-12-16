import CryptoKit
import Foundation

struct OriginalWriter {
  static var tool: String {
    let configured = UserDefaults.standard.string(forKey: "exiftool") ?? ""
    return
      ([
        configured, Bundle.main.resourceURL?.appendingPathComponent("ExifTool/exiftool").path ?? "",
        "/opt/homebrew/bin/exiftool", "/usr/local/bin/exiftool",
      ].first { !$0.isEmpty && FileManager.default.isExecutableFile(atPath: $0) }) ?? ""
  }
  static func digest(_ url: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var hash = SHA256()
    while let d = try handle.read(upToCount: 1024 * 1024), !d.isEmpty { hash.update(data: d) }
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
  }
  static func write(_ frame: Frame, roll: Roll) throws -> URL {
    guard !tool.isEmpty else { throw ArchiveError("원본 기록에는 ExifTool이 필요합니다. 설정의 설치 안내를 확인하세요.") }
    guard let path = frame.originalPath else {
      throw ArchiveError("이 프레임은 스트립에서 생성되었거나 원본 경로가 없습니다. JPEG 사본 내보내기를 사용하세요.")
    }
    let original = URL(fileURLWithPath: path)
    guard ["jpg", "jpeg", "tif", "tiff"].contains(original.pathExtension.lowercased()) else {
      throw ArchiveError("MVP 원본 기록은 JPEG/TIFF만 지원합니다.")
    }
    guard !((try original.resourceValues(forKeys: [.isSymbolicLinkKey])).isSymbolicLink ?? false)
    else { throw ArchiveError("심볼릭 링크에는 기록하지 않습니다.") }
    let before = try digest(original)
    let stage = original.deletingLastPathComponent().appendingPathComponent(
      ".filmarchive-\(UUID().uuidString).\(original.pathExtension)")
    let backup = original.appendingPathExtension("filmarchive-backup-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: stage) }
    try FileManager.default.copyItem(at: original, to: stage)
    var args = [
      "-overwrite_original", "-charset", "filename=UTF8",
      "-EXIF:ImageDescription=Roll \(roll.id); frame \(frame.number); \(frame.notes)",
      "-XMP-dc:Description=\(roll.title) / \(roll.filmDescription) / \(roll.storage) / frame \(frame.number) / \(frame.notes)",
      "-XMP-dc:Identifier=\(roll.id)",
    ]
    if !roll.camera.isEmpty { args.append("-EXIF:Model=\(roll.camera)") }
    if !frame.lens.isEmpty { args.append("-EXIF:LensModel=\(frame.lens)") }
    if let aperture = Double(frame.aperture), aperture > 0 {
      args.append("-EXIF:FNumber=\(aperture)")
    }
    if !frame.shutter.isEmpty {
      let values = frame.shutter.split(separator: "/").compactMap { Double($0) }
      if values.count == 2, values[0] > 0, values[1] > 0 {
        args.append("-EXIF:ExposureTime=\(values[0]/values[1])")
      } else if values.count == 1, values[0] > 0 {
        args.append("-EXIF:ExposureTime=\(values[0])")
      }
    }
    if let date = ISO8601DateFormatter().date(from: frame.capturedAt) {
      let df = DateFormatter()
      df.locale = Locale(identifier: "en_US_POSIX")
      df.timeZone = TimeZone(secondsFromGMT: 0)
      df.dateFormat = "yyyy:MM:dd HH:mm:ss"
      args += [
        "-EXIF:DateTimeOriginal=\(df.string(from:date))", "-EXIF:OffsetTimeOriginal=+00:00",
        "-XMP-exif:DateTimeOriginal=\(frame.capturedAt)",
      ]
    }
    if let lat = frame.latitude, let lon = frame.longitude {
      args += [
        "-EXIF:GPSLatitude=\(abs(lat))", "-EXIF:GPSLatitudeRef=\(lat >= 0 ? "N":"S")",
        "-EXIF:GPSLongitude=\(abs(lon))", "-EXIF:GPSLongitudeRef=\(lon >= 0 ? "E":"W")",
        "-XMP-exif:GPSLatitude=\(lat)", "-XMP-exif:GPSLongitude=\(lon)",
      ]
    }
    args.append(stage.path)
    let p = Process()
    p.executableURL = URL(fileURLWithPath: tool)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    try p.run()
    let output = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    guard p.terminationStatus == 0 else {
      throw ArchiveError("ExifTool 실패: \(String(data:output,encoding:.utf8) ?? "")")
    }
    _ = try Imaging.cg(stage)
    guard try digest(original) == before else { throw ArchiveError("작업 중 원본이 바뀌어 기록을 중단했습니다.") }
    try FileManager.default.copyItem(at: original, to: backup)
    guard try digest(backup) == before else { throw ArchiveError("백업 검증 실패. 원본은 유지됩니다.") }
    _ = try FileManager.default.replaceItemAt(original, withItemAt: stage)
    return backup
  }
}
