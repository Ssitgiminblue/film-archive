import AppKit
import SwiftUI

@MainActor final class AppModel: ObservableObject {
  var store: ArchiveStore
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
  @Published var backupState: LibraryBackupState
  var lastBackup: String { backupState.lastBackup }
  var revision: Double { backupState.revision }
  var driveBackupFolder: String { backupState.driveBackupFolder }
  var lastAttempt = Date.distantPast

  init(root: URL) throws {
    store = try ArchiveStore(root: root)
    backupState = LibraryBackupState.load(root: root)
    let importedEquipment = try store.importPendingEquipment()
    let organized = try store.organizeImages()
    if organized > 0 || importedEquipment > 0 {
      backupState.revision = Date().timeIntervalSince1970
      try? backupState.save(root: root)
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
    backupState.revision = Date().timeIntervalSince1970
    try? backupState.save(root: store.root)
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
    try FrameValidation.validate(
      capturedAt: f.capturedAt, latitude: f.latitude, longitude: f.longitude)
  }

  func addFrame(_ r: Roll) {
    perform {
      let number = (frames(in: r.id).map(\.number).max() ?? 0) + 1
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

  func map(_ urls: [URL], numbers: [Int], roll: Roll, recordOriginalPaths: Bool = true) throws {
    guard urls.count == numbers.count, Set(numbers).count == numbers.count,
      numbers.allSatisfy({ (1...9999).contains($0) })
    else { throw ArchiveError("프레임 번호는 중복 없이 1~9999로 지정하세요.") }
    let existing = try store.frames(roll.id)
    var copies: [String] = []
    do {
      try store.inTransaction {
        for (url, n) in zip(urls, numbers) {
          let name = try store.copyImage(url, roll: roll)
          copies.append(name)
          var f = existing.first { $0.number == n } ?? Frame(rollID: roll.id, number: n)
          f.image = name
          f.originalPath = recordOriginalPaths ? url.path : nil
          try store.save(f)
        }
      }
    } catch {
      removeStagedImages(copies)
      throw error
    }
    try changed("스캔 \(urls.count)개를 프레임에 연결했습니다. 기존 메타데이터는 유지됩니다.")
  }

  func importCrops(_ image: CGImage, boxes: [CGRect], start: Int, roll: Roll) throws {
    let numbers = boxes.indices.map { start + $0 }
    guard !boxes.isEmpty, numbers.allSatisfy({ (1...9999).contains($0) }),
      !frames(in: roll.id).contains(where: { numbers.contains($0.number) })
    else { throw ArchiveError("빈 프레임 번호 구간을 선택하세요. 기존 프레임은 덮어쓰지 않습니다.") }
    var names: [String] = []
    do {
      try store.inTransaction {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        for (i, b) in boxes.enumerated() {
          guard b.width >= 8, b.height >= 8, bounds.contains(b), let crop = image.cropping(to: b)
          else { throw ArchiveError("잘라낼 영역이 이미지 범위를 벗어났습니다.") }
          let name = try store.availableImagePath(
            filename: String(format: "frame-%02d.png", start + i), roll: roll)
          names.append(name)
          try Imaging.png(
            crop, to: store.root.appendingPathComponent("images").appendingPathComponent(name))
          var f = Frame(rollID: roll.id, number: start + i)
          f.image = name
          f.notes = "스트립 검출/분할로 생성"
          try store.save(f)
        }
      }
    } catch {
      removeStagedImages(names)
      throw error
    }
    try changed("스트립에서 \(boxes.count)개 프레임을 저장했습니다.")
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

  private func removeStagedImages(_ paths: [String]) {
    let imagesDir = store.root.appendingPathComponent("images")
    for name in paths {
      try? FileManager.default.removeItem(at: imagesDir.appendingPathComponent(name))
    }
  }
}
