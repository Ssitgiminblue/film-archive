import Foundation

@MainActor enum EquipmentImportTests {
  static func run() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try ArchiveStore(root: root)
    var roll = Roll(); roll.title = "Original title"; roll.camera = "User camera"
    try store.save(roll, id: roll.id)
    let f = Frame(rollID: roll.id, number: 1, image: "unchanged.jpg")
    try store.save(f)
    let entries: [[String: Any]] = [
      ["table": "rolls", "id": roll.id, "after": ["camera": "Imported camera", "lenses": "Lens A\nLens B"]],
      ["table": "frames", "id": f.id, "after": ["lens": "Single lens"]]
    ]
    let pending = root.appendingPathComponent(".pending-equipment-import.json")
    try JSONSerialization.data(withJSONObject: ["details": entries]).write(to: pending)
    try SelfTest.check(try store.importPendingEquipment() == 2, "equipment imported")
    let saved = try store.rolls()[0]
    try SelfTest.check(saved.camera == "User camera" && saved.title == "Original title", "existing camera and title preserved")
    try SelfTest.check(saved.lenses == "Lens A\nLens B", "roll lens list preserved")
    let frame = try store.frames(roll.id)[0]
    try SelfTest.check(frame.image == f.image && frame.lens == "Single lens", "frame lens without changing file reference")
    try SelfTest.check(try store.importPendingEquipment() == 0, "one-time import")
    try SelfTest.check(!FileManager.default.fileExists(atPath: pending.path), "pending import consumed")
    print("EQUIPMENT IMPORT PASS")
  }
}
