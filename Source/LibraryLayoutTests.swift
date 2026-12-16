import Foundation

@MainActor enum LibraryLayoutTests {
  static func run() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try ArchiveStore(root: root)
    var a = Roll(); a.title = "Kodak 200 - 1"; a.automaticName = false
    var b = Roll(); b.title = "Kodak 200 - 2"; b.automaticName = false
    try store.save(a); try store.save(b)
    let data = Data("unchanged-image-bytes".utf8)
    for (index, roll) in [a, a, b].enumerated() {
      let name = "uuid-\(index).jpg"
      try data.write(to: root.appendingPathComponent("images/" + name))
      let f = Frame(rollID: roll.id, number: index + 1, image: name, originalPath: "/original/scan.JPG")
      try store.save(f)
    }
    try store.organizeImages()
    let frames = try store.rows("SELECT payload FROM frames", Frame.self)
    try SelfTest.check(Set(frames.map(\.image)).count == 3, "collisions preserved")
    try SelfTest.check(frames.contains { $0.image == "Kodak 200 - 1/scan.JPG" }, "original filename retained")
    try SelfTest.check(frames.contains { $0.image == "Kodak 200 - 2/scan.JPG" }, "same name different roll")
    for f in frames {
      try SelfTest.check(try Data(contentsOf: store.imageURL(f)!) == data, "image bytes preserved")
    }
    try store.organizeImages()
    try SelfTest.check(try store.rows("SELECT payload FROM frames", Frame.self).map(\.image) == frames.map(\.image), "idempotent")
    a.title = "Renamed"; try store.save(a); try store.organizeImages()
    try SelfTest.check(try store.frames(a.id).allSatisfy { $0.image.hasPrefix("Renamed/") }, "roll rename follows folder")
    let orphan = "interrupted.jpg"
    try data.write(to: root.appendingPathComponent("images/" + orphan))
    try JSONEncoder().encode([orphan, try store.frames(a.id)[0].image]).write(to: root.appendingPathComponent(".image-layout-journal.json"))
    try store.organizeImages()
    try SelfTest.check(!FileManager.default.fileExists(atPath: root.appendingPathComponent("images/" + orphan).path), "interrupted copy cleaned")
    for f in try store.frames(a.id) { try SelfTest.check(try Data(contentsOf: store.imageURL(f)!) == data, "journal keeps referenced images") }
  }
}
