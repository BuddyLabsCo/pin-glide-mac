import CryptoKit
import Foundation
import os

/// File-based Login Keychain `SecretProtector` wrapping secrets in `PGK1` + AES-256-GCM.
public final class KeychainSecretProtector: SecretProtector, Sendable {
  public static let defaultAccount = "receiver-storage-kek"
  public static let releaseService = "com.buddylabs.pinglide.kek"
  public static let debugService = "com.buddylabs.pinglide.dev.kek"
  public static let header = Data("PGK1".utf8)
  public static let nonceLength = 12
  public static let tagLength = 16

  private static let keyLength = 32

  private struct State {
    var key: [UInt8]?
  }

  private let keychain: any KEKKeychain
  private let service: String
  private let account: String
  private let state = OSAllocatedUnfairLock(initialState: State())

  public init(
    keychain: any KEKKeychain = LoginKeychain(),
    service: String,
    account: String = KeychainSecretProtector.defaultAccount
  ) {
    self.keychain = keychain
    self.service = service
    self.account = account
  }

  public static func defaultService(for variant: BuildVariant = .current) -> String {
    variant == .debug ? debugService : releaseService
  }

  public static func makeDefault(
    keychain: any KEKKeychain = LoginKeychain(),
    variant: BuildVariant = .current
  ) -> KeychainSecretProtector {
    KeychainSecretProtector(keychain: keychain, service: defaultService(for: variant))
  }

  /// Reads an existing KEK into process memory without creating one.
  ///
  /// `errSecItemNotFound` is ignored silently.
  public func prewarm() throws {
    try state.withLock { state in
      guard state.key == nil else { return }
      if let loaded = try loadExistingKey() {
        state.key = loaded
      }
    }
  }

  public func teardown() {
    state.withLock { state in
      Self.zeroize(&state.key)
    }
  }

  deinit {
    state.withLock { state in
      Self.zeroize(&state.key)
    }
  }

  public func protect(plaintext: Data) throws -> Data {
    let key = try obtainKey(createIfMissing: true)
    let nonce = AES.GCM.Nonce()
    let sealed: AES.GCM.SealedBox
    do {
      sealed = try AES.GCM.seal(plaintext, using: key, nonce: nonce, authenticating: Self.header)
    } catch {
      throw CoreError.io(message: "AES-GCM seal failed: \(error)")
    }
    var output = Self.header
    nonce.withUnsafeBytes { output.append(contentsOf: $0) }
    output.append(sealed.ciphertext)
    output.append(sealed.tag)
    return output
  }

  public func unprotect(ciphertext: Data) throws -> Data {
    guard ciphertext.count >= Self.header.count + Self.nonceLength + Self.tagLength else {
      throw CoreError.invalidData(message: "PGK1 payload is truncated")
    }
    let headerEnd = Self.header.count
    guard ciphertext.prefix(headerEnd) == Self.header else {
      throw CoreError.invalidData(message: "PGK1 header is invalid")
    }
    let nonceEnd = headerEnd + Self.nonceLength
    let nonceData = ciphertext.subdata(in: headerEnd..<nonceEnd)
    let tagStart = ciphertext.count - Self.tagLength
    let body = ciphertext.subdata(in: nonceEnd..<tagStart)
    let tag = ciphertext.subdata(in: tagStart..<ciphertext.count)
    let key = try obtainKey(createIfMissing: false)
    let box: AES.GCM.SealedBox
    do {
      let nonce = try AES.GCM.Nonce(data: nonceData)
      box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: body, tag: tag)
    } catch {
      throw CoreError.invalidData(message: "PGK1 payload is malformed")
    }
    do {
      return try AES.GCM.open(box, using: key, authenticating: Self.header)
    } catch {
      throw CoreError.invalidData(message: "PGK1 authentication failed")
    }
  }

  private func obtainKey(createIfMissing: Bool) throws -> SymmetricKey {
    try state.withLock { state in
      if let cached = state.key {
        return cached.withUnsafeBytes { SymmetricKey(data: $0) }
      }
      if let loaded = try loadExistingKey() {
        state.key = loaded
        return loaded.withUnsafeBytes { SymmetricKey(data: $0) }
      }
      guard createIfMissing else {
        throw CoreError.invalidData(message: "PGK1 KEK is missing")
      }
      let created = try createKey()
      state.key = created
      return created.withUnsafeBytes { SymmetricKey(data: $0) }
    }
  }

  private func loadExistingKey() throws -> [UInt8]? {
    switch keychain.read(service: service, account: account) {
    case .found(let data):
      return try Self.validatedKeyBytes(data)
    case .notFound:
      return nil
    case .failure(let status):
      throw CoreError.io(message: "Keychain read failed (\(status))")
    }
  }

  private func createKey() throws -> [UInt8] {
    let generated = SymmetricKey(size: .bits256)
    let keyBytes = generated.withUnsafeBytes { Array($0) }
    var keyData = Data(keyBytes)
    defer {
      keyData.withUnsafeMutableBytes { raw in
        if let base = raw.baseAddress {
          memset_s(base, raw.count, 0, raw.count)
        }
      }
    }
    switch keychain.create(service: service, account: account, value: keyData) {
    case .created:
      return keyBytes
    case .duplicate:
      guard let existing = try loadExistingKey() else {
        throw CoreError.io(message: "Keychain KEK vanished after duplicate error")
      }
      return existing
    case .failure(let status):
      throw CoreError.io(message: "Keychain write failed (\(status))")
    }
  }

  private static func validatedKeyBytes(_ data: Data) throws -> [UInt8] {
    guard data.count == keyLength else {
      throw CoreError.invalidData(message: "Keychain KEK has an invalid length")
    }
    return data.withUnsafeBytes { Array($0) }
  }

  private static func zeroize(_ key: inout [UInt8]?) {
    key?.withUnsafeMutableBytes { raw in
      if let base = raw.baseAddress {
        memset_s(base, raw.count, 0, raw.count)
      }
    }
    key = nil
  }
}
