import Foundation
import Testing

@testable import PinGlide

@Suite("Login Item auto-registration")
@MainActor
struct LoginItemRegistrationTests {
  private func withStartedHarness(
    configure: (RuntimeHarness) throws -> Void,
    verify: (RuntimeHarness) throws -> Void
  ) throws {
    let harness = try RuntimeHarness(launchMode: .silentLogin, status: .registered)
    defer { harness.cleanup() }
    try configure(harness)
    _ = harness.start()
    try verify(harness)
  }

  @Test("Missing settings triggers one-time registration and persists initialized")
  func registersFromMissingSettings() throws {
    try withStartedHarness(
      configure: { harness in
        harness.loginItemService.setStatus(.enabled)
      },
      verify: { harness in
        #expect(harness.loginItemService.registerCount == 1)
        let loaded = harness.settingsStore.load()
        #expect(loaded.state == .valid)
        #expect(loaded.settings.launchAtLoginInitialized)
        let permissions = try filePosixPermissions(harness.paths.settingsFileURL)
        #expect(permissions == 0o600)
      })
  }

  @Test("requiresApproval persists initialized without clobbering existing settings")
  func registersRequiresApproval() throws {
    try withStartedHarness(
      configure: { harness in
        try harness.settingsStore.save(
          HostSettings(
            language: .chinese, launchAtLoginInitialized: false, popupDurationSeconds: "45"))
        harness.loginItemService.setStatus(.notRegistered)
        harness.loginItemService.setShouldThrow(true)
        harness.loginItemService.setPostRegisterStatus(.requiresApproval)
      },
      verify: { harness in
        #expect(harness.loginItemService.registerCount == 1)
        let loaded = harness.settingsStore.load()
        #expect(loaded.state == .valid)
        #expect(loaded.settings.launchAtLoginInitialized)
        #expect(loaded.settings.language == .chinese)
        #expect(loaded.settings.popupDurationSeconds == "45")
      })
  }

  @Test("Registration failure leaves initialized false and missing file absent")
  func registrationFailureLeavesFalse() throws {
    try withStartedHarness(
      configure: { harness in
        harness.loginItemService.setStatus(.notRegistered)
        harness.loginItemService.setShouldThrow(true)
        harness.loginItemService.setPostRegisterStatus(.notRegistered)
      },
      verify: { harness in
        #expect(harness.loginItemService.registerCount == 1)
        #expect(!FileManager.default.fileExists(atPath: harness.paths.settingsFileURL.path))
        let loaded = harness.settingsStore.load()
        #expect(loaded.state == .missing)
        #expect(!loaded.settings.launchAtLoginInitialized)
      })
  }

  @Test("Already-registered SMAppService error persists initialized")
  func alreadyRegisteredErrorPersistsInitialized() throws {
    try withStartedHarness(
      configure: { harness in
        harness.loginItemService.setStatus(.enabled)
        harness.loginItemService.setShouldThrow(true)
        harness.loginItemService.setPostRegisterStatus(.enabled)
      },
      verify: { harness in
        #expect(harness.loginItemService.registerCount == 1)
        let loaded = harness.settingsStore.load()
        #expect(loaded.state == .valid)
        #expect(loaded.settings.launchAtLoginInitialized)
      })
  }

  @Test("Already initialized settings skip registration")
  func skipsWhenInitialized() throws {
    try withStartedHarness(
      configure: { harness in
        try harness.settingsStore.save(HostSettings(launchAtLoginInitialized: true))
      },
      verify: { harness in
        #expect(harness.loginItemService.registerCount == 0)
        #expect(harness.settingsStore.load().settings.launchAtLoginInitialized)
      })
  }

  @Test("Corrupt and unsupported-version settings are never modified or registered")
  func preservesUnreadableSettings() async throws {
    let cases: [(data: Data, state: HostSettingsFileState)] = [
      (Data("{broken".utf8), .corrupt),
      (
        Data(
          """
          {"version": 2, "language": "chinese", "launch_at_login_initialized": false, \
          "popup_duration_seconds": 30}
          """.utf8), .unsupportedVersion(2)
      ),
    ]
    for entry in cases {
      let harness = try RuntimeHarness(launchMode: .silentLogin, status: .registered)
      defer { harness.cleanup() }
      try entry.data.write(to: harness.paths.settingsFileURL)
      _ = harness.start()

      #expect(harness.loginItemService.registerCount == 0)
      #expect(try Data(contentsOf: harness.paths.settingsFileURL) == entry.data)
      #expect(harness.settingsStore.load().state == entry.state)
    }
  }

  @Test("Registration is scheduled without blocking startup")
  func registrationDoesNotBlockStartup() throws {
    let directory = try makeTemporaryDirectory(prefix: "pinglide-login-item")
    defer { removeTemporaryDirectory(directory) }
    let store = HostSettingsStore(directory: directory)
    let service = FakeLoginItemService(status: .enabled)
    let registrar = LoginItemAutoRegistrar(store: store, service: service)
    let executor = ManualMainQueueScheduler()

    registrar.schedule(executor: { work in executor.schedule(work) })
    #expect(executor.pendingCount == 1)
    #expect(service.registerCount == 0)
    #expect(!store.load().settings.launchAtLoginInitialized)

    executor.runAll()
    #expect(service.registerCount == 1)
    #expect(store.load().settings.launchAtLoginInitialized)
  }
}
