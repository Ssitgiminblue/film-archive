import Foundation

enum FrameValidation {
  static func validate(
    capturedAt: String?,
    latitude: Double?,
    longitude: Double?,
    invalidDateMessage: String = "촬영 시각 예: 2026-10-27T14:30:00+09:00"
  ) throws {
    if let capturedAt, !capturedAt.isEmpty, ISO8601DateFormatter().date(from: capturedAt) == nil {
      throw ArchiveError(invalidDateMessage)
    }
    guard (latitude == nil) == (longitude == nil) else {
      throw ArchiveError("위도와 경도는 함께 입력하세요.")
    }
    if let lat = latitude, let lon = longitude {
      guard lat.isFinite, lon.isFinite, (-90...90).contains(lat), (-180...180).contains(lon) else {
        throw ArchiveError("GPS 범위 오류")
      }
    }
  }

  static func parseCoordinates(latitudeText: String, longitudeText: String) throws -> (Double?, Double?) {
    if !latitudeText.isEmpty, Double(latitudeText) == nil {
      throw ArchiveError("위도는 숫자로 입력하세요.")
    }
    if !longitudeText.isEmpty, Double(longitudeText) == nil {
      throw ArchiveError("경도는 숫자로 입력하세요.")
    }
    return (Double(latitudeText), Double(longitudeText))
  }
}

enum MetadataFormatting {
  static let originalWritableExtensions: Set<String> = ["jpg", "jpeg", "tif", "tiff"]

  static func isOriginalWritable(path: String?) -> Bool {
    guard let path else { return false }
    return originalWritableExtensions.contains(URL(fileURLWithPath: path).pathExtension.lowercased())
  }

  static func exifUTCDate(from iso8601: String) -> String? {
    guard !iso8601.isEmpty, let date = ISO8601DateFormatter().date(from: iso8601) else { return nil }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
    return formatter.string(from: date)
  }

  static func parseAperture(_ value: String) -> Double? {
    guard let number = Double(value), number > 0 else { return nil }
    return number
  }

  static func parseExposureTime(_ shutter: String) -> Double? {
    let parts = shutter.split(separator: "/").compactMap { Double($0) }
    if parts.count == 2, parts[0] > 0, parts[1] > 0 { return parts[0] / parts[1] }
    if parts.count == 1, parts[0] > 0 { return parts[0] }
    return nil
  }

  static func gpsLatitudeRef(_ latitude: Double) -> String { latitude >= 0 ? "N" : "S" }
  static func gpsLongitudeRef(_ longitude: Double) -> String { longitude >= 0 ? "E" : "W" }
}

enum OAuthTokenClient {
  private static let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))

  static func formEncoded(_ fields: [String: String]) -> Data {
    let encoded = fields.sorted(by: { $0.key < $1.key }).map {
      "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed)!)"
    }.joined(separator: "&")
    return Data(encoded.utf8)
  }

  static func request(
    fields: [String: String],
    session: URLSession = .shared,
    failureMessage: String
  ) async throws -> [String: Any] {
    var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
    request.httpMethod = "POST"
    request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    request.httpBody = formEncoded(fields)
    let (body, response) = try await session.data(for: request)
    guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
      let object = try JSONSerialization.jsonObject(with: body) as? [String: Any]
    else { throw ArchiveError(failureMessage) }
    return object
  }
}
