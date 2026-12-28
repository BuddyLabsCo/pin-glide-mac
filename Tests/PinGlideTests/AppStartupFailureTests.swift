import Foundation
import Testing

@testable import PinGlide

@Suite("Runtime startup failure cleanup")
@MainActor
struct AppStartupFailureTests {
  @Test("Core creation failure releases lock, observer, and App Nap without chrome")
  func coreCreationFailureCleanup() throws {
    let harness = try RuntimeHarness(
      launchMode: .silentLogin, sessionUnlocked: true, status: .registered)
    defer { harness.cleanup() }
    harness.shouldFailCore = true
    let runtime = harness.start()

    #expect(harness.makeCoreCounter.count == 1)
    #expect(harness.environment.activities.count == 1)
    #expect(harness.environment.endedActivities.count == 1)
    #expect(harness.statusHost.configureCount == 0)
    #expect(harness.environment.mainMenu == nil)
    #expect(harness.loginItemService.registerCount == 0)
    #expect(!FileManager.default.fileExists(atPath: harness.paths.settingsFileURL.path))

    let scoped = InstanceScope.openMainNotificationName(
      for: harness.paths.applicationSupportDirectory)
    harness.distributedCenter.post(name: scoped, object: nil)
    runtime.openMain()
    #expect(!runtime.hasCreatedCoordinator)
    #expect(harness.environment.activationPolicy == .accessory)

    guard
      case .acquired(let lock) = try SingleInstanceLock.acquire(
        at: harness.paths.instanceLockFileURL)
    else {
      Issue.record("instance lock was not released after Core creation failure")
      return
    }
    lock.release()
  }
}
