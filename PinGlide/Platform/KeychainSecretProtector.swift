import CryptoKit
import Foundation
import os

/// File-based Login Keychain `SecretProtector` wrapping secrets in `PGK1` + AES-256-GCM.
public final class KeychainSecretProtector: SecretProtector, @unchecked Sendable {
  public static let defaultAccount = "receiver-storage-kek"
  public static let releaseService = "com.buddylabs.pinglide.kek"
  public static let debugService = "com.buddylabs.pinglide.dev.kek"
  public static let header = Data("PGK1".utf8)
  public static let nonceLength = 12
  public static let tagLength = 16

  private static let keyLength = 32

  private struct State {
    var key: ZeroizableKey?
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
    switch keychain.read(service: service, account: account) {
    case .found(let data):
      try cacheKey(data)
    case .notFound:
      return
    case .failure(let status):
      throw CoreError.io(message: "Keychain read failed (\(status))")
    }
  }

  public func teardown() {
    state.withLock { state in
      state.key?.zeroize()
      state.key = nil
    }
  }

  deinit {
    teardown()
  }

  public func protect(plaintext: Data) throws -> Data {
    let key = try keyForProtect()
    var nonceBytes = [UInt8](repeating: 0, count: Self.nonceLength)
    for index in nonceBytes.indices {
      nonceBytes[index] = UInt8.random(in: UInt8.min...UInt8.max)
    }
    let nonce = try AES.GCM.Nonce(data: Data(nonceBytes))
    let sealed: AES.GCM.SealedBox
    do {
      sealed = try AES.GCM.seal(plaintext, using: key, nonce: nonce, authenticating: Self.header)
    } catch {
      throw CoreError.io(message: "AES-GCM seal failed: \(error)")
    }
    var output = Self.header
    output.append(contentsOf: nonceBytes)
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
    let key = try keyForUnprotect()
    let nonce: AES.GCM.Nonce
    do {
      nonce = try AES.GCM.Nonce(data: nonceData)
    } catch {
      throw CoreError.invalidData(message: "PGK1 nonce is invalid")
    }
    let box: AES.GCM.SealedBox
    do {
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

  private func keyForUnprotect() throws -> SymmetricKey {
    if let cached = state.withLock({ $0.key }) {
      return cached.symmetricKey
    }
    switch keychain.read(service: service, account: account) {
    case .found(let data):
      let key = try cachedKey(from: data)
      return key.symmetricKey
    case .notFound:
      throw CoreError.invalidData(message: "PGK1 KEK is missing")
    case .failure(let status):
      throw CoreError.io(message: "Keychain read failed (\(status))")
    }
  }

  private func keyForProtect() throws -> SymmetricKey {
    if let cached = state.withLock({ $0.key }) {
      return cached.symmetricKey
    }
    switch keychain.read(service: service, account: account) {
    case .found(let data):
      return try cachedKey(from: data).symmetricKey
    case .notFound:
      return try createKey().symmetricKey
    case .failure(let status):
      throw CoreError.io(message: "Keychain read failed (\(status))")
    }
  }

  private func createKey() throws -> ZeroizableKey {
    let generated = SymmetricKey(size: .bits256)
    let data = generated.withUnsafeBytes { Data($0) }
    switch keychain.create(service: service, account: account, value: data) {
    case .created:
      return try cachedKey(from: data)
    case .duplicate:
      switch keychain.read(service: service, account: account) {
      case .found(let existing):
        return try cachedKey(from: existing)
      case .notFound:
        throw CoreError.io(message: "Keychain KEK vanished after duplicate error")
      case .failure(let status):
        throw CoreError.io(message: "Keychain read failed (\(status))")
      }
    case .failure(let status):
      throw CoreError.io(message: "Keychain write failed (\(status))")
    }
  }

  private func cacheKey(_ data: Data) throws {
    let key = ZeroizableKey(bytes: Array(data))
    guard key.count == Self.keyLength else {
      key.zeroize()
      throw CoreError.invalidData(message: "Keychain KEK has an invalid length")
    }
    state.withLock { state in
      state.key?.zeroize()
      state.key = key
    }
  }

  private func cachedKey(from data: Data) throws -> ZeroizableKey {
    try cacheKey(data)
    guard let key = state.withLock({ $0.key }) else {
      throw CoreError.io(message: "Keychain KEK cache is unavailable")
    }
    return key
  }
}

private final class ZeroizableKey: @unchecked Sendable {
  private var pointer: UnsafeMutablePointer<UInt8>?
  let count: Int

  init(bytes: [UInt8]) {
    count = bytes.count
    let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bytes.count)
    buffer.initialize(from: bytes, count: bytes.count)
    pointer = buffer
  }

  var symmetricKey: SymmetricKey {
    guard let pointer else {
      return SymmetricKey(data: Data())
    }
    return SymmetricKey(data: Data(bytes: pointer, count: count))
  }

  func zeroize() {
    guard let pointer else { return }
    memset_s(pointer, count, 0, count)
    pointer.deallocate()
    self.pointer = nil
  }

  deinit {
    zeroize()
  }
}
