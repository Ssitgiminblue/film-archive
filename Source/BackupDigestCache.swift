import Darwin
import Foundation

struct BackupFileStamp: Codable, Equatable, Sendable {
  let device: Int32
  let inode: UInt64
  let bytes: Int64
  let modifiedSeconds: Int64
  let modifiedNanos: Int64
  let changedSeconds: Int64
  let changedNanos: Int64
  var identity: String { "\(device):\(inode)" }
  static func read(_ url: URL) throws -> Self {
    var value = stat()
    guard lstat(url.path, &value) == 0, (value.st_mode & S_IFMT) == S_IFREG else {
      throw ArchiveError("일반 사진 파일을 읽을 수 없습니다: \(url.lastPathComponent)")
    }
    return Self(device: value.st_dev, inode: value.st_ino, bytes: value.st_size,
      modifiedSeconds: Int64(value.st_mtimespec.tv_sec), modifiedNanos: Int64(value.st_mtimespec.tv_nsec),
      changedSeconds: Int64(value.st_ctimespec.tv_sec), changedNanos: Int64(value.st_ctimespec.tv_nsec))
  }
}
struct BackupDigestCache: Codable {
  struct Entry: Codable { let stamp: BackupFileStamp; let digest: BackupDigest }
  var entries: [String: Entry] = [:]
  func digest(for stamp: BackupFileStamp) -> BackupDigest? {
    guard let entry = entries[stamp.identity], entry.stamp == stamp else { return nil }
    return entry.digest
  }
}

extension PreparedBackupFile {
  /// Only pending uploads need an immutable copy. Keep at most three such copies on disk.
  func withUploadCopy<T: Sendable>(_ body: @Sendable (URL) async throws -> T) async throws -> T {
    guard let sourceStamp, let stagingDirectory else { return try await body(url) }
    try Task.checkCancellation()
    let folder = stagingDirectory.appendingPathComponent(UUID().uuidString)
    let copy = folder.appendingPathComponent(url.lastPathComponent)
    defer { try? FileManager.default.removeItem(at: folder) }
    let task = Task.detached(priority: .utility) {
      guard try BackupFileStamp.read(url) == sourceStamp else { throw ArchiveError("백업 준비 중 사진이 변경됐습니다. 다시 백업해 주세요.") }
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      try FileManager.default.copyItem(at: url, to: copy)
      guard try BackupFileStamp.read(url) == sourceStamp, try BackupDigest.read(copy) == digest else {
        throw ArchiveError("사진 복사 중 내용이 변경됐습니다. 다시 백업해 주세요.")
      }
    }
    try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
    try Task.checkCancellation()
    return try await body(copy)
  }
}
