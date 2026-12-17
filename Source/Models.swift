import Foundation

struct ArchiveError: LocalizedError {
  let message: String
  var errorDescription: String? { message }
  init(_ s: String) { message = s }
}

struct Roll: Identifiable, Codable, Hashable {
  var id = UUID().uuidString
  var title = "새 롤"
  var film = ""
  var filmSpeed: String? = nil
  var filmFormat: String? = "35mm"
  var development: String? = nil
  var rollNumber: Int? = 1
  var automaticName: Bool? = true
  var nameSuffix: String? = nil
  var camera = ""
  var lenses: String? = nil
  var storage = ""
  var labStoredAt: String? = nil
  var notes = ""
  var created = ISO8601DateFormatter().string(from: Date())
}

struct Frame: Identifiable, Codable, Hashable {
  var id = UUID().uuidString
  var rollID: String
  var number: Int
  var image: String = ""
  var originalPath: String? = nil
  var capturedAt: String = ""
  var latitude: Double? = nil
  var longitude: Double? = nil
  var lens = ""
  var aperture = ""
  var shutter = ""
  var notes = ""
}

struct MobileImport: Codable {
  var schemaVersion: Int
  var rollID: String
  var frames: [MobileFrame]
}

struct MobileFrame: Codable {
  var number: Int
  var capturedAt: String?
  var latitude: Double?
  var longitude: Double?
  var lens: String?
  var aperture: String?
  var shutter: String?
  var notes: String?
}
