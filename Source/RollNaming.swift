import Foundation

extension Roll {
  var company: String {
    let name = film.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty else { return "회사 미입력" }
    for brand in ["HANDS ON FILM", "Film Never Die"] {
      if name.lowercased().hasPrefix(brand.lowercased()) { return brand }
    }
    let first = name.split(separator: " ").first.map(String.init) ?? name
    let brands = ["kodak": "Kodak", "fujifilm": "FUJIFILM", "harman": "HARMAN", "cinestill": "CineStill", "lomochrome": "Lomography", "lomography": "Lomography", "lucky": "Lucky", "reto": "RETO"]
    return brands[first.lowercased()] ?? first
  }

  var usesAutomaticName: Bool { automaticName == true }
  var namingFields: [String] {
    [
      film, filmSpeed ?? "", filmFormat ?? "35mm", development ?? "", String(rollNumber ?? 1),
      nameSuffix ?? "",
    ]
  }
  var namingFamily: [String] {
    [
      film.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
      (filmSpeed ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
      normalizedFormat.lowercased(),
    ]
  }
  var normalizedFormat: String {
    let value = (filmFormat ?? "35mm").trimmingCharacters(in: .whitespacesAndNewlines)
    return ["35mm", "35 mm", "135", "35"].contains(value.lowercased()) || value.isEmpty
      ? "35mm" : value
  }
  var generatedName: String {
    let name = film.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty else { return "새 롤" }
    let speed = (filmSpeed ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    var result = [name, speed].filter { !$0.isEmpty }.joined(separator: " ")
    if normalizedFormat != "35mm" { result += " (\(normalizedFormat))" }
    let process = (development ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    if !process.isEmpty { result += " (\(process))" }
    result += " - \(max(1, rollNumber ?? 1))"
    let suffix = (nameSuffix ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    if !suffix.isEmpty { result += " (\(suffix))" }
    return result
  }
  var filmDescription: String {
    [film, filmSpeed ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
  }
  func preparedForEditing() -> Roll {
    var result = self
    // Old libraries combined film and speed. Split only a clear trailing speed token.
    if filmSpeed == nil,
      let range = film.range(
        of: #"\s+[0-9]+[DT]?$"#, options: [.regularExpression, .caseInsensitive])
    {
      result.filmSpeed = String(film[range]).trimmingCharacters(in: .whitespacesAndNewlines)
      result.film = String(film[..<range.lowerBound])
    }
    if result.rollNumber == nil { result.rollNumber = ordinalInTitle ?? 1 }
    return result
  }
  private var ordinalInTitle: Int? {
    guard
      let range = title.range(of: #" - ([0-9]+)(?:\s*\([^)]*\))?$"#, options: .regularExpression)
    else { return nil }
    return Int(title[range].dropFirst(3).prefix(while: { $0.isNumber }))
  }
  static func nextNumber(for candidate: Roll, among rolls: [Roll]) -> Int {
    let numbers = rolls.filter { $0.id != candidate.id }.map { $0.preparedForEditing() }.filter {
      $0.namingFamily == candidate.namingFamily
    }.compactMap { roll -> Int? in
      if let n = roll.rollNumber { return n }
      guard
        let range = roll.title.range(
          of: #" - ([0-9]+)(?:\s*\([^)]*\))?$"#, options: .regularExpression)
      else { return 1 }
      return Int(roll.title[range].dropFirst(3).prefix(while: { $0.isNumber }))
    }
    return (numbers.max() ?? 0) + 1
  }
}
