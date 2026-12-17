import Foundation
import UniformTypeIdentifiers

@MainActor extension Drive {
  func backupFiles(
    snapshot: URL,
    images: URL,
    libraryID: String,
    expectedPaths: [String],
    rolls: [Roll],
    frames: [Frame],
    progress: @escaping (String) -> Void
  ) async throws -> DriveBackupResult {
    guard let credentials = Keychain.load(), !credentials.refreshToken.isEmpty else {
      throw ArchiveError("Google Drive를 먼저 연결하세요.")
    }
    let service = DriveFileService(credentials: credentials)
    // This first request detects a disabled API before hashing/copying any large files.
    let root = try await service.folder("Film Archive", parent: nil, role: "root-v2")
    let library = try await service.folder(
      "보관함-\(libraryID.prefix(8))", parent: root, role: "library-v2", libraryID: libraryID)
    let legacyFolders = try await service.list(
      "'\(library)' in parents and mimeType = 'application/vnd.google-apps.folder' and appProperties has { key='faRole' and value='images-v2' }"
    )
    let backups = try await service.folder("backups", parent: library, role: "backups-v2")
    let versions = try await service.folder("_이전 버전", parent: library, role: "versions-v3")
    let support = try await service.folder("_보조 파일", parent: library, role: "support-v3")
    progress("롤별 Drive 폴더를 확인하는 중…")
    var remote: [DriveObject] = []
    let children = try await service.list(
      "'\(library)' in parents and mimeType = 'application/vnd.google-apps.folder'")
    let labels = BackupRollLayout.labels(rolls: rolls, frames: frames)
    var folders: [String: String] = [:]
    for roll in rolls.sorted(by: {
      $0.title.localizedStandardCompare($1.title) == .orderedAscending
    }) {
      let name = BackupRollLayout.folderName(roll, among: rolls)
      let role = "roll-v3-" + roll.id
      let existing = children.filter { $0.appProperties?["faRole"] == role }.sorted {
        $0.id < $1.id
      }.first
      let folder: String
      if let existing, existing.name == name {
        folder = existing.id
      } else {
        folder = try await service.folder(name, parent: library, role: role)
      }
      folders[roll.id] = folder
    }
    let parents = Array(
      Set(Array(folders.values) + legacyFolders.map(\.id) + [versions, support])
    ).sorted()
    for offset in stride(from: 0, to: parents.count, by: 20) {
      try Task.checkCancellation()
      let query = parents[offset..<min(offset + 20, parents.count)].map { "'\($0)' in parents" }
        .joined(separator: " or ")
      remote += try await service.list("(" + query + ")")
    }
    progress("사진 변경 사항을 확인하는 중…")
    var entries = try await FileBackupPlan.prepare(
      images: images, staging: snapshot.appendingPathComponent("files"),
      cacheURL: images.deletingLastPathComponent().appendingPathComponent(".backup-digests.json"))
    let missing = Set(expectedPaths).subtracting(Set(entries.map(\.path)))
    guard missing.isEmpty else {
      throw ArchiveError("보관함 사진 \(missing.count)개가 없어 백업을 완료할 수 없습니다.")
    }
    for index in entries.indices {
      if let label = labels[entries[index].path], let parent = folders[label.rollID] {
        entries[index].remoteName = label.name
        entries[index].parentID = parent
      } else {
        entries[index].parentID = support
      }
    }
    let result = try await FileBackupPlan.send(
      entries, remote: remote, service: service, parent: support, progress: progress)
    let currentIDs = Set(result.entries.map(\.fileID))
    for old in FileBackupPlan.superseded(remote: remote, files: entries, currentIDs: currentIDs) {
      _ = try await service.place(old, name: old.name ?? old.id, parent: versions, mimeType: nil)
    }
    for folder in legacyFolders { try await service.trashEmptyFolder(folder.id) }
    let date = ISO8601DateFormatter().string(from: Date())
    let backup = try await service.folder(
      date.replacingOccurrences(of: ":", with: "-") + "-" + UUID().uuidString.prefix(8),
      parent: backups, role: UUID().uuidString)
    let databaseURL = snapshot.appendingPathComponent("archive.sqlite")
    let databaseDigest = try await Task.detached { try BackupDigest.read(databaseURL) }.value
    let database = try await service.upload(
      databaseURL, name: "archive.sqlite", parent: backup, digest: databaseDigest,
      path: "archive.sqlite")
    let manifest = DriveManifest(
      libraryID: libraryID, createdAt: date,
      database: DriveManifestEntry(
        path: "archive.sqlite", fileID: database.id, digest: databaseDigest),
      files: result.entries)
    let manifestURL = snapshot.appendingPathComponent("manifest.json")
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(manifest).write(to: manifestURL, options: .atomic)
    let manifestDigest = try BackupDigest.read(manifestURL)
    _ = try await service.upload(
      manifestURL, name: "manifest.json", parent: backup, digest: manifestDigest,
      path: "manifest.json")
    return DriveBackupResult(folderID: library, uploaded: result.uploaded, reused: result.reused)
  }
}

struct FileBackupPlan {
  static func prepare(images: URL, staging: URL, cacheURL: URL? = nil) async throws
    -> [PreparedBackupFile]
  {
    let task = Task.detached(priority: .utility) {
      try prepareSync(images: images, staging: staging, cacheURL: cacheURL)
    }
    return try await withTaskCancellationHandler(
      operation: { try await task.value }, onCancel: { task.cancel() })
  }

  private static func prepareSync(images: URL, staging: URL, cacheURL: URL?) throws
    -> [PreparedBackupFile]
  {
    let cached =
      cacheURL.flatMap { try? JSONDecoder().decode(BackupDigestCache.self, from: Data(contentsOf: $0)) }
      ?? BackupDigestCache()
    var updated = BackupDigestCache()
    try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
    let base = images.standardizedFileURL.resolvingSymlinksInPath()
    var enumerationError: Error?
    guard
      let enumerator = FileManager.default.enumerator(
        at: base, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
        options: [.skipsHiddenFiles],
        errorHandler: { _, error in
          enumerationError = error
          return false
        })
    else { throw ArchiveError("백업할 이미지 목록을 읽지 못했습니다.") }
    var files: [PreparedBackupFile] = []
    for case let file as URL in enumerator {
      try Task.checkCancellation()
      let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
      if values.isSymbolicLink == true {
        throw ArchiveError("심볼릭 링크는 백업할 수 없습니다: \(file.lastPathComponent)")
      }
      guard values.isRegularFile == true else { continue }
      let relative = file.standardizedFileURL.pathComponents.dropFirst(base.pathComponents.count)
        .joined(separator: "/")
      guard !relative.isEmpty, !relative.split(separator: "/").contains("..") else {
        throw ArchiveError("이미지 경로 오류")
      }
      if cacheURL != nil {
        let stamp = try BackupFileStamp.read(file)
        let digest = try cached.digest(for: stamp) ?? BackupDigest.read(file)
        guard try BackupFileStamp.read(file) == stamp else {
          throw ArchiveError("검사 중 사진이 변경됐습니다. 다시 백업해 주세요.")
        }
        updated.entries[stamp.identity] = BackupDigestCache.Entry(stamp: stamp, digest: digest)
        files.append(
          PreparedBackupFile(
            path: "images/" + relative, url: file, digest: digest, sourceStamp: stamp,
            stagingDirectory: staging))
      } else {
        let copy = staging.appendingPathComponent(relative)
        try FileManager.default.createDirectory(
          at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: file, to: copy)
        files.append(
          PreparedBackupFile(
            path: "images/" + relative, url: copy, digest: try BackupDigest.read(copy)))
      }
    }
    if let enumerationError { throw enumerationError }
    if let cacheURL { try JSONEncoder().encode(updated).write(to: cacheURL, options: .atomic) }
    return files.sorted { $0.path < $1.path }
  }

  static func reuse(_ file: PreparedBackupFile, remote: [DriveObject]) -> DriveObject? {
    remote.first {
      $0.appProperties?["faPath"] == BackupDigest.pathKey(file.path) && $0.matches(file.digest)
    }
      ?? remote.first {
        file.parentID != nil && $0.parents?.contains(file.parentID!) == true
          && $0.name == file.remoteName && $0.matches(file.digest)
      }
  }

  static func superseded(
    remote: [DriveObject], files: [PreparedBackupFile], currentIDs: Set<String>
  ) -> [DriveObject] {
    let paths = Set(files.map { BackupDigest.pathKey($0.path) })
    let locations = Set(
      files.compactMap { file -> String? in
        guard let parent = file.parentID else { return nil }
        return parent + "\n" + (file.remoteName ?? file.url.lastPathComponent)
      })
    return remote.filter { object in
      guard !currentIDs.contains(object.id) else { return false }
      if paths.contains(object.appProperties?["faPath"] ?? "") { return true }
      return (object.parents ?? []).contains {
        locations.contains($0 + "\n" + (object.name ?? ""))
      }
    }
  }

  struct Result {
    var entries: [DriveManifestEntry]
    var uploaded: Int
    var reused: Int
  }

  @MainActor static func send(
    _ files: [PreparedBackupFile],
    remote: [DriveObject],
    service: any BackupFileRemote,
    parent: String,
    progress: @escaping (String) -> Void
  ) async throws -> Result {
    var entries: [DriveManifestEntry] = [], pending: [PreparedBackupFile] = [], reused = 0,
      uploaded = 0
    let index = Dictionary(grouping: remote, by: { $0.appProperties?["faPath"] ?? "" })
    let contentIndex = Dictionary(grouping: remote, by: { $0.appProperties?["faSHA256"] ?? "" })
    for file in files {
      try Task.checkCancellation()
      if let stamp = file.sourceStamp, try BackupFileStamp.read(file.url) != stamp {
        throw ArchiveError("백업 준비 후 사진이 변경됐습니다. 다시 백업해 주세요.")
      }
      let candidates =
        (index[BackupDigest.pathKey(file.path)] ?? []) + (contentIndex[file.digest.sha256] ?? [])
      if let object = reuse(file, remote: candidates) {
        let name = file.remoteName ?? file.url.lastPathComponent
        let target = file.parentID ?? parent
        let mime = UTType(filenameExtension: URL(fileURLWithPath: name).pathExtension)?
          .preferredMIMEType
        if object.name != name || object.parents != [target]
          || (mime != nil && object.mimeType != mime)
        {
          _ = try await service.place(object, name: name, parent: target, mimeType: mime)
        }
        entries.append(
          DriveManifestEntry(path: file.path, fileID: object.id, digest: file.digest))
        reused += 1
        progress("기존 파일을 롤별로 정리하는 중 · \(reused)개 확인")
      } else {
        pending.append(file)
      }
    }
    progress("사진 확인 완료 · \(reused)개 재사용 · \(pending.count)개 업로드 예정")
    try await withThrowingTaskGroup(of: DriveManifestEntry.self) { group in
      var iterator = pending.makeIterator()
      func enqueue(_ file: PreparedBackupFile) {
        group.addTask {
          let object = try await file.withUploadCopy { copy in
            try await service.upload(
              copy, name: file.remoteName ?? file.url.lastPathComponent,
              parent: file.parentID ?? parent, digest: file.digest, path: file.path)
          }
          return DriveManifestEntry(path: file.path, fileID: object.id, digest: file.digest)
        }
      }
      for _ in 0..<3 { if let file = iterator.next() { enqueue(file) } }
      for try await entry in group {
        entries.append(entry)
        uploaded += 1
        progress("Drive 사진 업로드 \(uploaded)/\(pending.count) · 기존 \(reused)개 재사용")
        if let file = iterator.next() { enqueue(file) }
      }
    }
    return Result(entries: entries.sorted { $0.path < $1.path }, uploaded: uploaded, reused: reused)
  }
}
