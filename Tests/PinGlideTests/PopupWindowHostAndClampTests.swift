import AppKit
import Foundation
import SwiftUI
import Testing

@testable import PinGlide

@Suite("Popup window host, clamp, and tracking area tests")
@MainActor
struct PopupWindowHostAndClampTests {
  @Test("Short work areas clamp body height and display reflow recomputes card heights")
  func clampedAndReflowedCardHeights() throws {
    let shortFrame = CGRect(x: 0, y: 0, width: 1_440, height: 180)
    let tallFrame = CGRect(x: 1_440, y: 0, width: 1_440, height: 900)
    let tallVisible = CGRect(x: 1_440, y: 25, width: 1_440, height: 850)
    let primaryOnly = DisplayTopology(descriptors: [
      DisplayDescriptor(displayID: 1, frame: shortFrame, visibleFrame: shortFrame)
    ])
    let both = DisplayTopology(descriptors: [
      DisplayDescriptor(displayID: 1, frame: shortFrame, visibleFrame: shortFrame),
      DisplayDescriptor(displayID: 2, frame: tallFrame, visibleFrame: tallVisible),
    ])
    let harness = try PopupStackHarness(topology: both, popupDisplay: 2)
    defer { harness.cleanup() }
    let body = String(repeating: "Long SMS body line for clamping.\n", count: 20)
    harness.controller.handleOriginal(
      makeReceivedSms(order: 1, body: body, otp: "482913"))
    let state = try #require(harness.host.state(for: 1))
    #expect(state.bodyHeight == PopupLayoutMetrics.maxBodyHeight)
    #expect(harness.host.frame(for: 1)?.height == 248)

    harness.topologyBox.topology = primaryOnly
    harness.notificationCenter.post(
      name: NSApplication.didChangeScreenParametersNotification, object: nil)
    #expect(harness.controller.entries.first?.assignedDisplayID == 1)
    #expect(state.bodyHeight == 32)
    #expect(harness.controller.entries.first?.cardHeight == 152)
    #expect(harness.host.frame(for: 1)?.height == 152)
    #expect(harness.host.frame(for: 1)?.minX == 1_048)
  }

  @Test("AppKitPopupWindowHost presents, updates, and dismisses real non-activating panels")
  func appKitWindowHostDirect() throws {
    let host = AppKitPopupWindowHost()
    let localization = LocalizationController(
      preference: .english,
      bundle: .main,
      notificationCenter: NotificationCenter(),
      preferredLanguages: { ["en-US"] }
    )
    let reduceMotion = ReduceMotionObserver(notificationCenter: NotificationCenter()) { false }
    let state = PopupCardState(
      received: makeReceivedSms(order: 42, body: "Your code is 123456", otp: "123456"))
    let cardFrame = CGRect(x: 1_000, y: 600, width: 376, height: 160)

    host.present(
      state: state, cardFrame: cardFrame, localization: localization,
      reduceMotion: reduceMotion, animated: false)
    #expect(host.visibleOrders == [42])
    let panel = try #require(host.panels[42])
    #expect(panel.frame == PopupStackLayout.panelFrame(for: cardFrame))
    #expect(panel.contentView?.acceptsFirstMouse(for: nil) == true)

    let moved = cardFrame.offsetBy(dx: -12, dy: -20)
    host.updateFrames([42: moved], animated: false, duration: 0.2)
    #expect(panel.frame == PopupStackLayout.panelFrame(for: moved))

    host.dismiss(order: 42, animated: false)
    #expect(host.visibleOrders.isEmpty)
    #expect(host.panels[42] == nil)
    #expect(!panel.isVisible)

    host.present(
      state: state, cardFrame: cardFrame, localization: localization,
      reduceMotion: reduceMotion, animated: false)
    #expect(host.visibleOrders == [42])
    host.dismissAllImmediately()
    #expect(host.visibleOrders.isEmpty)
    #expect(host.panels.isEmpty)
  }

  @Test("PopupHostingView tracks hover on the visible card bounds and forwards foreign areas")
  func trackingAreaDispatch() throws {
    let hosting = PopupHostingView(rootView: EmptyView())
    hosting.frame = CGRect(x: 0, y: 0, width: 383, height: 300)
    hosting.updateTrackingAreas()
    #expect(hosting.acceptsFirstMouse(for: nil))
    let expectedCardRect = CGRect(
      x: 7, y: hosting.isFlipped ? 7 : 0, width: 376, height: 293)
    let hoverArea = try #require(
      hosting.trackingAreas.first { area in
        area.options.contains(.activeAlways) && area.options.contains(.mouseEnteredAndExited)
          && area.rect == expectedCardRect
      })
    var hoverStates: [Bool] = []
    hosting.onHoverChanged = { hoverStates.append($0) }
    #expect(hosting.dispatchHoverEvent(trackingArea: hoverArea, entered: true))
    #expect(hosting.dispatchHoverEvent(trackingArea: hoverArea, entered: false))
    #expect(hoverStates == [true, false])
    let foreignArea = NSTrackingArea(
      rect: .zero, options: [.mouseEnteredAndExited, .activeAlways], owner: nil,
      userInfo: nil)
    #expect(!hosting.dispatchHoverEvent(trackingArea: foreignArea, entered: true))
    #expect(!hosting.dispatchHoverEvent(trackingArea: nil, entered: true))
    #expect(hoverStates == [true, false])
  }
}
