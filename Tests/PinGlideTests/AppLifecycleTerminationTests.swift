import AppKit
import Foundation
import Testing

@testable import PinGlide

@MainActor
private func invokeDirectly(_ item: NSMenuItem) {
  guard let action = item.action, let target = item.target as? NSObject else { return }
  _ = target.perform(action, with: item)
}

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

  @Test("Termination stops Core last, tears down UI, releases App Nap, and preserves clipboard")
  func terminationOrdering() async throws {
    let harness = try RuntimeHarness(
      launchMode: .explicit, sessionUnlocked: true, status: .registered)
    defer { harness.cleanup() }
    let order = OrderRecorder()
    harness.coreTeardownRecorder = order
    harness.client.onStop = {
      order.record("coreStop")
    }
    let runtime = harness.start()
    #expect(runtime.coordinator.isMainVisible)
    let pasteboardChangeCount = NSPasteboard.general.changeCount
    var cleanupFired = false
    _ = runtime.coordinator.settingsWindowController.addTransientCleanupHook {
      cleanupFired = true
    }
    let quitItem = try #require(runtime.statusBarController?.quitItem)
    let settingsItem = try #require(runtime.mainMenuController?.settingsItem)
    runtime.coordinator.closeMain()
    #expect(!runtime.coordinator.isMainVisible)
    let commandsBeforeTermination = harness.client.commands.count

    runtime.terminate()

    #expect(harness.client.stopCount == 1)
    #expect(order.recorded == ["coreStop", "protectorTeardown"])
    #expect(harness.teardownCounter.count == 1)
    #expect(harness.environment.endedActivities.count == 1)
    #expect(cleanupFired)
    #expect(harness.onTeardownHookCount == 1)
    #expect(harness.statusHost.removed)
    #expect(harness.pathMonitor.isCancelled)
    #expect(harness.environment.mainMenu == nil)
    #expect(harness.environment.windowsMenu == nil)
    #expect(!quitItem.isEnabled)
    #expect(!settingsItem.isEnabled)
    #expect(NSPasteboard.general.changeCount == pasteboardChangeCount)

    let policyHistoryCount = harness.environment.policyHistory.count
    runtime.openMain()
    runtime.openSettings()
    runtime.handleReopen()
    invokeDirectly(quitItem)
    invokeDirectly(settingsItem)
    harness.workspaceCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
    harness.workspaceCenter.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
    harness.distributedCenter.post(name: SessionLockMonitor.screenLockedNotification, object: nil)

    #expect(!runtime.coordinator.isMainVisible)
    #expect(!runtime.coordinator.isSettingsVisible)
    #expect(harness.environment.policyHistory.count == policyHistoryCount)
    #expect(harness.environment.terminateCount == 0)
    #expect(harness.connectivity.suspendedValues.isEmpty)
    #expect(harness.client.commands.count == commandsBeforeTermination)
    #expect(NSPasteboard.general.changeCount == pasteboardChangeCount)

    runtime.terminate()
    #expect(harness.client.stopCount == 1)
    #expect(harness.teardownCounter.count == 1)
    #expect(harness.environment.endedActivities.count == 1)
  }
}
