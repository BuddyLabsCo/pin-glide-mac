import AppKit
import Carbon
import Darwin
import Foundation
import Testing

@testable import PinGlide

private func makeAppleEvent(
  eventID: AEEventID,
  propertyData: NSAppleEventDescriptor? = nil
) -> NSAppleEventDescriptor {
  let event = NSAppleEventDescriptor(
    eventClass: AEEventClass(kCoreEventClass),
    eventID: eventID,
    targetDescriptor: nil,
    returnID: AEReturnID(kAutoGenerateReturnID),
    transactionID: AETransactionID(kAnyTransactionID)
  )
  if let propertyData {
    event.setParam(propertyData, forKeyword: AEKeyword(keyAEPropData))
  }
  return event
}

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

    let nestedDirectory = directory.appendingPathComponent("nested", isDirectory: true)
    let nestedLockURL = nestedDirectory.appendingPathComponent("instance.lock")
    guard case .acquired(let nestedLock) = try SingleInstanceLock.acquire(at: nestedLockURL) else {
      Issue.record("expected nested lock acquisition")
      return
    }
    #expect(try filePosixPermissions(nestedDirectory) == 0o700)
    #expect(try filePosixPermissions(nestedLockURL) == 0o600)
    nestedLock.release()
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

    let loginEvent = makeAppleEvent(
      eventID: AEEventID(kAEOpenApplication),
      propertyData: NSAppleEventDescriptor(enumCode: OSType(keyAELaunchedAsLogInItem))
    )
    #expect(LaunchModeDetector.isLoginItemOpenEvent(loginEvent))

    let plainOpenEvent = makeAppleEvent(eventID: AEEventID(kAEOpenApplication))
    #expect(!LaunchModeDetector.isLoginItemOpenEvent(plainOpenEvent))

    let wrongEnumEvent = makeAppleEvent(
      eventID: AEEventID(kAEOpenApplication),
      propertyData: NSAppleEventDescriptor(enumCode: OSType(0x7465_7374))
    )
    #expect(!LaunchModeDetector.isLoginItemOpenEvent(wrongEnumEvent))

    let wrongEventIDEvent = makeAppleEvent(
      eventID: AEEventID(kAEOpenDocuments),
      propertyData: NSAppleEventDescriptor(enumCode: OSType(keyAELaunchedAsLogInItem))
    )
    #expect(!LaunchModeDetector.isLoginItemOpenEvent(wrongEventIDEvent))
  }

  @Test("Existing-instance activation rejects a recycled or mismatched bundle identifier")
  func existingInstanceBundleValidation() {
    #expect(
      SystemExistingInstanceActivator.matchesBundleIdentifier(
        "com.buddylabs.pinglide", expected: "com.buddylabs.pinglide"))
    #expect(
      !SystemExistingInstanceActivator.matchesBundleIdentifier(
        "com.unrelated.app", expected: "com.buddylabs.pinglide"))
    #expect(SystemExistingInstanceActivator.matchesBundleIdentifier(nil, expected: nil))
    #expect(
      SystemExistingInstanceActivator.matchesBundleIdentifier(
        "com.buddylabs.pinglide", expected: nil))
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
    #expect(!secondary.runtime.hasCreatedCoordinator)
    #expect(secondary.environment.mainMenu == nil)
    #expect(secondary.activator.calls.count == 1)
    #expect(secondary.activator.calls.first?.ownerPID == getpid())
    #expect(secondary.activator.calls.first?.bundleIdentifier == "com.buddylabs.pinglide.test")
    #expect(secondary.activator.calls.first?.currentPID == 9_000)
    let scopedName = InstanceScope.openMainNotificationName(
      for: harness.paths.applicationSupportDirectory)
    #expect(secondary.notifications.recorded == [scopedName])
    #expect(secondary.events.recorded == ["post", "flush", "exit"])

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
    #expect(!secondary.runtime.hasCreatedCoordinator)
    #expect(secondary.events.recorded == ["exit"])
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
}
