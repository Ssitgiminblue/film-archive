import Foundation

struct RollListQuery {
  struct CompanyGroup: Identifiable {
    let company: String
    let rolls: [Roll]
    var id: String { company }
  }

  static func filterAndSort(
    _ rolls: [Roll],
    search: String,
    sortBy: String,
    descending: Bool
  ) -> [Roll] {
    let dates: [String: Date]
    if sortBy == "added" {
      let formatter = ISO8601DateFormatter()
      dates = Dictionary(
        uniqueKeysWithValues: rolls.map { ($0.id, formatter.date(from: $0.created) ?? .distantPast) }
      )
    } else {
      dates = [:]
    }
    return rolls.filter {
      search.isEmpty
        || "\($0.title) \($0.filmDescription) \($0.camera) \($0.storage)"
          .localizedCaseInsensitiveContains(search)
    }.sorted {
      let order: ComparisonResult
      if sortBy == "added" {
        let a = dates[$0.id] ?? .distantPast
        let b = dates[$1.id] ?? .distantPast
        order =
          a == b
          ? $0.title.localizedStandardCompare($1.title)
          : (a < b ? .orderedAscending : .orderedDescending)
      } else {
        order = $0.title.localizedStandardCompare($1.title)
      }
      if order == .orderedSame { return $0.id < $1.id }
      return descending ? order == .orderedDescending : order == .orderedAscending
    }
  }

  static func groupedByCompany(_ rolls: [Roll]) -> [CompanyGroup] {
    let buckets = Dictionary(grouping: rolls, by: \.company)
    return buckets.keys
      .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
      .map { CompanyGroup(company: $0, rolls: buckets[$0] ?? []) }
  }
}
