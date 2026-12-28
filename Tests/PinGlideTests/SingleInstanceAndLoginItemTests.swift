import AppKit
import Carbon
import Darwin
import Foundation
import Testing

@testable import PinGlide

@Suite("Single instance lock and Login Item registration")
@MainActor
struct SingleInstanceAndLoginItemTests {
  @Test("Lock file is 0600, records owner PID, rejects duplicates, and survives release")
  func lockFileLifecycle() throws {
    let directory = try makeTemporaryDirectory(prefix: "pinglide-instance-lock")
    defer { removeTemporaryDirectory(directory) }
    let paths = StoragePaths(applicationSupportDirectory: directory)
    try paths.ensureDirectory()
    let lockURL = paths.instanceLockFileURL
    #expect(lockURL.lastPathComponent == "instance.lock")

    guard case .acquired(let firstLock) = try SingleInstanceLock.acquire(at: lockURL) else {
      Issue.record("expected first lock acquisition")
      return
    }
    #expect(try filePosixPermissions(lockURL) == 0o600)
    let firstContents = try String(contentsOf: lockURL, encoding: .utf8)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    #expect(firstContents == "\(getpid())")

    guard case .alreadyLocked(let ownerPID) = try SingleInstanceLock.acquire(at: lockURL) else {
      Issue.record("expected second acquisition to report alreadyLocked")
      return
    }
    #expect(ownerPID == getpid())
    let secondContents = try String(contentsOf: lockURL, encoding: .utf8)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    #expect(secondContents == "\(getpid())")

    firstLock.release()
    #expect(FileManager.default.fileExists(atPath: lockURL.path))
    guard case .acquired(let thirdLock) = try SingleInstanceLock.acquire(at: lockURL) else {
      Issue.record("expected reacquisition after release")
      return
    }
    thirdLock.release()
  }

  @Test("Scoped open-Main notification name is stable per data directory")
  func scopedNotificationName() throws {
    let first = try makeTemporaryDirectory(prefix: "pinglide-scope-a")
    let second = try makeTemporaryDirectory(prefix: "pinglide-scope-b")
    defer {
      removeTemporaryDirectory(first)
      removeTemporaryDirectory(second)
    }
    let name = InstanceScope.openMainNotificationName(for: first)
    #expect(name == InstanceScope.openMainNotificationName(for: first))
    #expect(name != InstanceScope.openMainNotificationName(for: second))
    #expect(name.rawValue.hasPrefix("com.buddylabs.pinglide.openMain."))
  }

  @Test("Launch mode detects --startup and login-item Apple events")
  func launchModeDetection() {
    #expect(
      LaunchModeDetector.detect(arguments: [], isLoginItemAppleEvent: false) == .explicit)
    #expect(
      LaunchModeDetector.detect(arguments: ["--startup"], isLoginItemAppleEvent: false)
        == .silentLogin)
    #expect(
      LaunchModeDetector.detect(arguments: [], isLoginItemAppleEvent: true) == .silentLogin)

    let event = NSAppleEventDescriptor(
      eventClass: AEEventClass(kCoreEventClass),
      eventID: AEEventID(kAEOpenApplication),
      targetDescriptor: nil,
      returnID: AEReturnID(kAutoGenerateReturnID),
      transactionID: AETransactionID(kAnyTransactionID)
    )
    let propertyData = NSAppleEventDescriptor(enumCode: OSType(keyAELaunchedAsLogInItem))
    event.setParam(propertyData, forKeyword: AEKeyword(keyAEPropData))
    #expect(LaunchModeDetector.isLoginItemOpenEvent(event))
  }

  @Test("Explicit second launch activates owner, notifies scoped name, and exits 0")
  func explicitSecondLaunchHandoff() async throws {
    let harness = try RuntimeHarness(launchMode: .silentLogin, status: .registered)
    defer { harness.cleanup() }
    let primary = harness.start()
    #expect(!primary.coordinator.isMainVisible)

    let secondary = SecondaryEnvironment(
      paths: harness.paths, launchMode: .explicit, currentPID: 9_000)
    defer { secondary.cleanup() }
    secondary.start()

    #expect(secondary.exits.recorded == [0])
    #expect(secondary.coreCreations.isEmpty)
    #expect(secondary.statusHost.configureCount == 0)
    #expect(secondary.environment.mainMenu == nil)
    #expect(secondary.activator.calls.count == 1)
    #expect(secondary.activator.calls.first?.ownerPID == getpid())
    #expect(secondary.activator.calls.first?.bundleIdentifier == "com.buddylabs.pinglide.test")
    #expect(secondary.activator.calls.first?.currentPID == 9_000)
    let scopedName = InstanceScope.openMainNotificationName(
      for: harness.paths.applicationSupportDirectory)
    #expect(secondary.notifications.recorded == [scopedName])

    harness.distributedCenter.post(name: scopedName, object: nil)
    #expect(primary.coordinator.isMainVisible)
    #expect(harness.environment.activationPolicy == .regular)
  }

  @Test("Duplicate silent login launch exits 0 without activation or notification")
  func duplicateSilentLoginExitsSilently() async throws {
    let harness = try RuntimeHarness(launchMode: .silentLogin, status: .registered)
    defer { harness.cleanup() }
    _ = harness.start()

    let secondary = SecondaryEnvironment(
      paths: harness.paths, launchMode: .silentLogin, currentPID: 9_001)
    defer { secondary.cleanup() }
    secondary.start()

    #expect(secondary.exits.recorded == [0])
    #expect(secondary.activator.calls.isEmpty)
    #expect(secondary.notifications.recorded.isEmpty)
    #expect(secondary.coreCreations.isEmpty)
    #expect(secondary.environment.policyHistory.allSatisfy { $0 == .accessory })
  }

  @Test("Scoped notification and reopen open Main on the active route")
  func openMainRouteSelection() async throws {
    let harness = try RuntimeHarness(
      launchMode: .silentLogin, sessionUnlocked: true, status: .unregistered)
    defer { harness.cleanup() }
    let runtime = harness.start()
    #expect(!runtime.coordinator.isMainVisible)

    harness.distributedCenter.post(name: Notification.Name("com.example.unrelated"), object: nil)
    #expect(!runtime.coordinator.isMainVisible)

    let scopedName = InstanceScope.openMainNotificationName(
      for: harness.paths.applicationSupportDirectory)
    harness.distributedCenter.post(name: scopedName, object: nil)
    #expect(runtime.coordinator.isMainVisible)
    #expect(runtime.coordinator.route == .welcome)
    #expect(harness.environment.activationPolicy == .regular)

    runtime.coordinator.closeMain()
    #expect(harness.environment.activationPolicy == .accessory)
    harness.client.registration.snapshotValue = RegistrationSnapshot(
      status: .registered, pairings: [])
    runtime.handleReopen()
    #expect(runtime.coordinator.route == .devices)

    runtime.coordinator.closeMain()
    harness.client.pairingOperationHandle = FakePairingOperationHandle()
    runtime.handleReopen()
    #expect(runtime.coordinator.route == .pairing)

    runtime.coordinator.closeMain()
    harness.client.pairingOperationHandle = FakePairingOperationHandle(addingSender: true)
    runtime.handleReopen()
    #expect(runtime.coordinator.route == .addSender)

    runtime.coordinator.closeMain()
    harness.client.pairingOperationHandle = FakePairingOperationHandle(recoveringReceiver: true)
    runtime.handleReopen()
    #expect(runtime.coordinator.route == .recoverReceiver)
  }

  @Test("Missing settings triggers one-time registration and persists initialized")
  func registersFromMissingSettings() async throws {
    let harness = try RuntimeHarness(launchMode: .silentLogin, status: .registered)
    defer { harness.cleanup() }
    harness.loginItemService.setStatus(.enabled)
    _ = harness.start()

    #expect(harness.loginItemService.registerCount == 1)
    let loaded = harness.settingsStore.load()
    #expect(loaded.state == .valid)
    #expect(loaded.settings.launchAtLoginInitialized)
    #expect(try filePosixPermissions(harness.paths.settingsFileURL) == 0o600)
  }

  @Test("requiresApproval persists initialized without clobbering existing settings")
  func registersRequiresApproval() async throws {
    let harness = try RuntimeHarness(launchMode: .silentLogin, status: .registered)
    defer { harness.cleanup() }
    try harness.settingsStore.save(
      HostSettings(
        language: .chinese, launchAtLoginInitialized: false, popupDurationSeconds: "45"))
    harness.loginItemService.setStatus(.requiresApproval)
    _ = harness.start()

    #expect(harness.loginItemService.registerCount == 1)
    let loaded = harness.settingsStore.load()
    #expect(loaded.state == .valid)
    #expect(loaded.settings.launchAtLoginInitialized)
    #expect(loaded.settings.language == .chinese)
    #expect(loaded.settings.popupDurationSeconds == "45")
  }

  @Test("Registration failure leaves initialized false and missing file absent")
  func registrationFailureLeavesFalse() async throws {
    let harness = try RuntimeHarness(launchMode: .silentLogin, status: .registered)
    defer { harness.cleanup() }
    harness.loginItemService.setShouldThrow(true)
    _ = harness.start()

    #expect(harness.loginItemService.registerCount == 1)
    #expect(!FileManager.default.fileExists(atPath: harness.paths.settingsFileURL.path))
    let loaded = harness.settingsStore.load()
    #expect(loaded.state == .missing)
    #expect(!loaded.settings.launchAtLoginInitialized)
  }

  @Test("Already initialized settings skip registration")
  func skipsWhenInitialized() async throws {
    let harness = try RuntimeHarness(launchMode: .silentLogin, status: .registered)
    defer { harness.cleanup() }
    try harness.settingsStore.save(HostSettings(launchAtLoginInitialized: true))
    _ = harness.start()

    #expect(harness.loginItemService.registerCount == 0)
    #expect(harness.settingsStore.load().settings.launchAtLoginInitialized)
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
