import Foundation

@MainActor struct RollDraftTests {
  static func run() throws {
    var old = Roll()
    old.film = "Kodak UltraMax"
    old.filmSpeed = "400"
    old.rollNumber = 7
    old.title = old.generatedName
    var draft = RollDraft(old)
    draft.value.film = "Kodak Vision3"
    draft.value.filmSpeed = "250D"
    draft.value.development = "ECN-2"
    let edited = try draft.resolved(among: [old])
    try SelfTest.check(
      edited.title == "Kodak Vision3 250D (ECN-2) - 7", "editing film does not silently renumber")
    try SelfTest.check(old.title == "Kodak UltraMax 400 - 7", "draft does not mutate saved roll")
    var fresh = RollDraft(Roll())
    fresh.value.film = old.film
    fresh.value.filmSpeed = old.filmSpeed
    let proposed = try fresh.resolved(among: [old])
    try SelfTest.check(
      proposed.rollNumber == 8 && fresh.numberText == "1", "automatic preview is pure")
    draft.numberText = "2.5"
    do {
      _ = try draft.resolved(among: [])
      throw ArchiveError("fractional ordinal accepted")
    } catch let e as ArchiveError {
      try SelfTest.check(e.message != "fractional ordinal accepted", "invalid ordinal rejected")
    }
    fresh.value.filmSpeed = ""
    do {
      _ = try fresh.resolved(among: [])
      throw ArchiveError("missing speed accepted")
    } catch let e as ArchiveError {
      try SelfTest.check(
        e.message != "missing speed accepted", "missing automatic-name fields rejected")
    }
    print("Isolated roll draft, pure preview, stable existing ordinal and input validation: PASS")
  }
}
