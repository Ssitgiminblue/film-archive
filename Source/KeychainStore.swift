import Foundation
import Security

/// Thin wrapper around macOS Keychain generic-password items scoped to a service and account.
struct KeychainStore: Sendable {
  let service: String
  let account: String

  private var baseQuery: [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
  }

  func loadData() -> Data? {
    var query = baseQuery
    query[kSecReturnData as String] = true
    var item: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
    return item as? Data
  }

  func saveData(_ data: Data, saveError: String, updateError: String) throws {
    let query = baseQuery
    let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
    if status == errSecItemNotFound {
      var attributes = query
      attributes[kSecValueData as String] = data
      attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
      guard SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess else {
        throw ArchiveError(saveError)
      }
    } else if status != errSecSuccess {
      throw ArchiveError(updateError)
    }
  }

  func delete(errorMessage: String? = nil) throws {
    let status = SecItemDelete(baseQuery as CFDictionary)
    if let errorMessage {
      guard status == errSecSuccess || status == errSecItemNotFound else {
        throw ArchiveError(errorMessage)
      }
    }
  }

  func deleteIgnoringError() {
    _ = SecItemDelete(baseQuery as CFDictionary)
  }
}
