import Foundation
import PinGlide
import ReceiverCoreFFI
import Security
import Testing
import os

private final class SmokeKEKKeychain: PinGlide.KEKKeychain {
  private struct State {
    var stored: [String: Data] = [:]
    var readFailure: OSStatus?
  }

  private let lock = OSAllocatedUnfairLock(initialState: State())

  func seed(_ value: Data, service: String, account: String) {
    lock.withLock { state in
      state.stored["\(service)|\(account)"] = value
    }
  }

  func value(service: String, account: String) -> Data? {
    lock.withLock { $0.stored["\(service)|\(account)"] }
  }

  func setReadFailure(_ status: OSStatus?) {
    lock.withLock { $0.readFailure = status }
  }

  func read(service: String, account: String) -> PinGlide.KeychainReadResult {
    lock.withLock { state in
      if let failure = state.readFailure {
        return .failure(failure)
      }
      if let value = state.stored["\(service)|\(account)"] {
        return .found(value)
      }
      return .notFound
    }
  }

  func create(service: String, account: String, value: Data) -> PinGlide.KeychainWriteResult {
    lock.withLock { state in
      let key = "\(service)|\(account)"
      if state.stored[key] != nil {
        return .duplicate
      }
      state.stored[key] = value
      return .created
    }
  }
}

@MainActor
private func waitUntil(
  timeout: TimeInterval = 2.0, _ condition: () -> Bool
) async throws {
  let deadline = Date().addingTimeInterval(timeout)
  while !condition() {
    if Date() >= deadline {
      Issue.record("timed out waiting for condition")
      return
    }
    try await Task.sleep(nanoseconds: 10_000_000)
  }
}

private func smokeDirectory(_ prefix: String) throws -> URL {
  let directory = FileManager.default.temporaryDirectory
    .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  return directory
}

private func expectHostCoreError(
  _ body: () throws -> Void, matching: (PinGlide.CoreError) -> Bool
) {
  do {
    try body()
    Issue.record("expected CoreError but no error was thrown")
  } catch let error as PinGlide.CoreError {
    #expect(matching(error), "unexpected CoreError: \(error)")
  } catch {
    Issue.record("expected CoreError, got \(error)")
  }
}

@Suite("ReceiverCoreFFI Host bridge smoke")
struct FFIHostBridgeSmokeTests {
  @MainActor
  @Test("LiveReceiverCoreClient drains EventWaker events on main and handles session epochs")
  func liveClientEventDrainingAndSessionEpochs() async throws {
    let directory = try smokeDirectory("pinglide-live-drain")
    defer { try? FileManager.default.removeItem(at: directory) }

    let client = try PinGlide.LiveReceiverCoreClient(
      storageDirectory: directory,
      secretProtector: PinGlide.InMemorySecretProtector(),
      serviceOrigin: "https://service.example.com"
    )
    defer { client.stop() }

    let events = OSAllocatedUnfairLock<[PinGlide.ReceiverCoreEvent]>(initialState: [])
    client.eventHandler = { event in
      events.withLock { $0.append(event) }
    }

    try await waitUntil {
      events.withLock { current in
        current.contains { event in
          if case .state = event { return true }
          return false
        }
      }
    }
    let initial = events.withLock { current -> PinGlide.Snapshot? in
      for event in current {
        if case .state(let snapshot) = event {
          return snapshot
        }
      }
      return nil
    }
    #expect(initial == PinGlide.Snapshot(delivery: .unregistered, pairing: nil))

    let reception = try client.startReceiver()
    #expect(reception.startup == .unregistered)
    #expect(reception.operation == nil)

    try client.sessionState.submitLocked(to: client)
    #expect(client.sessionState.unlockedEpoch() == nil)
    try client.sessionState.submitUnlocked(epoch: 2, to: client)
    #expect(client.sessionState.unlockedEpoch() == 2)

    let countBefore = events.withLock { $0.count }
    try client.submit(command: .refresh)
    try await waitUntil {
      events.withLock { current in
        current.dropFirst(countBefore).contains { event in
          if case .refresh = event { return true }
          return false
        }
      }
    }

    client.stop()
    client.stop()
    #expect(client.eventHandler == nil)
    expectHostCoreError {
      try client.submit(command: .refresh)
    } matching: { error in
      if case .stopped = error { return true }
      return false
    }
    expectHostCoreError {
      _ = try client.startReceiver()
    } matching: { error in
      if case .stopped = error { return true }
      return false
    }
  }

  private func persistCustomModel(
    directory: URL, service: String, keychain: SmokeKEKKeychain, fixtureKey: String
  ) throws {
    let baseUrl = "https://models.example.com/v1"
    let client = try PinGlide.LiveReceiverCoreClient(
      storageDirectory: directory,
      secretProtector: PinGlide.KeychainSecretProtector(keychain: keychain, service: service),
      serviceOrigin: nil
    )
    defer { client.stop() }
    #expect(client.snapshot().delivery == .unconfigured)
    #expect(
      client.settings()
        == PinGlide.CoreSettingsSnapshot(enabled: false, source: .builtIn, custom: nil))
    try client.setExtractionEnabled(enabled: true)
    try client.setModelSource(source: .custom)
    try client.saveCustomModel(
      baseUrl: baseUrl, modelName: "smoke-model", effort: "medium", newKey: fixtureKey)
    #expect(try client.revealCustomKey(baseUrl: baseUrl) == fixtureKey)
    let persisted = try String(
      contentsOf: directory.appendingPathComponent("core-settings.json"), encoding: .utf8)
    #expect(!persisted.contains(fixtureKey))
    let storedKey = try #require(
      keychain.value(service: service, account: PinGlide.KeychainSecretProtector.defaultAccount))
    #expect(storedKey.count == 32)
  }

  private func tamperProtectedKey(in settingsFile: URL) throws -> Data {
    let original = try Data(contentsOf: settingsFile)
    var root = try #require(try JSONSerialization.jsonObject(with: original) as? [String: Any])
    var custom = try #require(root["custom"] as? [String: Any])
    var protectedKey = try #require(custom["protected_api_key"] as? [Int])
    #expect(!protectedKey.isEmpty)
    protectedKey[protectedKey.count - 1] = (protectedKey[protectedKey.count - 1] + 1) % 256
    custom["protected_api_key"] = protectedKey
    root["custom"] = custom
    try JSONSerialization.data(withJSONObject: root).write(to: settingsFile)
    return original
  }

  @Test("custom model persists across stop and restart with PGK1 ciphertext")
  func settingsPersistAcrossRestart() throws {
    let directory = try smokeDirectory("pinglide-restart-ffi")
    defer { try? FileManager.default.removeItem(at: directory) }
    let service = "com.buddylabs.pinglide.smoke.restart.kek"
    let keychain = SmokeKEKKeychain()
    let fixtureKey = "sk-ffi-smoke-fixture"
    let baseUrl = "https://models.example.com/v1"

    try persistCustomModel(
      directory: directory, service: service, keychain: keychain, fixtureKey: fixtureKey)

    let restarted = try PinGlide.LiveReceiverCoreClient(
      storageDirectory: directory,
      secretProtector: PinGlide.KeychainSecretProtector(keychain: keychain, service: service),
      serviceOrigin: nil
    )
    defer { restarted.stop() }
    #expect(try restarted.revealCustomKey(baseUrl: baseUrl) == fixtureKey)
    restarted.stop()
  }

  @Test("missing KEK, tampered PGK1, and keychain IO errors propagate across FFI")
  func pgk1ErrorsPropagateThroughFFI() throws {
    let directory = try smokeDirectory("pinglide-pgk1-ffi")
    defer { try? FileManager.default.removeItem(at: directory) }
    let service = "com.buddylabs.pinglide.smoke.errors.kek"
    let keychain = SmokeKEKKeychain()
    let fixtureKey = "sk-ffi-smoke-fixture"
    let baseUrl = "https://models.example.com/v1"
    let settingsFile = directory.appendingPathComponent("core-settings.json")
    try persistCustomModel(
      directory: directory, service: service, keychain: keychain, fixtureKey: fixtureKey)

    let missing = try PinGlide.LiveReceiverCoreClient(
      storageDirectory: directory,
      secretProtector: PinGlide.KeychainSecretProtector(
        keychain: SmokeKEKKeychain(), service: service),
      serviceOrigin: nil
    )
    defer { missing.stop() }
    expectHostCoreError {
      _ = try missing.revealCustomKey(baseUrl: baseUrl)
    } matching: { error in
      if case .invalidData = error { return true }
      return false
    }
    missing.stop()

    let originalSettings = try tamperProtectedKey(in: settingsFile)
    let tampered = try PinGlide.LiveReceiverCoreClient(
      storageDirectory: directory,
      secretProtector: PinGlide.KeychainSecretProtector(keychain: keychain, service: service),
      serviceOrigin: nil
    )
    defer { tampered.stop() }
    expectHostCoreError {
      _ = try tampered.revealCustomKey(baseUrl: baseUrl)
    } matching: { error in
      if case .invalidData = error { return true }
      return false
    }
    tampered.stop()

    try originalSettings.write(to: settingsFile)
    let failingKeychain = SmokeKEKKeychain()
    failingKeychain.setReadFailure(errSecInteractionNotAllowed)
    let failing = try PinGlide.LiveReceiverCoreClient(
      storageDirectory: directory,
      secretProtector: PinGlide.KeychainSecretProtector(
        keychain: failingKeychain, service: service),
      serviceOrigin: nil
    )
    defer { failing.stop() }
    expectHostCoreError {
      _ = try failing.revealCustomKey(baseUrl: baseUrl)
    } matching: { error in
      if case .io = error { return true }
      return false
    }
    failing.stop()
  }

  @Test("LiveReceiverCoreClient rejects non-HTTPS and non-origin service URLs")
  func liveClientRejectsInvalidServiceOrigin() throws {
    let directory = try smokeDirectory("pinglide-invalid-origin")
    defer { try? FileManager.default.removeItem(at: directory) }
    for origin in ["http://service.example.com", "https://service.example.com/v2"] {
      do {
        _ = try PinGlide.LiveReceiverCoreClient(
          storageDirectory: directory,
          secretProtector: PinGlide.InMemorySecretProtector(),
          serviceOrigin: origin
        )
        Issue.record("expected invalid origin for \(origin)")
      } catch let error as PinGlide.CreateError {
        #expect(error == .invalidOrigin)
      } catch {
        Issue.record("unexpected error \(error)")
      }
    }
  }
}
