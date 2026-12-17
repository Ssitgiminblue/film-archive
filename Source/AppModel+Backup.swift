import Foundation

@MainActor extension AppModel {
  func zipSnapshot() async throws -> URL {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent(
      "FilmArchive-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    do {
      let folder = temp.appendingPathComponent("FilmArchiveBackup")
      // DB snapshot stays on its owning thread; immutable image copies and compression run off the UI thread.
      try store.snapshot(to: folder, copyImages: false)
      let imageFiles = try FileManager.default.contentsOfDirectory(
        at: store.root.appendingPathComponent("images"), includingPropertiesForKeys: nil)
      let date = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(
        of: ":", with: "-")
      let out = temp.appendingPathComponent(
        "FilmArchive-\(date)-\(UUID().uuidString.prefix(8)).zip")
      try await Task.detached {
        let imageFolder = folder.appendingPathComponent("images")
        try FileManager.default.createDirectory(at: imageFolder, withIntermediateDirectories: true)
        for file in imageFiles {
          try FileManager.default.copyItem(
            at: file, to: imageFolder.appendingPathComponent(file.lastPathComponent))
        }
        let result = try Subprocess.run(
          executable: "/usr/bin/ditto",
          arguments: ["-c", "-k", "--keepParent", folder.path, out.path],
          combineOutput: false)
        guard result.status == 0 else {
          throw ArchiveError("ZIP 생성 실패: \(result.text)")
        }
      }.value
      try FileManager.default.removeItem(at: folder)
      return out
    } catch {
      try? FileManager.default.removeItem(at: temp)
      throw error
    }
  }

  func startBackup(local: Bool) {
    guard backupTask == nil, !working, !drive.busy else { return }
    backupTask = Task {
      await backup(local: local)
      backupTask = nil
    }
  }

  func cancelBackup() { backupTask?.cancel() }

  private func driveLibraryID() throws -> String {
    let file = store.root.appendingPathComponent(".drive-library-id")
    if FileManager.default.fileExists(atPath: file.path) {
      let value = try String(contentsOf: file, encoding: .utf8).trimmingCharacters(
        in: .whitespacesAndNewlines)
      guard UUID(uuidString: value) != nil else {
        throw ArchiveError("Drive 보관함 식별자를 읽지 못했습니다.")
      }
      return value
    }
    let value = UUID().uuidString
    try value.write(to: file, atomically: true, encoding: .utf8)
    return value
  }

  func backup(local: Bool) async {
    guard !working, !drive.busy else { return }
    var destination: URL?
    if local {
      destination = saveFile(name: "FilmArchive-backup.zip", type: "zip")
      guard destination != nil else { return }
    }
    working = true
    backingUpToDrive = !local
    if !local { drive.busy = true }
    lastAttempt = Date()
    defer {
      working = false
      backingUpToDrive = false
      if !local { drive.busy = false }
    }
    let capturedRevision = revision
    do {
      if let destination {
        status = "전체 스캔과 DB를 ZIP으로 백업하는 중…"
        let zip = try await zipSnapshot()
        defer { try? FileManager.default.removeItem(at: zip.deletingLastPathComponent()) }
        guard !FileManager.default.fileExists(atPath: destination.path) else {
          throw ArchiveError("기존 ZIP은 덮어쓰지 않습니다. 다른 파일명을 선택하세요.")
        }
        try FileManager.default.copyItem(at: zip, to: destination)
        status = "로컬 ZIP 백업 완료"
      } else {
        let lock = try FileBackupLock(root: store.root)
        defer { withExtendedLifetime(lock) {} }
        status = "Drive 파일별 백업을 준비하는 중…"
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(
          "FilmArchive-files-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        try store.snapshot(to: temp, copyImages: false)
        let snapshotFrames = try store.rows("SELECT payload FROM frames", Frame.self)
        let snapshotRolls = try store.rolls()
        let expected = snapshotFrames.filter { !$0.image.isEmpty }.map { "images/" + $0.image }
        let result = try await drive.backupFiles(
          snapshot: temp, images: store.root.appendingPathComponent("images"),
          libraryID: driveLibraryID(), expectedPaths: expected, rolls: snapshotRolls,
          frames: snapshotFrames
        ) { self.status = $0 }
        backupState.lastBackup = Date().formatted(date: .abbreviated, time: .shortened)
        backupState.backedRevision = capturedRevision
        backupState.driveBackupFolder = result.folderID
        try? backupState.save(root: store.root)
        drive.message =
          "백업 완료 · 사진 파일 \(result.uploaded)개 업로드 · \(result.reused)개 재사용 · 촬영 기록 저장됨"
        status = "Google Drive 파일별 백업 완료 (크기·체크섬 검증)"
      }
    } catch {
      if Task.isCancelled || error is CancellationError {
        status = "백업을 중지했습니다. 완료된 사진은 다음 백업에서 재사용합니다."
      } else {
        status = "백업 실패: \(error.localizedDescription)"
      }
      if local { self.error = error.localizedDescription } else { drive.message = status }
    }
  }

  func autoBackup() {
    guard UserDefaults.standard.bool(forKey: "autoBackup"), drive.connected, !working, !drive.busy,
      backupState.revision > backupState.backedRevision,
      Date().timeIntervalSince(lastAttempt) >= 900
    else { return }
    startBackup(local: false)
  }

  func restoreFromDrive(_ snapshot: DriveRemoteSnapshot) async {
    guard !working, !drive.busy else { return }
    working = true
    drive.busy = true
    defer {
      working = false
      drive.busy = false
    }
    let root = store.root
    let stagingRoot = FileManager.default.temporaryDirectory.appendingPathComponent(
      "FilmArchive-restore-\(UUID().uuidString)")
    do {
      try FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
      status = "Drive에서 백업을 내려받는 중…"
      try await drive.restoreSnapshot(snapshot, stagingRoot: stagingRoot) { self.status = $0 }
      try snapshot.manifest.libraryID.write(
        to: stagingRoot.appendingPathComponent(".drive-library-id"),
        atomically: true,
        encoding: .utf8)
      store.close()
      let safetyCopy = try DriveRestorePlan.applyStagedLibrary(stagingRoot: stagingRoot, to: root)
      store = try ArchiveStore(root: root)
      var restoredState = LibraryBackupState()
      restoredState.lastBackup = snapshot.displayDate
      restoredState.revision = Date().timeIntervalSince1970
      restoredState.backedRevision = restoredState.revision
      try? restoredState.save(root: root)
      backupState = restoredState
      try reload()
      selectedRollID = rolls.first?.id
      if let safetyCopy {
        drive.message = "복원 완료 · 이전 보관함은 \(safetyCopy.lastPathComponent)에 보존했습니다."
      } else {
        drive.message = "복원 완료 · \(rolls.count)롤 · \(frames.count)프레임"
      }
      status = "Google Drive 백업 복원 완료"
    } catch {
      try? FileManager.default.removeItem(at: stagingRoot)
      if store.db == nil {
        if let reopened = try? ArchiveStore(root: root) {
          store = reopened
        }
      }
      status = "복원 실패: \(error.localizedDescription)"
      self.error = error.localizedDescription
    }
  }
}
