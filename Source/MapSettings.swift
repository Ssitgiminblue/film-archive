import Combine
import Foundation
import Security

@MainActor final class MapSettings: ObservableObject {
  static let shared = MapSettings()
  @Published private(set) var key = ""
  private let query: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "local.filmarchive.maps",
    kSecAttrAccount as String: "javascript-key",
  ]
  private init() {
    var result: CFTypeRef?
    var q = query
    q[kSecReturnData as String] = true
    if SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data
    {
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
      let code = SecItemDelete(query as CFDictionary)
      guard code == errSecSuccess || code == errSecItemNotFound else {
        throw ArchiveError("지도 키를 삭제하지 못했습니다.")
      }
    } else {
      let data = Data(value.utf8)
      let code = SecItemUpdate(
        query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
      if code == errSecItemNotFound {
        var q = query
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else {
          throw ArchiveError("지도 키를 키체인에 저장하지 못했습니다.")
        }
      } else if code != errSecSuccess {
        throw ArchiveError("지도 키를 갱신하지 못했습니다.")
      }
    }
    key = value
  }
}
