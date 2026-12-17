import CryptoKit
import Darwin
import Foundation

struct BackupDigest: Codable, Equatable, Sendable {
  var bytes: Int64
  var sha256: String
  var md5: String

  static func read(_ url: URL) throws -> BackupDigest {
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    var sha = SHA256(), md5 = Insecure.MD5(), size: Int64 = 0
    while let chunk = try file.read(upToCount: 1024 * 1024), !chunk.isEmpty {
      try Task.checkCancellation()
      sha.update(data: chunk)
      md5.update(data: chunk)
      size += Int64(chunk.count)
    }
    return BackupDigest(bytes: size, sha256: hex(sha.finalize()), md5: hex(md5.finalize()))
  }

  static func hex<T: Sequence>(_ bytes: T) -> String where T.Element == UInt8 {
    bytes.map { String(format: "%02x", $0) }.joined()
  }

  static func pathKey(_ path: String) -> String { hex(SHA256.hash(data: Data(path.utf8))) }
}

struct DriveObject: Decodable, Sendable {
  var id: String
  var name: String?
  var size: String?
  var md5Checksum: String?
  var appProperties: [String: String]?
  var parents: [String]? = nil
  var mimeType: String? = nil

  func matches(_ digest: BackupDigest) -> Bool {
    size == String(digest.bytes) && md5Checksum == digest.md5
      && appProperties?["faSHA256"] == digest.sha256
  }
}

struct DriveManifestEntry: Codable, Sendable {
  var path: String
  var fileID: String
  var digest: BackupDigest
}

struct DriveManifest: Codable, Sendable {
  var format = "FilmArchiveFiles"
  var schemaVersion = 1
  var libraryID: String
  var createdAt: String
  var database: DriveManifestEntry
  var files: [DriveManifestEntry]
}

struct DriveBackupResult: Sendable {
  var folderID: String
  var uploaded: Int
  var reused: Int
}

// A backup is published only by uploading manifest.json after all referenced files verify.
// Image objects are immutable: a changed image creates a new object, preserving old snapshots.
protocol BackupFileRemote: Sendable {
  func upload(_ file: URL, name: String, parent: String, digest: BackupDigest, path: String) async throws -> DriveObject
  func place(_ object: DriveObject, name: String, parent: String, mimeType: String?) async throws -> DriveObject
}

struct PreparedBackupFile: Sendable {
  var path: String
  var url: URL
  var digest: BackupDigest
  var remoteName: String? = nil
  var parentID: String? = nil
  var sourceStamp: BackupFileStamp? = nil
  var stagingDirectory: URL? = nil
}

// Multiple app windows/processes must not publish competing backups of one library.
final class FileBackupLock {
  private let descriptor: Int32
  init(root: URL) throws {
    descriptor = Darwin.open(
      root.appendingPathComponent(".drive-backup.lock").path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
    guard descriptor >= 0 else { throw ArchiveError("백업 잠금 파일을 만들지 못했습니다.") }
    guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
      Darwin.close(descriptor)
      throw ArchiveError("다른 필름 아카이브 창에서 이미 백업 중입니다.")
    }
  }
  deinit {
    flock(descriptor, LOCK_UN)
    Darwin.close(descriptor)
  }
}

struct BackupRollLayout {
  struct Label {
    var rollID: String
    var name: String
  }

  static func safeName(_ input: String) -> String {
    let value = input.components(
      separatedBy: CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/:"))
    ).joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines)
    return value.isEmpty || value == "." || value == ".." ? "이름 없음" : value
  }

  static func folderName(_ roll: Roll, among rolls: [Roll]) -> String {
    let raw = safeName(roll.title)
    let name =
      ["images", "backups", "_이전 버전", "_보조 파일"].contains(raw.lowercased())
      ? raw + " (필름)" : raw
    if rolls.filter({ safeName($0.title).localizedCaseInsensitiveCompare(name) == .orderedSame })
      .count > 1
    {
      return name + " (" + roll.id.prefix(8) + ")"
    }
    return name
  }

  static func labels(rolls: [Roll], frames: [Frame]) -> [String: Label] {
    let mapped = frames.filter { !$0.image.isEmpty }.sorted { $0.number < $1.number }
    var result: [String: Label] = [:], used: [String: Set<String>] = [:]
    for frame in mapped {
      let original =
        frame.originalPath.map { URL(fileURLWithPath: $0).lastPathComponent }
        ?? URL(fileURLWithPath: frame.image).lastPathComponent
      var name = safeName(original)
      if used[frame.rollID, default: []].contains(name.lowercased()) {
        let file = URL(fileURLWithPath: name)
        let ext = file.pathExtension.isEmpty ? "" : "." + file.pathExtension
        name =
          file.deletingPathExtension().lastPathComponent
          + " (프레임 \(frame.number)-\(frame.id.prefix(8)))" + ext
      }
      used[frame.rollID, default: []].insert(name.lowercased())
      result["images/" + frame.image] = Label(rollID: frame.rollID, name: name)
    }
    return result
  }
}
