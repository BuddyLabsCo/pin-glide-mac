import Foundation
import ReceiverCoreFFI
import Testing
import os

private final class InMemorySecretProtector: SecretProtector, Sendable {
  func protect(plaintext: Data) throws -> Data {
    Data(plaintext.map { $0 ^ 0xA5 })
  }

  func unprotect(ciphertext: Data) throws -> Data {
    Data(ciphertext.map { $0 ^ 0xA5 })
  }
}

private final class RecordingEventWaker: EventWaker, Sendable {
  private let count = OSAllocatedUnfairLock<Int>(initialState: 0)

  var wakeCount: Int {
    count.withLock { $0 }
  }

  func wake() {
    count.withLock { $0 += 1 }
  }
}

private final class EpochSessionStateProvider: SessionStateProvider, Sendable {
  private let epoch = OSAllocatedUnfairLock<UInt64?>(initialState: 1)

  func unlockedEpoch() -> UInt64? {
    epoch.withLock { $0 }
  }

  func setLocked() {
    epoch.withLock { $0 = nil }
  }

  func setUnlocked(_ value: UInt64) {
    epoch.withLock { $0 = value }
  }
}

@Suite("ReceiverCoreFFI real link smoke")
struct ReceiverCoreFFISmokeTests {
  @Test("Service origin validation normalizes HTTPS and rejects HTTP or non-origin values")
  func serviceOriginValidation() throws {
    let service = try Service(origin: "https://service.example.com/")
    #expect(service.origin() == "https://service.example.com")

    let ported = try Service(origin: "https://service.example.com:8443")
    #expect(ported.origin() == "https://service.example.com:8443")

    for invalid in [
      "http://service.example.com",
      "http://127.0.0.1:8080",
      "https://service.example.com/v2",
      "https://service.example.com/?x=1",
      "https://user:pass@service.example.com",
      "ftp://service.example.com",
      "",
      "not-a-url",
    ] {
      #expect(throws: CreateError.InvalidOrigin) {
        _ = try Service(origin: invalid)
      }
    }
  }

  @Test("Core starts, emits events, persists settings, and stops with real ReceiverCoreFFI")
  func coreLifecycle() throws {
    let tempDirectory = FileManager.default.temporaryDirectory
      .appendingPathComponent("pinglide-ffi-smoke-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDirectory) }

    let protector = InMemorySecretProtector()
    let waker = RecordingEventWaker()
    let core = try Core.start(
      storageDir: tempDirectory.path,
      protector: protector,
      configured: true,
      waker: waker
    )
    var stopped = false
    defer {
      if !stopped {
        core.stop()
      }
    }

    #expect(waker.wakeCount >= 1)
    let initialSnapshot = Snapshot(delivery: .unregistered, pairing: nil)
    #expect(core.snapshot() == initialSnapshot)

    if let firstEvent = core.nextEvent() {
      if case .state(let snapshot) = firstEvent {
        #expect(snapshot == initialSnapshot)
      } else {
        Issue.record("expected initial .state event")
      }
    } else {
      Issue.record("expected initial .state event")
    }
    #expect(core.nextEvent() == nil)

    let sessionState = EpochSessionStateProvider()
    let settings = PairingSettings(
      connectivity: ConnectivitySource(),
      sessionState: sessionState
    )
    let service = try Service(origin: "https://service.example.com/")
    let started = try core.startReceiver(service: service, settings: settings)
    #expect(started.startup == .unregistered)
    #expect(started.operation == nil)

    let wakesBeforeRefresh = waker.wakeCount
    try core.submit(command: .refresh)
    #expect(waker.wakeCount == wakesBeforeRefresh + 1)
    if let refreshEvent = core.nextEvent() {
      if case .refresh = refreshEvent {
      } else {
        Issue.record("expected .refresh event")
      }
    } else {
      Issue.record("expected .refresh event")
    }
    #expect(core.nextEvent() == nil)

    sessionState.setLocked()
    try core.submit(command: .sessionLocked)
    sessionState.setUnlocked(2)
    try core.submit(command: .sessionUnlocked(epoch: 2))

    core.stop()
    stopped = true
    core.stop()

    do {
      try core.submit(command: .refresh)
      Issue.record("expected CoreError.Stopped after Core.stop()")
    } catch let error as CoreError {
      if case .Stopped = error {
      } else {
        Issue.record("expected CoreError.Stopped, got \(error)")
      }
    }
  }

  @Test("Core persists AI extraction settings without plaintext keys")
  func coreSettingsPersistence() throws {
    let tempDirectory = FileManager.default.temporaryDirectory
      .appendingPathComponent("pinglide-ffi-settings-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDirectory) }

    let core = try Core.start(
      storageDir: tempDirectory.path,
      protector: InMemorySecretProtector(),
      configured: true,
      waker: RecordingEventWaker()
    )
    defer { core.stop() }

    #expect(core.settings() == SettingsSnapshot(enabled: false, source: .builtIn, custom: nil))
    try core.setModelSource(source: .custom)
    try core.setExtractionEnabled(enabled: true)

    let fixtureKey = "sk-smoke-fixture"
    try core.saveCustomModel(
      baseUrl: "https://models.example.com/v1",
      modelName: "smoke-model",
      effort: "medium",
      newKey: fixtureKey
    )

    let settingsFile = tempDirectory.appendingPathComponent("core-settings.json")
    #expect(FileManager.default.fileExists(atPath: settingsFile.path))
    let persistedSettings = try String(contentsOf: settingsFile, encoding: .utf8)
    #expect(!persistedSettings.contains(fixtureKey))
    #expect(try core.revealCustomKey(baseUrl: "https://models.example.com/v1") == fixtureKey)
  }
}
