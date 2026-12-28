import AppKit
import Foundation
import Testing

@testable import PinGlide

@Suite("Popup runtime integration")
@MainActor
struct PopupRuntimeIntegrationTests {
  @Test(
    "Runtime routes Core events, keeps accessory policy, locks before sessionLocked, and unlocks")
  func runtimePopupLifecycle() throws {
    let harness = try RuntimeHarness(
      launchMode: .silentLogin, sessionUnlocked: true, status: .registered)
    defer { harness.cleanup() }
    let runtime = harness.start()
    #expect(runtime.popupStackController != nil)
    let source = FakePopupSourceHandle(order: 1)
    harness.client.emit(
      .original(
        makeReceivedSms(
          order: 1, body: "Your code is 482913", otp: "482913", source: source)))
    #expect(harness.popupWindowHost.presentations.map(\.order) == [1])
    #expect(harness.environment.activationPolicy == .accessory)
    let policyHistoryCount = harness.environment.policyHistory.count

    harness.client.emit(
      .popupUpdate(FakePopupUpdateHandle(source: source, state: .pending)))
    #expect(harness.popupWindowHost.state(for: 1)?.isExtracting == true)

    harness.distributedCenter.post(
      name: SessionLockMonitor.screenLockedNotification, object: nil)
    #expect(runtime.popupStackController?.entries.isEmpty == true)
    #expect(harness.popupWindowHost.activeOrders.isEmpty)
    #expect(harness.onClosePopupsCount == 1)
    let lockedIndex = harness.client.commands.firstIndex(
      of: .popupClosed(order: 1, reason: .locked))
    let sessionLockedIndex = harness.client.commands.firstIndex(of: .sessionLocked)
    #expect(lockedIndex != nil)
    #expect(sessionLockedIndex != nil)
    if let lockedIndex, let sessionLockedIndex {
      #expect(lockedIndex < sessionLockedIndex)
    }
    #expect(harness.environment.policyHistory.count == policyHistoryCount)

    harness.sessionUnlocked = true
    harness.workspaceCenter.post(
      name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
    #expect(harness.client.commands.last == .sessionUnlocked(epoch: 2))
    harness.client.emit(
      .original(
        makeReceivedSms(
          order: 2, body: "Locked code", otp: "654321", displayEpoch: 2,
          arrivalEpoch: nil)))
    #expect(harness.popupWindowHost.presentations.last?.order == 2)
    #expect(harness.popupWindowHost.state(for: 2)?.otp == "654321")
    #expect(harness.popupExpiryScheduler.scheduledDurations == [.seconds(30)])
  }

  @Test("Termination tears down popups without touching the clipboard")
  func terminationTearsDownPopups() throws {
    let harness = try RuntimeHarness(
      launchMode: .silentLogin, sessionUnlocked: true, status: .registered)
    defer { harness.cleanup() }
    let runtime = harness.start()
    harness.client.emit(
      .original(makeReceivedSms(order: 1, otp: "482913")))
    #expect(harness.popupWindowHost.activeOrders == [1])
    let pasteboardChangeCount = NSPasteboard.general.changeCount

    runtime.terminate()

    #expect(harness.popupWindowHost.activeOrders.isEmpty)
    #expect(harness.popupWindowHost.dismissAllCount >= 1)
    #expect(harness.clipboardPasteboard.writeCalls == 0)
    #expect(NSPasteboard.general.changeCount == pasteboardChangeCount)
    #expect(runtime.popupStackController == nil)
    #expect(harness.onTeardownHookCount == 1)
  }
}
