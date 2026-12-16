import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class AppModel: ObservableObject {
  let store: ArchiveStore
  @Published var rolls: [Roll] = []
  @Published var frames: [Frame] = []
  @Published private(set) var frameCounts: [String: Int] = [:]
  private var framesByRoll: [String: [Frame]] = [:]
  func frames(in rollID: String) -> [Frame] { framesByRoll[rollID] ?? [] }
  @Published var editingRoll: Roll?
  @Published var settingsPage: SettingsPage?
  @Published var selectedRollID: String?
  @Published var error: String?
  @Published var status = "로컬 아카이브 준비 완료"
  @Published var working = false
  @Published var backupTask: Task<Void, Never>?
  @Published var backingUpToDrive = false
  let drive = Drive()
  @Published var lastBackup = UserDefaults.standard.string(forKey: "lastBackup") ?? "아직 없음"
  @Published var revision = UserDefaults.standard.double(forKey: "revision")
  var lastAttempt = Date.distantPast
  init(root: URL) throws {
    store = try ArchiveStore(root: root)
    let importedEquipment = try store.importPendingEquipment()
    let organized = try store.organizeImages()
    if organized > 0 || importedEquipment > 0 {
      revision = Date().timeIntervalSince1970
      UserDefaults.standard.set(revision, forKey: "revision")
    }
    try reload()
    let savedRolls = rolls
    Task {
      try? await PickupReminder.sync(savedRolls, requestPermission: false)
    }
  }
  func reload() throws {
    let loadedRolls = try store.rolls().sorted {
      let order = $0.title.localizedStandardCompare($1.title)
      return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
    }
    let loadedFrames = try store.rows("SELECT payload FROM frames ORDER BY number", Frame.self)
    framesByRoll = Dictionary(grouping: loadedFrames, by: \.rollID)
    frameCounts = framesByRoll.mapValues(\.count)
    rolls = loadedRolls
    frames = loadedFrames
  }
  func perform(_ action: () throws -> Void) {
    do { try action() } catch { self.error = error.localizedDescription }
  }
  func changed(_ s: String) throws {
    try reload()
    revision = Date().timeIntervalSince1970
    UserDefaults.standard.set(revision, forKey: "revision")
    status = s
  }
  func addRoll() {
    editingRoll = Roll()
  }
  func save(_ r: Roll) {
    perform {
      try store.save(r)
      try store.organizeImages()
      try changed("롤 정보를 저장했습니다.")
    }
  }
  func save(_ f: Frame) throws {
    try validate(f)
    try store.save(f)
    try changed("프레임 정보를 저장했습니다.")
  }
  func validate(_ f: Frame) throws {
    if !f.capturedAt.isEmpty, ISO8601DateFormatter().date(from: f.capturedAt) == nil {
      throw ArchiveError("촬영 시각 예: 2026-10-27T14:30:00+09:00")
    }
    guard (f.latitude == nil) == (f.longitude == nil) else {
      throw ArchiveError("위도와 경도는 함께 입력하세요.")
    }
    if let a = f.latitude, let b = f.longitude {
      guard a.isFinite, b.isFinite, (-90...90).contains(a), (-180...180).contains(b) else {
        throw ArchiveError("GPS 범위 오류")
      }
    }
  }
  func addFrame(_ r: Roll) {
    perform {
      let number = (frames.filter { $0.rollID == r.id }.map(\.number).max() ?? 0) + 1
      try save(Frame(rollID: r.id, number: number))
    }
  }
  func importMobile(_ r: Roll) {
    guard let url = chooseFile(types: ["json"])?.first else { return }
    perform {
      let count = try store.importJSON(Data(contentsOf: url), roll: r)
      try changed("모바일 메타데이터 \(count)개를 가져왔습니다.")
    }
  }
  func map(_ urls: [URL], numbers: [Int], roll: Roll) throws {
    guard urls.count == numbers.count, Set(numbers).count == numbers.count,
      numbers.allSatisfy({ (1...9999).contains($0) })
    else { throw ArchiveError("프레임 번호는 중복 없이 1~9999로 지정하세요.") }
    let existing = try store.frames(roll.id)
    var copies: [String] = []
    try store.exec("BEGIN IMMEDIATE")
    do {
      for (url, n) in zip(urls, numbers) {
        let name = try store.copyImage(url, roll: roll)
        copies.append(name)
        var f = existing.first { $0.number == n } ?? Frame(rollID: roll.id, number: n)
        f.image = name
        f.originalPath = url.path
        try store.save(f)
      }
      try store.exec("COMMIT")
    } catch {
      try? store.exec("ROLLBACK")
      for name in copies {
        try? FileManager.default.removeItem(
          at: store.root.appendingPathComponent("images").appendingPathComponent(name))
      }
      throw error
    }
    try changed("스캔 \(urls.count)개를 프레임에 연결했습니다. 기존 메타데이터는 유지됩니다.")
  }
  func importCrops(_ image: CGImage, boxes: [CGRect], start: Int, roll: Roll) throws {
    let numbers = boxes.indices.map { start + $0 }
    guard !boxes.isEmpty, numbers.allSatisfy({ (1...9999).contains($0) }),
      !frames.contains(where: { $0.rollID == roll.id && numbers.contains($0.number) })
    else { throw ArchiveError("빈 프레임 번호 구간을 선택하세요. 기존 프레임은 덮어쓰지 않습니다.") }
    var names: [String] = []
    try store.exec("BEGIN IMMEDIATE")
    do {
      for (i, b) in boxes.enumerated() {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard b.width >= 8, b.height >= 8, bounds.contains(b), let crop = image.cropping(to: b)
        else { throw ArchiveError("잘라낼 영역이 이미지 범위를 벗어났습니다.") }
        let name = try store.availableImagePath(filename: String(format: "frame-%02d.png", start + i), roll: roll)
        names.append(name)
        try Imaging.png(
          crop, to: store.root.appendingPathComponent("images").appendingPathComponent(name))
        var f = Frame(rollID: roll.id, number: start + i)
        f.image = name
        f.notes = "스트립 검출/분할로 생성"
        try store.save(f)
      }
      try store.exec("COMMIT")
    } catch {
      try? store.exec("ROLLBACK")
      for n in names {
        try? FileManager.default.removeItem(
          at: store.root.appendingPathComponent("images").appendingPathComponent(n))
      }
      throw error
    }
    try changed("스트립에서 \(boxes.count)개 프레임을 저장했습니다.")
  }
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
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-c", "-k", "--keepParent", folder.path, out.path]
        let pipe = Pipe()
        p.standardError = pipe
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
          throw ArchiveError("ZIP 생성 실패: \(String(data:data,encoding:.utf8) ?? "")")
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
      let value = try String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
      guard UUID(uuidString: value) != nil else { throw ArchiveError("Drive 보관함 식별자를 읽지 못했습니다.") }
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
    defer { working = false; backingUpToDrive = false; if !local { drive.busy = false } }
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
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("FilmArchive-files-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        try store.snapshot(to: temp, copyImages: false)
        let snapshotFrames = try store.rows("SELECT payload FROM frames", Frame.self)
        let snapshotRolls = try store.rolls()
        let expected = snapshotFrames.filter { !$0.image.isEmpty }.map { "images/" + $0.image }
        let result = try await drive.backupFiles(snapshot: temp, images: store.root.appendingPathComponent("images"), libraryID: driveLibraryID(), expectedPaths: expected, rolls: snapshotRolls, frames: snapshotFrames) { self.status = $0 }
        lastBackup = Date().formatted(date: .abbreviated, time: .shortened)
        UserDefaults.standard.set(lastBackup, forKey: "lastBackup")
        UserDefaults.standard.set(capturedRevision, forKey: "backedRevision")
        UserDefaults.standard.set(result.folderID, forKey: "driveBackupFolder")
        drive.message = "백업 완료 · 사진 파일 \(result.uploaded)개 업로드 · \(result.reused)개 재사용 · 촬영 기록 저장됨"
        status = "Google Drive 파일별 백업 완료 (크기·체크섬 검증)"
      }
    } catch {
      if Task.isCancelled || error is CancellationError {
        status = "백업을 중지했습니다. 완료된 사진은 다음 백업에서 재사용합니다."
      } else { status = "백업 실패: \(error.localizedDescription)" }
      if local { self.error = error.localizedDescription } else { drive.message = status }
    }
  }

  func writeOriginal(_ submitted: Frame, roll: Roll) async {
    guard !working else { return }
    working = true
    defer { working = false }
    do {
      try save(submitted)
      status = "원본을 백업하고 메타데이터를 기록하는 중…"
      let backup = try await Task.detached(priority: .userInitiated) {
        try OriginalWriter.write(submitted, roll: roll)
      }.value
      var updated = submitted
      if let path = submitted.originalPath {
        updated.image = try store.copyImage(URL(fileURLWithPath: path), roll: roll)
      }
      try save(updated)
      status = "원본 기록 완료 · 백업: \(backup.lastPathComponent)"
    } catch {
      self.error = error.localizedDescription
      status = "원본 기록을 완료하지 못했습니다."
    }
  }
  func autoBackup() {
    guard UserDefaults.standard.bool(forKey: "autoBackup"), drive.connected, !working, !drive.busy,
      revision > UserDefaults.standard.double(forKey: "backedRevision"),
      Date().timeIntervalSince(lastAttempt) >= 900
    else { return }
    startBackup(local: false)
  }
}
@MainActor func chooseFile(types: [String], multiple: Bool = false) -> [URL]? {
  let p = NSOpenPanel()
  p.canChooseDirectories = false
  p.allowsMultipleSelection = multiple
  p.allowedContentTypes = types.compactMap { UTType(filenameExtension: $0) }
  return p.runModal() == .OK ? p.urls : nil
}
@MainActor func saveFile(name: String, type: String) -> URL? {
  let p = NSSavePanel()
  p.nameFieldStringValue = name
  p.allowedContentTypes = [UTType(filenameExtension: type) ?? .data]
  return p.runModal() == .OK ? p.url : nil
}
