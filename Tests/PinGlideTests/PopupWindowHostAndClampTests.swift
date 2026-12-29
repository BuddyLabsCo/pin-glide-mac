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
    let aboveVisibleFrame = CGRect(x: 1_000, y: 10_000, width: 383, height: 167)
    #expect(
      panel.constrainFrameRect(aboveVisibleFrame, to: NSScreen.main) == aboveVisibleFrame)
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

  @Test("PopupHostingView dispatch keeps hover active across card and close-button areas")
  func trackingAreaDispatch() throws {
    let hosting = PopupHostingView(rootView: EmptyView())
    hosting.frame = CGRect(x: 0, y: 0, width: 383, height: 300)
    hosting.updateTrackingAreas()
    #expect(hosting.acceptsFirstMouse(for: nil))
    func area(_ rect: CGRect) -> NSTrackingArea? {
      hosting.trackingAreas.first {
        $0.options.contains(.activeAlways) && $0.options.contains(.mouseEnteredAndExited)
          && $0.rect == rect
      }
    }
    let cardArea = try #require(
      area(CGRect(x: 7, y: hosting.isFlipped ? 7 : 0, width: 376, height: 293)))
    let closeArea = try #require(
      area(
        CGRect(
          x: 0, y: hosting.isFlipped ? 0 : hosting.bounds.height - 22, width: 22, height: 22)))
    var states: [Bool] = []
    hosting.onHoverChanged = { states.append($0) }
    func expectStep(_ area: NSTrackingArea, _ entered: Bool, _ expected: [Bool]) {
      #expect(hosting.dispatchHoverEvent(trackingArea: area, entered: entered))
      #expect(states == expected)
    }
    expectStep(closeArea, true, [])
    expectStep(closeArea, false, [])
    expectStep(cardArea, true, [true])
    expectStep(closeArea, true, [true])
    expectStep(cardArea, false, [true])
    expectStep(closeArea, false, [true, false])
    expectStep(cardArea, true, [true, false, true])
    expectStep(closeArea, true, [true, false, true])
    expectStep(closeArea, false, [true, false, true])
    expectStep(cardArea, false, [true, false, true, false])
    let foreign = NSTrackingArea(
      rect: .zero, options: [.mouseEnteredAndExited, .activeAlways], owner: nil, userInfo: nil)
    #expect(!hosting.dispatchHoverEvent(trackingArea: foreign, entered: true))
    #expect(!hosting.dispatchHoverEvent(trackingArea: nil, entered: true))
    #expect(states == [true, false, true, false])
  }
}
