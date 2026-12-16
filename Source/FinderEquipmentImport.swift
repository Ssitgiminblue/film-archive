import Foundation

extension ArchiveStore {
  /// A reviewed local import is staged while the app may be editing; apply at next launch.
  func importPendingEquipment() throws -> Int {
    let pending = root.appendingPathComponent(".pending-equipment-import.json")
    guard FileManager.default.fileExists(atPath: pending.path) else { return 0 }
    guard let report = try JSONSerialization.jsonObject(with: Data(contentsOf: pending)) as? [String: Any],
      let entries = report["details"] as? [[String: Any]] else { throw ArchiveError("장비 정보 가져오기 형식 오류") }
    let allRolls = try rolls()
    let allFrames = try rows("SELECT payload FROM frames", Frame.self)
    var updatedRolls: [Roll] = [], updatedFrames: [Frame] = []
    for entry in entries {
      guard let id = entry["id"] as? String, let after = entry["after"] as? [String: Any] else { continue }
      if entry["table"] as? String == "rolls", var current = allRolls.first(where: { $0.id == id }) {
        let old = current
        if current.camera.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          let value = after["camera"] as? String { current.camera = value }
        if (current.lenses ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          let value = after["lenses"] as? String { current.lenses = value }
        if let created = after["created"] as? String, ISO8601DateFormatter().date(from: created) != nil {
          current.created = created
        }
        if old != current { updatedRolls.append(current) }
      } else if entry["table"] as? String == "frames", var current = allFrames.first(where: { $0.id == id }),
        current.lens.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        let value = after["lens"] as? String, !value.isEmpty {
        current.lens = value; updatedFrames.append(current)
      }
    }
    let count = updatedRolls.count + updatedFrames.count
    if count > 0 {
      let backup = root.appendingPathComponent("backups/before-equipment-" + UUID().uuidString)
      try snapshot(to: backup, copyImages: false)
      try exec("BEGIN IMMEDIATE")
      do {
        // Preserve titles verbatim: this import changes equipment fields only.
        for roll in updatedRolls { try save(roll, id: roll.id) }
        for frame in updatedFrames { try save(frame) }
        try exec("COMMIT")
      } catch { try? exec("ROLLBACK"); throw error }
    }
    try FileManager.default.removeItem(at: pending)
    return count
  }
}
