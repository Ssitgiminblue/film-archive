import Foundation

@MainActor struct RollNamingTests {
  static func run() throws {
    var r = Roll()
    r.film = "Kodak UltraMax"
    r.filmSpeed = "400"
    r.rollNumber = 9
    try SelfTest.check(r.generatedName == "Kodak UltraMax 400 - 9", "35mm omitted")
    r.nameSuffix = "1 stop pushed"
    try SelfTest.check(r.generatedName == "Kodak UltraMax 400 - 9 (1 stop pushed)", "push suffix")
    r.film = "Kodak Aerocolor"
    r.filmSpeed = "100"
    r.filmFormat = "120"
    r.rollNumber = 1
    r.nameSuffix = nil
    try SelfTest.check(r.generatedName == "Kodak Aerocolor 100 (120) - 1", "120 format naming")
    r.film = "Kodak Vision3"
    r.filmSpeed = "250D"
    r.filmFormat = "35mm"
    r.development = "ECN-2"
    try SelfTest.check(
      r.generatedName == "Kodak Vision3 250D (ECN-2) - 1", "cinema speed and development")
    let encoded = try JSONEncoder().encode(r)
    try SelfTest.check(
      try JSONDecoder().decode(Roll.self, from: encoded) == r, "new naming fields round trip")
    var second = r
    second.id = UUID().uuidString
    second.rollNumber = 4
    try SelfTest.check(
      Roll.nextNumber(for: r, among: [r, second]) == 5, "next ordinal excludes current")
    second.development = "C-41"
    try SelfTest.check(
      Roll.nextNumber(for: r, among: [second]) == 5, "development methods share film sequence")
    let legacyData = Data(
      #"{"id":"old-roll","title":"Kodak UltraMax 400 - 10","film":"Kodak UltraMax 400","camera":"F3","storage":"A","notes":"","created":"2026-10-27T00:00:00Z"}"#
        .utf8)
    let legacy = try JSONDecoder().decode(Roll.self, from: legacyData)
    try SelfTest.check(
      !legacy.usesAutomaticName && legacy.title == "Kodak UltraMax 400 - 10",
      "legacy title preserved and auto naming opt-in")
    let edited = legacy.preparedForEditing()
    try SelfTest.check(edited.rollNumber == 10, "legacy own ordinal preserved")
    try SelfTest.check(
      edited.film == "Kodak UltraMax" && edited.filmSpeed == "400", "legacy film-speed split")
    var fresh = Roll()
    fresh.film = "Kodak UltraMax"
    fresh.filmSpeed = "400"
    try SelfTest.check(
      Roll.nextNumber(for: fresh, among: [legacy]) == 11, "legacy ordinal discovery")
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(
      "FilmArchive-naming-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try ArchiveStore(root: root)
    try store.save(legacy)
    try store.save(r)
    let loaded = try store.rolls()
    try SelfTest.check(
      loaded.first(where: { $0.id == legacy.id })?.title == legacy.title, "legacy DB title retained"
    )
    try SelfTest.check(
      loaded.first(where: { $0.id == r.id })?.title == r.generatedName,
      "DB title automatically generated")
    print(
      "Roll naming, film/speed split, format/development/suffix, ordinal grouping and legacy DB compatibility: PASS"
    )
  }
}
