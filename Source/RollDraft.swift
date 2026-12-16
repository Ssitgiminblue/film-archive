import Foundation

/// Editing is isolated from the saved roll. Preview calculation has no side effects.
struct RollDraft: Equatable {
  var value: Roll
  var numberText: String
  var automaticNumber: Bool
  init(_ roll: Roll) {
    value = roll.preparedForEditing()
    numberText = String(value.rollNumber ?? 1)
    automaticNumber = roll.film.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }
  func resolved(among rolls: [Roll]) throws -> Roll {
    var result = value
    let number =
      automaticNumber
      ? Roll.nextNumber(for: result, among: rolls)
      : Int(numberText.trimmingCharacters(in: .whitespaces))
    guard let number, (1...99999).contains(number) else {
      throw ArchiveError("롤 번호를 1~99999 사이의 정수로 입력하세요.")
    }
    result.rollNumber = number
    result.film = result.film.trimmingCharacters(in: .whitespacesAndNewlines)
    result.filmSpeed = result.filmSpeed?.trimmingCharacters(in: .whitespacesAndNewlines)
    if result.usesAutomaticName {
      guard !result.film.isEmpty else { throw ArchiveError("필름 이름을 입력하세요.") }
      guard !(result.filmSpeed ?? "").isEmpty else {
        throw ArchiveError("감도를 입력하세요. 예: 400, 250D, 800T")
      }
      result.title = result.generatedName
    } else {
      result.title = result.title.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !result.title.isEmpty else { throw ArchiveError("롤 이름을 입력하세요.") }
    }
    if result.storage == PickupReminder.storage {
      if result.labStoredAt == nil { result.labStoredAt = ISO8601DateFormatter().string(from: Date()) }
    } else { result.labStoredAt = nil }
    return result
  }
}
