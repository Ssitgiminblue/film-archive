import Combine
import Foundation

enum MapProvider: String, CaseIterable, Identifiable {
  case apple
  case google
  var id: String { rawValue }
  var label: String {
    switch self {
    case .apple: return "Apple 지도 (기본 · 키 불필요)"
    case .google: return "Google 지도 (API 키 필요)"
    }
  }
}

@MainActor final class MapSettings: ObservableObject {
  static let shared = MapSettings()
  @Published private(set) var key = ""
  @Published var provider: MapProvider {
    didSet { UserDefaults.standard.set(provider.rawValue, forKey: "mapProvider") }
  }
  private let store = KeychainStore(service: "local.filmarchive.maps", account: "javascript-key")

  var usesGoogleMaps: Bool { provider == .google && !key.isEmpty }

  private init() {
    let savedProvider = UserDefaults.standard.string(forKey: "mapProvider") ?? ""
    if let parsed = MapProvider(rawValue: savedProvider) {
      provider = parsed
    } else {
      provider = .apple
    }
    if let data = store.loadData() {
      key = String(data: data, encoding: .utf8) ?? ""
    }
  }

  func save(_ draft: String) throws {
    let value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard
      value.isEmpty
        || (value.count >= 20 && value.count <= 200
          && value.allSatisfy({
            $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-")
          }))
    else { throw ArchiveError("Google Maps API 키 형식을 확인하세요.") }
    if value.isEmpty {
      try store.delete(errorMessage: "지도 키를 삭제하지 못했습니다.")
    } else {
      try store.saveData(
        Data(value.utf8),
        saveError: "지도 키를 키체인에 저장하지 못했습니다.",
        updateError: "지도 키를 갱신하지 못했습니다.")
    }
    key = value
  }
}
