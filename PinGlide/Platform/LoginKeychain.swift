import Foundation
import Security

public enum KeychainReadResult: Equatable, Sendable {
  case found(Data)
  case notFound
  case failure(OSStatus)
}

public enum KeychainWriteResult: Equatable, Sendable {
  case created
  case duplicate
  case failure(OSStatus)
}

public protocol KEKKeychain: Sendable {
  func read(service: String, account: String) -> KeychainReadResult
  func create(service: String, account: String, value: Data) -> KeychainWriteResult
}

/// File-based Login Keychain (`login.keychain-db`) access for the single KEK item.
///
/// Queries intentionally omit `kSecUseDataProtectionKeychain` so no provisioning profile or
/// keychain-access-group entitlement is needed, and pin `kSecAttrSynchronizable` to false.
public struct LoginKeychain: KEKKeychain {
  public init() {}

  public func read(service: String, account: String) -> KeychainReadResult {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecAttrSynchronizable as String: kCFBooleanFalse as Any,
      kSecMatchLimit as String: kSecMatchLimitOne,
      kSecReturnData as String: true,
    ]
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    if status == errSecItemNotFound {
      return .notFound
    }
    guard status == errSecSuccess else {
      return .failure(status)
    }
    guard let data = result as? Data else {
      return .failure(errSecDecode)
    }
    return .found(data)
  }

  public func create(service: String, account: String, value: Data) -> KeychainWriteResult {
    let attributes: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecAttrSynchronizable as String: kCFBooleanFalse as Any,
      kSecValueData as String: value,
    ]
    let status = SecItemAdd(attributes as CFDictionary, nil)
    if status == errSecSuccess {
      return .created
    }
    if status == errSecDuplicateItem {
      return .duplicate
    }
    return .failure(status)
  }
}
