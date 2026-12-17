import Foundation

struct LibraryBackupState: Codable, Equatable {
  var lastBackup: String = "아직 없음"
  var revision: Double = 0
  var backedRevision: Double = 0
  var driveBackupFolder: String = ""

  static func load(root: URL, migrateDefaults: Bool = true) -> LibraryBackupState {
    let url = stateURL(root: root)
    if let data = try? Data(contentsOf: url),
      let decoded = try? JSONDecoder().decode(LibraryBackupState.self, from: data)
    {
      return decoded
    }
    guard migrateDefaults else { return LibraryBackupState() }
    var state = LibraryBackupState()
    let defaults = UserDefaults.standard
    if let last = defaults.string(forKey: "lastBackup"), !last.isEmpty {
      state.lastBackup = last
    }
    state.revision = defaults.double(forKey: "revision")
    state.backedRevision = defaults.double(forKey: "backedRevision")
    state.driveBackupFolder = defaults.string(forKey: "driveBackupFolder") ?? ""
    if state != LibraryBackupState() {
      try? state.save(root: root)
    }
    return state
  }

  func save(root: URL) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try encoder.encode(self)
    try data.write(to: Self.stateURL(root: root), options: .atomic)
  }

  private static func stateURL(root: URL) -> URL {
    root.appendingPathComponent(".backup-state.json")
  }
}
