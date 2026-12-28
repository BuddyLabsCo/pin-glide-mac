import AppKit
import Foundation
import Testing

@testable import PinGlide

@Suite("Resident runtime startup and graceful termination")
@MainActor
struct AppLifecycleTerminationTests {
  @Test("Startup locks before Core, holds App Nap, and wires lifecycle monitors")
  func startupOrderingAndMonitors() async throws {
    let harness = try RuntimeHarness(
      launchMode: .silentLogin, sessionUnlocked: true, status: .registered)
    defer { harness.cleanup() }

    var lockSeenAtCoreCreation = false
    var lockPID = ""
    harness.onMakeCore = {
      let url = harness.paths.instanceLockFileURL
      lockSeenAtCoreCreation = FileManager.default.fileExists(atPath: url.path)
      lockPID =
        (try? String(contentsOf: url, encoding: .utf8))?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    let runtime = harness.start()

    #expect(lockSeenAtCoreCreation)
    #expect(lockPID == "\(getpid())")
    #expect(harness.makeCoreCounter.count == 1)
    #expect(harness.environment.activities.count == 1)
    let activity = try #require(harness.environment.activities.first)
    #expect(activity.options == [.userInitiatedAllowingIdleSystemSleep])
    #expect(activity.reason == "Receive real-time SMS deliveries")
    #expect(harness.environment.endedActivities.isEmpty)
    #expect(harness.client.startReceiverCount == 1)
    #expect(harness.client.eventHandler != nil)
    #expect(harness.pathMonitor.isStarted)
    #expect(harness.client.commands == [.sessionUnlocked(epoch: 1)])
    #expect(harness.environment.activationPolicy == .accessory)
    #expect(!runtime.coordinator.isMainVisible)

    harness.workspaceCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
    harness.workspaceCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
    #expect(harness.connectivity.suspendedValues == [true, false])
    harness.pathMonitor.emit(NetworkPathSnapshot(isSatisfied: true, interfaceTypes: [.wifi]))
    harness.pathMonitor.emit(NetworkPathSnapshot(isSatisfied: true, interfaceTypes: [.cellular]))
    #expect(harness.connectivity.improvedCount == 1)
  }

}
