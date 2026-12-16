import AppKit
import CSQLite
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
final class ArchiveStore {
  let root: URL
  var db: OpaquePointer?
  init(root: URL) throws {
    self.root = root
    try FileManager.default.createDirectory(
      at: root.appendingPathComponent("images"), withIntermediateDirectories: true)
    guard sqlite3_open(root.appendingPathComponent("archive.sqlite").path, &db) == SQLITE_OK else {
      throw ArchiveError("DB를 열 수 없습니다.")
    }
    try exec("PRAGMA foreign_keys=ON")
    try exec("CREATE TABLE IF NOT EXISTS rolls (id TEXT PRIMARY KEY, payload BLOB NOT NULL)")
    try exec(
      "CREATE TABLE IF NOT EXISTS frames (id TEXT PRIMARY KEY, roll_id TEXT NOT NULL REFERENCES rolls(id), number INTEGER NOT NULL CHECK(number>0), payload BLOB NOT NULL, UNIQUE(roll_id,number))"
    )
  }
  deinit { sqlite3_close(db) }
  func exec(_ sql: String) throws {
    guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
      throw ArchiveError(String(cString: sqlite3_errmsg(db)))
    }
  }
  func save<T: Encodable>(_ value: T, id: String, rollID: String? = nil, number: Int? = nil) throws
  {
    let data = try JSONEncoder().encode(value)
    let sql =
      rollID == nil
      ? "INSERT INTO rolls(id,payload) VALUES(?,?) ON CONFLICT(id) DO UPDATE SET payload=excluded.payload"
      : "INSERT INTO frames(id,roll_id,number,payload) VALUES(?,?,?,?) ON CONFLICT(id) DO UPDATE SET number=excluded.number,payload=excluded.payload"
    var stmt: OpaquePointer?
    defer { sqlite3_finalize(stmt) }
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
      throw ArchiveError("DB 준비 실패")
    }
    let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    sqlite3_bind_text(stmt, 1, id, -1, transient)
    var index: Int32 = 2
    if let rid = rollID, let n = number {
      sqlite3_bind_text(stmt, 2, rid, -1, transient)
      sqlite3_bind_int(stmt, 3, Int32(n))
      index = 4
    }
    _ = data.withUnsafeBytes {
      sqlite3_bind_blob(stmt, index, $0.baseAddress, Int32(data.count), transient)
    }
    guard sqlite3_step(stmt) == SQLITE_DONE else {
      throw ArchiveError("저장 실패: 같은 롤의 프레임 번호가 중복되었는지 확인하세요.")
    }
  }
  func rolls() throws -> [Roll] {
    try rows("SELECT payload FROM rolls ORDER BY rowid DESC", Roll.self)
  }
  func frames(_ roll: String) throws -> [Frame] {
    try rows("SELECT payload FROM frames WHERE roll_id=? ORDER BY number", Frame.self, parameter: roll)
  }
  func rows<T: Decodable>(_ sql: String, _ type: T.Type, parameter: String? = nil) throws -> [T] {
    var stmt: OpaquePointer?
    defer { sqlite3_finalize(stmt) }
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
      throw ArchiveError("읽기 실패")
    }
    if let parameter {
      let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
      sqlite3_bind_text(stmt, 1, parameter, -1, transient)
    }
    var result: [T] = []
    while sqlite3_step(stmt) == SQLITE_ROW {
      let data = Data(
        bytes: sqlite3_column_blob(stmt, 0), count: Int(sqlite3_column_bytes(stmt, 0)))
      result.append(try JSONDecoder().decode(type, from: data))
    }
    return result
  }
  func save(_ r: Roll) throws {
    var value = r
    guard (1...99999).contains(value.rollNumber ?? 1) else {
      throw ArchiveError("롤 번호는 1~99999로 입력하세요.")
    }
    if value.usesAutomaticName { value.title = value.generatedName }
    try save(value, id: value.id)
  }
  func save(_ f: Frame) throws {
    guard (1...9999).contains(f.number) else { throw ArchiveError("프레임 번호는 1~9999입니다.") }
    try save(f, id: f.id, rollID: f.rollID, number: f.number)
  }
  func imageURL(_ f: Frame) -> URL? {
    guard !f.image.isEmpty else { return nil }
    return root.appendingPathComponent("images").appendingPathComponent(f.image)
  }
  func copyImage(_ source: URL, roll: Roll? = nil) throws -> String {
    guard NSImage(contentsOf: source) != nil else {
      throw ArchiveError("지원하지 않거나 손상된 이미지: \(source.lastPathComponent)")
    }
    let name = try availableImagePath(filename: source.lastPathComponent, roll: roll)
    try FileManager.default.copyItem(
      at: source, to: root.appendingPathComponent("images").appendingPathComponent(name))
    return name
  }
  func importJSON(_ data: Data, roll: Roll) throws -> Int {
    let batch = try JSONDecoder().decode(MobileImport.self, from: data)
    guard batch.schemaVersion == 1, batch.rollID == roll.id else {
      throw ArchiveError("schemaVersion은 1이어야 하며 rollID는 선택한 롤의 ID와 같아야 합니다.")
    }
    guard !batch.frames.isEmpty, batch.frames.count <= 1000,
      Set(batch.frames.map(\.number)).count == batch.frames.count
    else { throw ArchiveError("프레임은 1~1000개이며 번호가 중복되면 안 됩니다.") }
    for f in batch.frames {
      guard (1...9999).contains(f.number) else { throw ArchiveError("유효하지 않은 프레임 번호") }
      guard (f.latitude == nil) == (f.longitude == nil) else {
        throw ArchiveError("위도와 경도는 함께 입력하세요.")
      }
      if let lat = f.latitude, let lon = f.longitude {
        guard lat.isFinite, lon.isFinite, (-90...90).contains(lat), (-180...180).contains(lon)
        else { throw ArchiveError("GPS 범위 오류") }
      }
      if let date = f.capturedAt, !date.isEmpty {
        guard ISO8601DateFormatter().date(from: date) != nil else {
          throw ArchiveError("촬영 시각은 시간대가 포함된 ISO 8601 형식이어야 합니다.")
        }
      }
    }
    let existing = try frames(roll.id)
    try exec("BEGIN IMMEDIATE")
    do {
      for m in batch.frames {
        var f = existing.first { $0.number == m.number } ?? Frame(rollID: roll.id, number: m.number)
        if let x = m.capturedAt { f.capturedAt = x }
        if let x = m.latitude { f.latitude = x }
        if let x = m.longitude { f.longitude = x }
        if let x = m.lens { f.lens = x }
        if let x = m.aperture { f.aperture = x }
        if let x = m.shutter { f.shutter = x }
        if let x = m.notes { f.notes = x }
        try save(f)
      }
      try exec("COMMIT")
    } catch {
      try? exec("ROLLBACK")
      throw error
    }
    return batch.frames.count
  }
  func snapshot(to destination: URL, copyImages: Bool = true) throws {
    try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
    var target: OpaquePointer?
    defer { sqlite3_close(target) }
    guard
      sqlite3_open(destination.appendingPathComponent("archive.sqlite").path, &target) == SQLITE_OK,
      let backup = sqlite3_backup_init(target, "main", db, "main")
    else { throw ArchiveError("DB 백업 실패") }
    let code = sqlite3_backup_step(backup, -1)
    let done = sqlite3_backup_finish(backup)
    guard code == SQLITE_DONE, done == SQLITE_OK else { throw ArchiveError("DB 백업이 완료되지 않았습니다.") }
    if copyImages {
      try FileManager.default.copyItem(
        at: root.appendingPathComponent("images"), to: destination.appendingPathComponent("images"))
    }
    let manifest: [String: Any] = [
      "format": "FilmArchive", "schemaVersion": 1,
      "createdAt": ISO8601DateFormatter().string(from: Date()),
      "includes": "archive.sqlite + images; OAuth tokens excluded",
    ]
    try JSONSerialization.data(withJSONObject: manifest, options: .prettyPrinted).write(
      to: destination.appendingPathComponent("manifest.json"))
  }
}
