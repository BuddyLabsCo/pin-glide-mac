import AppKit
import Foundation
import SwiftUI
import Testing

@testable import PinGlide

@Suite("Popup display reflow, lock lifecycle, and panel configuration")
@MainActor
struct PopupDisplayLockTests {
  @Test(
    "Disconnect reflows survivors to Display 1 without changing settings and reconnect resumes N")
  func displayDisconnectReflowAndReconnect() throws {
    let harness = try PopupStackHarness(popupDisplay: 2)
    defer { harness.cleanup() }
    harness.controller.handleOriginal(makeReceivedSms(order: 1, otp: "482913"))
    #expect(harness.host.frame(for: 1)?.minX == 2_488)
    #expect(harness.settingsStore.currentSettings.popupDisplay == 2)

    harness.topologyBox.topology = makeTestTopology(count: 1)
    harness.notificationCenter.post(
      name: NSApplication.didChangeScreenParametersNotification, object: nil)
    #expect(harness.controller.entries.map(\.order) == [1])
    #expect(harness.host.frame(for: 1)?.minX == 1_048)
    #expect(harness.settingsStore.currentSettings.popupDisplay == 2)
    #expect(harness.client.commands.isEmpty)

    harness.topologyBox.topology = makeTestTopology(count: 2)
    harness.notificationCenter.post(
      name: NSApplication.didChangeScreenParametersNotification, object: nil)
    harness.controller.handleOriginal(makeReceivedSms(order: 2, otp: "654321"))
    #expect(harness.host.frame(for: 1)?.minX == 1_048)
    #expect(harness.host.frame(for: 2)?.minX == 2_488)
  }

  @Test("Empty screens hide popups, report undisplayable, and keep Latest OTP")
  func emptyScreensSafety() throws {
    let harness = try PopupStackHarness()
    defer { harness.cleanup() }
    let latest = FakeLatestOtpHandle(code: "482913")
    harness.client.latestOtpHandle = latest
    harness.controller.handleOriginal(makeReceivedSms(order: 1, otp: "111111"))
    harness.controller.handleOriginal(makeReceivedSms(order: 2, otp: "222222"))

    harness.topologyBox.topology = DisplayTopology(descriptors: [])
    harness.notificationCenter.post(
      name: NSApplication.didChangeScreenParametersNotification, object: nil)
    #expect(harness.controller.entries.isEmpty)
    #expect(harness.host.activeOrders.isEmpty)
    #expect(harness.host.dismissAllCount >= 1)
    #expect(harness.client.poppedUndisplayableOrders.sorted() == [1, 2])
    #expect(harness.client.commands.isEmpty)
    #expect(harness.client.latestOtpHandle === latest)
    #expect(harness.client.latestOtp()?.code() == "482913")

    harness.controller.handleOriginal(makeReceivedSms(order: 3, otp: "333333"))
    #expect(harness.controller.entries.isEmpty)
    #expect(harness.client.poppedUndisplayableOrders.sorted() == [1, 2, 3])
    #expect(harness.client.latestOtp()?.code() == "482913")
    #expect(harness.host.presentations.count == 2)
  }

  @Test("Lock clears immediately with .locked and unlock shows one settled expanded candidate")
  func lockAndUnlockCandidate() throws {
    let harness = try PopupStackHarness()
    defer { harness.cleanup() }
    harness.controller.handleOriginal(makeReceivedSms(order: 1, otp: "482913"))
    let state = try #require(harness.host.state(for: 1))
    state.isHovered = true

    harness.controller.closeAllForLock()
    #expect(harness.controller.entries.isEmpty)
    #expect(state.isDismissing)
    #expect(harness.client.commands == [.popupClosed(order: 1, reason: .locked)])
    #expect(harness.host.dismissAllCount == 1)
    #expect(harness.host.dismissals.isEmpty)
    #expect(harness.clipboard.writeCalls == 0)

    harness.sessionState.updateUnlocked(2)
    let body = "Verification code received while locked"
    harness.controller.handleOriginal(
      makeReceivedSms(
        order: 2, body: body, otp: "654321", displayEpoch: 2, arrivalEpoch: nil))
    #expect(harness.controller.entries.count == 1)
    let candidate = try #require(harness.host.state(for: 2))
    #expect(candidate.otp == "654321")
    #expect(candidate.isExtracting == false)
    let frame = try #require(harness.host.frame(for: 2))
    let expectedHeight = PopupCardHeightCalculator.height(
      for: body, hasOtp: true, availableHeight: 850 - 28)
    #expect(frame.height == expectedHeight)
    #expect(harness.host.presentations.last?.order == 2)
    #expect(harness.scheduler.scheduledDurations == [.seconds(30)])
  }

  @Test("Popup panels are non-activating floating windows across Spaces")
  func panelConfiguration() {
    let panel = PopupPanel(frame: CGRect(x: 0, y: 0, width: 383, height: 300))
    #expect(!panel.canBecomeKey)
    #expect(!panel.canBecomeMain)
    #expect(panel.styleMask.contains(.borderless))
    #expect(panel.styleMask.contains(.nonactivatingPanel))
    #expect(panel.isFloatingPanel)
    #expect(!panel.hidesOnDeactivate)
    #expect(panel.level == .floating)
    #expect(panel.collectionBehavior.contains(.canJoinAllSpaces))
    #expect(panel.collectionBehavior.contains(.fullScreenAuxiliary))
    #expect(panel.collectionBehavior.contains(.stationary))
    #expect(panel.collectionBehavior.contains(.ignoresCycle))
    #expect(!panel.isOpaque)
    #expect(panel.backgroundColor == .clear)
    #expect(!panel.isReleasedWhenClosed)
    #expect(panel.animationBehavior == .none)
    panel.orderOut(nil)

    let hosting = PopupHostingView(rootView: EmptyView())
    hosting.frame = CGRect(x: 0, y: 0, width: 383, height: 300)
    hosting.updateTrackingAreas()
    #expect(hosting.acceptsFirstMouse(for: nil))
    #expect(
      hosting.trackingAreas.contains { area in
        area.options.contains(.activeAlways) && area.options.contains(.mouseEnteredAndExited)
      })
  }
}
