import Foundation

protocol BackupRestoreRemote: Sendable {
  func downloadFile(fileID: String, to destination: URL, expected: BackupDigest) async throws
}

extension DriveFileService: BackupRestoreRemote {}

struct DriveRemoteSnapshot: Identifiable, Sendable {
  let id: String
  let libraryFolderName: String
  let manifest: DriveManifest

  var displayDate: String {
    if let date = ISO8601DateFormatter().date(from: manifest.createdAt) {
      return date.formatted(date: .abbreviated, time: .shortened)
    }
    return manifest.createdAt
  }
}

enum DriveRestorePlan {
  static func stageRestore(
    manifest: DriveManifest,
    remote: BackupRestoreRemote,
    stagingRoot: URL,
    progress: @escaping (String) -> Void
  ) async throws {
    let dbDest = stagingRoot.appendingPathComponent("archive.sqlite")
    progress("데이터베이스를 내려받는 중…")
    try await remote.downloadFile(
      fileID: manifest.database.fileID, to: dbDest, expected: manifest.database.digest)

    let imagesRoot = stagingRoot.appendingPathComponent("images")
    try FileManager.default.createDirectory(at: imagesRoot, withIntermediateDirectories: true)

    let total = manifest.files.count
    for (index, entry) in manifest.files.enumerated() {
      try Task.checkCancellation()
      guard entry.path.hasPrefix("images/"), !entry.path.contains("..") else {
        throw ArchiveError("잘못된 백업 파일 경로입니다: \(entry.path)")
      }
      let relPath = String(entry.path.dropFirst("images/".count))
      let destination = imagesRoot.appendingPathComponent(relPath)
      progress("사진을 복원하는 중… (\(index + 1)/\(total))")
      try await remote.downloadFile(fileID: entry.fileID, to: destination, expected: entry.digest)
    }
  }

  @discardableResult
  static func applyStagedLibrary(stagingRoot: URL, to libraryRoot: URL) throws -> URL? {
    let fm = FileManager.default
    var backupURL: URL?
    if fm.fileExists(atPath: libraryRoot.appendingPathComponent("archive.sqlite").path) {
      let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
      let safetyCopy = libraryRoot.deletingLastPathComponent().appendingPathComponent(
        "\(libraryRoot.lastPathComponent).before-restore-\(stamp)")
      try fm.moveItem(at: libraryRoot, to: safetyCopy)
      backupURL = safetyCopy
    } else if fm.fileExists(atPath: libraryRoot.path) {
      try fm.removeItem(at: libraryRoot)
    }
    try fm.createDirectory(
      at: libraryRoot.deletingLastPathComponent(), withIntermediateDirectories: true)
    try fm.moveItem(at: stagingRoot, to: libraryRoot)
    return backupURL
  }
}

@MainActor extension Drive {
  func listRemoteSnapshots() async throws -> [DriveRemoteSnapshot] {
    guard let credentials = Keychain.load(), !credentials.refreshToken.isEmpty else {
      throw ArchiveError("Google Drive를 먼저 연결하세요.")
    }
    let service = DriveFileService(credentials: credentials)
    let roots = try await service.list(
      "mimeType = 'application/vnd.google-apps.folder' and appProperties has { key='faRole' and value='root-v2' }"
    )
    guard let root = roots.sorted(by: { $0.id < $1.id }).first else { return [] }

    let libraries = try await service.list(
      "'\(root.id)' in parents and mimeType = 'application/vnd.google-apps.folder'")
    var snapshots: [DriveRemoteSnapshot] = []
    for lib in libraries {
      let backupsFolders = try await service.list(
        "'\(lib.id)' in parents and mimeType = 'application/vnd.google-apps.folder' and appProperties has { key='faRole' and value='backups-v2' }"
      )
      for backupsFolder in backupsFolders {
        let snapshotFolders = try await service.list(
          "'\(backupsFolder.id)' in parents and mimeType = 'application/vnd.google-apps.folder'")
        for folder in snapshotFolders {
          let manifests = try await service.list(
            "'\(folder.id)' in parents and name = 'manifest.json'")
          guard let manifestObj = manifests.first else { continue }
          let data = try await service.download(fileID: manifestObj.id)
          if let manifest = try? JSONDecoder().decode(DriveManifest.self, from: data) {
            snapshots.append(
              DriveRemoteSnapshot(
                id: folder.id,
                libraryFolderName: lib.name ?? "보관함",
                manifest: manifest
              )
            )
          }
        }
      }
    }
    return snapshots.sorted { $0.manifest.createdAt > $1.manifest.createdAt }
  }

  func restoreSnapshot(
    _ snapshot: DriveRemoteSnapshot,
    stagingRoot: URL,
    progress: @escaping (String) -> Void
  ) async throws {
    guard let credentials = Keychain.load(), !credentials.refreshToken.isEmpty else {
      throw ArchiveError("Google Drive를 먼저 연결하세요.")
    }
    let service = DriveFileService(credentials: credentials)
    try await DriveRestorePlan.stageRestore(
      manifest: snapshot.manifest, remote: service, stagingRoot: stagingRoot, progress: progress)
  }
}
