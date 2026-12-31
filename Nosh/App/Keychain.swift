import Foundation
import Security

/// One secret string per account, readable only on this device.
enum Keychain {
  static func read(_ account: String) -> String {
    var query = item(account)
    query[kSecReturnData] = true
    var result: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return "" }
    return String(decoding: data, as: UTF8.self)
  }

  /// An empty value deletes.
  static func write(_ value: String, for account: String) {
    SecItemDelete(item(account) as CFDictionary)
    guard !value.isEmpty else { return }
    var query = item(account)
    query[kSecValueData] = Data(value.utf8)
    query[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    SecItemAdd(query as CFDictionary, nil)
  }

  private static func item(_ account: String) -> [CFString: Any] {
    [kSecClass: kSecClassGenericPassword, kSecAttrService: "app.nosh.ios", kSecAttrAccount: account]
  }
}
