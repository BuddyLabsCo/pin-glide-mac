import Foundation
import Testing

@testable import PinGlide

@Suite("KeychainSecretProtector PGK1")
struct KeychainSecretProtectorTests {
  private static let service = "com.buddylabs.pinglide.kek"
  private static let account = "receiver-storage-kek"

  private func makeProtector(
    keychain: FakeKEKKeychain, service: String = KeychainSecretProtectorTests.service
  ) -> KeychainSecretProtector {
    KeychainSecretProtector(keychain: keychain, service: service, account: Self.account)
  }

  @discardableResult
  private func seededKeychainKey(_ keychain: FakeKEKKeychain) -> Data {
    if let existing = keychain.storedValue(service: Self.service, account: Self.account) {
      return existing
    }
    let key = Data((0..<32).map { UInt8($0 + 1) })
    keychain.seed(service: Self.service, account: Self.account, value: key)
    return key
  }

  @Test("protect wraps plaintext in PGK1 + nonce + ciphertext + tag and round-trips")
  func protectRoundTrip() throws {
    let keychain = FakeKEKKeychain()
    let protector = makeProtector(keychain: keychain)
    let plaintext = Data("sk-fixture-🔐-secret".utf8)

    let sealed = try protector.protect(plaintext: plaintext)
    #expect(sealed.prefix(4) == Data("PGK1".utf8))
    #expect(sealed.count == 4 + 12 + plaintext.count + 16)
    #expect(sealed != plaintext)
    #expect(sealed.range(of: Data("sk-fixture".utf8)) == nil)
    #expect(try protector.unprotect(ciphertext: sealed) == plaintext)

    #expect(keychain.writeCount == 1)
    #expect(keychain.createdValues.count == 1)
    #expect(keychain.createdValues[0].count == 32)
    #expect(
      keychain.storedValue(service: Self.service, account: Self.account)
        == keychain.createdValues[0])

    let sealedAgain = try protector.protect(plaintext: plaintext)
    #expect(sealedAgain != sealed)
    #expect(Array(sealedAgain[4..<16]) != Array(sealed[4..<16]))
    #expect(try protector.unprotect(ciphertext: sealedAgain) == plaintext)
  }

  @Test("empty plaintext round-trips and a second protector reuses the stored KEK")
  func emptyPlaintextAndSharedKey() throws {
    let keychain = FakeKEKKeychain()
    let first = makeProtector(keychain: keychain)
    let sealed = try first.protect(plaintext: Data())
    #expect(sealed.count == 4 + 12 + 16)
    #expect(try first.unprotect(ciphertext: sealed) == Data())

    let second = makeProtector(keychain: keychain)
    #expect(try second.unprotect(ciphertext: sealed) == Data())
    #expect(keychain.writeCount == 1)
    #expect(try second.protect(plaintext: Data("x".utf8)).count == 4 + 12 + 1 + 16)
    #expect(keychain.writeCount == 1)
  }

  @Test("unprotect never creates a KEK and reports InvalidData when it is missing")
  func missingKEKOnUnprotect() throws {
    let creatorKeychain = FakeKEKKeychain()
    let creator = makeProtector(keychain: creatorKeychain)
    let sealed = try creator.protect(plaintext: Data("fixture".utf8))

    let emptyKeychain = FakeKEKKeychain()
    let reader = makeProtector(keychain: emptyKeychain)
    expectInvalidData {
      _ = try reader.unprotect(ciphertext: sealed)
    }
    #expect(emptyKeychain.writeCount == 0)
    #expect(emptyKeychain.createdValues.isEmpty)
  }

  @Test("malformed headers and tampered payload segments throw InvalidData")
  func tamperAndMalformedPayloads() throws {
    let keychain = FakeKEKKeychain()
    seededKeychainKey(keychain)
    let protector = makeProtector(keychain: keychain)
    let sealed = try protector.protect(plaintext: Data("123456".utf8))

    expectInvalidData { _ = try protector.unprotect(ciphertext: Data()) }
    expectInvalidData { _ = try protector.unprotect(ciphertext: Data(sealed.prefix(31))) }
    expectInvalidData {
      _ = try protector.unprotect(ciphertext: Data("PGK2".utf8) + Data(sealed.dropFirst(4)))
    }

    var tamperedNonce = sealed
    tamperedNonce[5] ^= 0x01
    expectInvalidData { _ = try protector.unprotect(ciphertext: tamperedNonce) }

    var tamperedCiphertext = sealed
    tamperedCiphertext[18] ^= 0x01
    expectInvalidData { _ = try protector.unprotect(ciphertext: tamperedCiphertext) }

    var tamperedTag = sealed
    tamperedTag[tamperedTag.count - 1] ^= 0x01
    expectInvalidData { _ = try protector.unprotect(ciphertext: tamperedTag) }

    let wrongKeyKeychain = FakeKEKKeychain()
    wrongKeyKeychain.seed(
      service: Self.service, account: Self.account, value: Data(repeating: 9, count: 32))
    let wrongKeyProtector = makeProtector(keychain: wrongKeyKeychain)
    expectInvalidData { _ = try wrongKeyProtector.unprotect(ciphertext: sealed) }
  }

  @Test("protect re-reads the KEK after errSecDuplicateItem")
  func duplicateItemReReads() throws {
    let keychain = FakeKEKKeychain()
    let existingKey = Data(repeating: 3, count: 32)
    keychain.seed(service: Self.service, account: Self.account, value: existingKey)
    keychain.enqueueRead(.notFound)
    keychain.enqueueWrite(.duplicate)

    let protector = makeProtector(keychain: keychain)
    let sealed = try protector.protect(plaintext: Data("dup".utf8))
    #expect(keychain.writeCount == 1)
    #expect(keychain.createdValues.isEmpty)
    #expect(keychain.readCount == 2)

    let reference = makeProtector(keychain: keychain)
    #expect(try reference.unprotect(ciphertext: sealed) == Data("dup".utf8))
  }

  @Test("keychain system failures map to CoreError.Io")
  func keychainFailuresMapToIo() {
    let readFailure = FakeKEKKeychain()
    readFailure.enqueueRead(.failure(OSStatus(-1)))
    expectIo {
      _ = try makeProtector(keychain: readFailure).protect(plaintext: Data("x".utf8))
    }

    let unprotectFailure = FakeKEKKeychain()
    unprotectFailure.enqueueRead(.failure(OSStatus(-2)))
    expectIo {
      _ = try makeProtector(keychain: unprotectFailure).unprotect(
        ciphertext: Data("PGK1".utf8) + Data(repeating: 0, count: 28))
    }

    let writeFailure = FakeKEKKeychain()
    writeFailure.enqueueRead(.notFound)
    writeFailure.enqueueWrite(.failure(OSStatus(-3)))
    expectIo {
      _ = try makeProtector(keychain: writeFailure).protect(plaintext: Data("x".utf8))
    }
    #expect(writeFailure.createdValues.isEmpty)
  }

  @Test("invalid stored KEK lengths throw InvalidData")
  func invalidKeyLength() {
    let keychain = FakeKEKKeychain()
    keychain.seed(
      service: Self.service, account: Self.account, value: Data(repeating: 1, count: 16))
    expectInvalidData {
      _ = try makeProtector(keychain: keychain).protect(plaintext: Data("x".utf8))
    }
    expectInvalidData {
      _ = try makeProtector(keychain: keychain).unprotect(
        ciphertext: Data("PGK1".utf8) + Data(repeating: 0, count: 28))
    }
  }

  @Test("prewarm caches existing KEK read-only and teardown zeroes the cache")
  func prewarmAndTeardown() throws {
    let keychain = FakeKEKKeychain()
    seededKeychainKey(keychain)
    let protector = makeProtector(keychain: keychain)

    try protector.prewarm()
    #expect(keychain.readCount == 1)
    #expect(keychain.writeCount == 0)

    let sealed = try protector.protect(plaintext: Data("cached".utf8))
    #expect(try protector.unprotect(ciphertext: sealed) == Data("cached".utf8))
    #expect(keychain.readCount == 1)

    protector.teardown()
    #expect(try protector.unprotect(ciphertext: sealed) == Data("cached".utf8))
    #expect(keychain.readCount == 2)
  }

  @Test("prewarm ignores a missing KEK without creating it")
  func prewarmMissingDoesNotCreate() throws {
    let keychain = FakeKEKKeychain()
    let protector = makeProtector(keychain: keychain)
    try protector.prewarm()
    #expect(keychain.readCount == 1)
    #expect(keychain.writeCount == 0)
    #expect(keychain.storedValue(service: Self.service, account: Self.account) == nil)

    _ = try protector.protect(plaintext: Data("later".utf8))
    #expect(keychain.writeCount == 1)
  }

  @Test("default services isolate Release and Debug builds")
  func defaultServiceIsolation() throws {
    #expect(
      KeychainSecretProtector.defaultService(for: .release) == "com.buddylabs.pinglide.kek")
    #expect(
      KeychainSecretProtector.defaultService(for: .debug)
        == "com.buddylabs.pinglide.dev.kek")

    let keychain = FakeKEKKeychain()
    let protector = KeychainSecretProtector.makeDefault(keychain: keychain, variant: .debug)
    let sealed = try protector.protect(plaintext: Data("debug".utf8))
    #expect(
      keychain.storedValue(
        service: "com.buddylabs.pinglide.dev.kek",
        account: KeychainSecretProtector.defaultAccount) != nil)
    #expect(try protector.unprotect(ciphertext: sealed) == Data("debug".utf8))
  }

  @Test("concurrent protect, unprotect, and teardown calls are serialized safely")
  func concurrentAccess() async throws {
    let keychain = FakeKEKKeychain()
    let protector = KeychainSecretProtector(
      keychain: keychain, service: Self.service, account: Self.account)
    let plaintexts = (0..<8).map { Data("payload-\($0)".utf8) }
    let sealed: [Data] = try await withThrowingTaskGroup(of: Data.self) { group in
      for plaintext in plaintexts {
        group.addTask { try protector.protect(plaintext: plaintext) }
      }
      var results: [Data] = []
      for try await value in group {
        results.append(value)
      }
      return results
    }
    #expect(sealed.count == plaintexts.count)
    #expect(keychain.writeCount == 1)
    let recovered = try sealed.map { try protector.unprotect(ciphertext: $0) }
    #expect(Set(recovered) == Set(plaintexts))

    let stress = try protector.protect(plaintext: Data("stress".utf8))
    let expected = Data("stress".utf8)
    try await withThrowingTaskGroup(of: Void.self) { group in
      for _ in 0..<8 {
        group.addTask {
          let plaintext = try protector.unprotect(ciphertext: stress)
          #expect(plaintext == expected)
        }
      }
      group.addTask {
        protector.teardown()
      }
      try await group.waitForAll()
    }
    #expect(try protector.unprotect(ciphertext: stress) == expected)
  }

  private func expectInvalidData(_ body: () throws -> Void) {
    expectCoreError(body) { error in
      if case .invalidData = error { return true }
      return false
    }
  }

  private func expectIo(_ body: () throws -> Void) {
    expectCoreError(body) { error in
      if case .io = error { return true }
      return false
    }
  }

  private func expectCoreError(_ body: () throws -> Void, matching: (CoreError) -> Bool) {
    do {
      try body()
      Issue.record("expected CoreError but no error was thrown")
    } catch let error as CoreError {
      #expect(matching(error), "unexpected CoreError: \(error)")
    } catch {
      Issue.record("expected CoreError, got \(error)")
    }
  }
}
