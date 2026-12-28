import AppKit
import Foundation
import Testing

@testable import PinGlide

@MainActor
private func wireTerminationRecorders(_ harness: RuntimeHarness, order: OrderRecorder) {
  harness.coreTeardownRecorder = order
  harness.teardownHookRecorder = order
  harness.client.onStop = {
    order.record(Thread.isMainThread ? "coreStop" : "coreStopOffMain")
  }
  harness.statusHost.onRemove = { order.record("statusHostRemove") }
  harness.pathMonitor.onCancel = { order.record("pathMonitorCancel") }
  harness.environment.onEndActivity = { _ in order.record("endActivity") }
}

@MainActor
private func assertTerminationInert(
  _ runtime: AppRuntimeController,
  harness: RuntimeHarness,
  menuItems: (quit: NSMenuItem, settings: NSMenuItem),
  commandsBefore: Int,
  pasteboardChangeCount: Int
) {
  let policyHistoryCount = harness.environment.policyHistory.count
  runtime.openMain()
  runtime.openSettings()
  runtime.handleReopen()
  invokeMenuItem(menuItems.quit)
  invokeMenuItem(menuItems.settings)
  harness.workspaceCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
  harness.workspaceCenter.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
  harness.distributedCenter.post(name: SessionLockMonitor.screenLockedNotification, object: nil)
  #expect(!runtime.coordinator.isMainVisible)
  #expect(!runtime.coordinator.isSettingsVisible)
  #expect(harness.environment.policyHistory.count == policyHistoryCount)
  #expect(harness.environment.terminateCount == 0)
  #expect(harness.connectivity.suspendedValues.isEmpty)
  #expect(harness.client.commands.count == commandsBefore)
  #expect(NSPasteboard.general.changeCount == pasteboardChangeCount)
}

private func assertLockReleased(_ harness: RuntimeHarness) throws {
  guard
    case .acquired(let reacquired) = try SingleInstanceLock.acquire(
      at: harness.paths.instanceLockFileURL)
  else {
    Issue.record("instance lock was not released on termination")
    return
  }
  reacquired.release()
}

@Suite("Graceful termination ordering")
@MainActor
struct TerminationOrderingTests {
  @Test("Termination tears down UI and monitors before Core stop and releases lock")
  func stopsCoreLast() throws {
    let harness = try RuntimeHarness(
      launchMode: .explicit, sessionUnlocked: true, status: .registered)
    defer { harness.cleanup() }
    let order = OrderRecorder()
    wireTerminationRecorders(harness, order: order)
    let runtime = harness.start()
    #expect(runtime.coordinator.isMainVisible)
    let pasteboardChangeCount = NSPasteboard.general.changeCount
    _ = runtime.coordinator.settingsWindowController.addTransientCleanupHook {
      order.record("settingsCleanup")
    }
    let quitItem = try #require(runtime.statusBarController?.quitItem)
    let settingsItem = try #require(runtime.mainMenuController?.settingsItem)
    runtime.coordinator.closeMain()
    #expect(!runtime.coordinator.isMainVisible)
    let commandsBeforeTermination = harness.client.commands.count

    runtime.terminate()

    #expect(harness.client.stopCount == 1)
    #expect(
      order.recorded == [
        "pathMonitorCancel", "statusHostRemove", "settingsCleanup", "teardownHook",
        "endActivity", "coreStop", "protectorTeardown",
      ])
    #expect(harness.teardownCounter.count == 1)
    #expect(harness.environment.endedActivities.count == 1)
    #expect(
      harness.environment.endedActivities.first === harness.environment.activities.first?.token)
    #expect(harness.onTeardownHookCount == 1)
    #expect(harness.statusHost.removed)
    #expect(harness.pathMonitor.isCancelled)
    #expect(harness.environment.mainMenu == nil)
    #expect(harness.environment.windowsMenu == nil)
    #expect(!quitItem.isEnabled)
    #expect(!settingsItem.isEnabled)
    #expect(NSPasteboard.general.changeCount == pasteboardChangeCount)

    try assertLockReleased(harness)
    assertTerminationInert(
      runtime, harness: harness, menuItems: (quitItem, settingsItem),
      commandsBefore: commandsBeforeTermination, pasteboardChangeCount: pasteboardChangeCount)

    runtime.terminate()
    #expect(harness.client.stopCount == 1)
    #expect(harness.teardownCounter.count == 1)
    #expect(harness.environment.endedActivities.count == 1)
  }
}
