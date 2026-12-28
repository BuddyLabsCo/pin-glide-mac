import AppKit
import Foundation
import Testing

@testable import PinGlide

@Suite("Floating popup stack behavior")
@MainActor
struct PopupStackBehaviorTests {
  private func smallDisplayTopology(workAreaHeight: CGFloat) -> DisplayTopology {
    let frame = CGRect(x: 0, y: 0, width: 1_440, height: workAreaHeight)
    return DisplayTopology(descriptors: [
      DisplayDescriptor(displayID: 1, frame: frame, visibleFrame: frame)
    ])
  }

  @Test("Arrivals anchor top-right and stack downward with newest on top")
  func arrivalAnchorsAndStacks() throws {
    let harness = try PopupStackHarness()
    defer { harness.cleanup() }
    harness.controller.handleOriginal(makeReceivedSms(order: 1, otp: "482913"))
    harness.controller.handleOriginal(makeReceivedSms(order: 2))

    #expect(harness.host.presentations.map(\.order) == [1, 2])
    let top = try #require(harness.host.frame(for: 2))
    let lower = try #require(harness.host.frame(for: 1))
    #expect(top.maxX == 1_424)
    #expect(top.width == 376)
    #expect(top.maxY == 861)
    #expect(lower.maxY == top.minY - 14)
  }

  @Test("Global five-popup cap evicts the oldest popup as evicted")
  func globalCapEvictsOldest() throws {
    let harness = try PopupStackHarness()
    defer { harness.cleanup() }
    for order in UInt64(1)...6 {
      harness.controller.handleOriginal(makeReceivedSms(order: order, otp: "123456"))
    }
    #expect(harness.controller.entries.map(\.order) == [6, 5, 4, 3, 2])
    #expect(harness.client.commands == [.popupClosed(order: 1, reason: .evicted)])
    #expect(harness.host.dismissals == [.init(order: 1, animated: true)])
    #expect(!harness.host.visibleOrders.contains(1))
  }

  @Test("Global five-popup cap applies across multiple displays")
  func globalCapAcrossDisplays() throws {
    let harness = try PopupStackHarness(popupDisplay: 1)
    defer { harness.cleanup() }
    for order in UInt64(1)...3 {
      harness.controller.handleOriginal(makeReceivedSms(order: order, otp: "123456"))
    }
    try harness.settingsStore.update { $0.popupDisplay = 2 }
    for order in UInt64(4)...5 {
      harness.controller.handleOriginal(makeReceivedSms(order: order, otp: "123456"))
    }
    harness.controller.handleOriginal(makeReceivedSms(order: 6, otp: "123456"))
    #expect(harness.controller.entries.map(\.order) == [6, 5, 4, 3, 2])
    #expect(harness.client.commands == [.popupClosed(order: 1, reason: .evicted)])
    #expect(harness.host.frame(for: 2)?.minX == 1_048)
    #expect(harness.host.frame(for: 3)?.minX == 1_048)
    #expect(harness.host.frame(for: 4)?.minX == 2_488)
    #expect(harness.host.frame(for: 6)?.minX == 2_488)
  }

  @Test("Undisplayable reporting does not duplicate an order that is already visible")
  func undisplayableDeduplication() throws {
    let harness = try PopupStackHarness()
    defer { harness.cleanup() }
    harness.controller.handleOriginal(makeReceivedSms(order: 1, otp: "482913"))
    harness.controller.hideAllUndisplayable(order: 1)
    #expect(harness.client.poppedUndisplayableOrders == [1])
    #expect(harness.controller.entries.isEmpty)
    #expect(harness.host.activeOrders.isEmpty)
  }

  @Test("Work-area overflow on arrival evicts the oldest popup")
  func arrivalOverflowEvictsOldest() {
    let harness = try? PopupStackHarness(topology: smallDisplayTopology(workAreaHeight: 200))
    guard let harness else {
      Issue.record("failed to make popup harness")
      return
    }
    defer { harness.cleanup() }
    harness.controller.handleOriginal(
      makeReceivedSms(order: 1, body: "Your code is 111111", otp: "111111"))
    #expect(harness.controller.entries.map(\.order) == [1])
    #expect(harness.host.dismissals.isEmpty)

    harness.controller.handleOriginal(
      makeReceivedSms(order: 2, body: "Your code is 222222", otp: "222222"))
    #expect(harness.controller.entries.map(\.order) == [2])
    #expect(harness.client.commands == [.popupClosed(order: 1, reason: .evicted)])
    #expect(harness.host.dismissals.map(\.order) == [1])
  }

  @Test("OTP expansion reflows lower cards and evicts overflowed oldest popup")
  func expansionOverflowEvictsOldest() throws {
    let harness = try PopupStackHarness(topology: smallDisplayTopology(workAreaHeight: 268))
    defer { harness.cleanup() }
    let source = FakePopupSourceHandle(order: 2)
    harness.controller.handleOriginal(
      makeReceivedSms(order: 1, body: "Your code is 111111"))
    harness.controller.handleOriginal(
      makeReceivedSms(order: 2, body: "Your code is 482913", source: source))
    #expect(harness.controller.entries.map(\.order) == [2, 1])
    let topFrameBefore = try #require(harness.host.frame(for: 2))

    harness.controller.handlePopupUpdate(
      FakePopupUpdateHandle(source: source, state: .finished(code: "482913")))
    #expect(harness.controller.entries.map(\.order) == [2])
    #expect(harness.client.commands == [.popupClosed(order: 1, reason: .evicted)])
    let topFrameAfter = try #require(harness.host.frame(for: 2))
    #expect(topFrameAfter.maxY == topFrameBefore.maxY)
    #expect(topFrameAfter.height == topFrameBefore.height + 47)
  }

  @Test("Popup update mutates the live card in place, expanding or fading silently")
  func inPlaceUpdateAndSilentFinish() throws {
    let harness = try PopupStackHarness()
    defer { harness.cleanup() }
    let source = FakePopupSourceHandle(order: 1)
    let body = "Your code is 482913"
    harness.controller.handleOriginal(makeReceivedSms(order: 1, body: body, source: source))
    let state = try #require(harness.host.state(for: 1))
    let before = try #require(harness.host.frame(for: 1))
    #expect(state.isExtracting == false)
    state.isHovered = true

    harness.controller.handlePopupUpdate(FakePopupUpdateHandle(source: source, state: .pending))
    #expect(state.isExtracting == true)
    #expect(state.isHovered == true)
    #expect(harness.host.presentations.count == 1)
    #expect(harness.host.state(for: 1) === state)

    harness.controller.handlePopupUpdate(
      FakePopupUpdateHandle(source: source, state: .finished(code: "482913")))
    let after = try #require(harness.host.frame(for: 1))
    #expect(state.otp == "482913")
    #expect(state.isExtracting == false)
    #expect(state.isHovered == true)
    #expect(harness.host.presentations.count == 1)
    #expect(after.maxY == before.maxY)
    #expect(after.height == before.height + 47)
    let lastUpdate = try #require(harness.host.frameUpdates.last)
    #expect(lastUpdate.animated)
    #expect(lastUpdate.duration == PopupLayoutMetrics.otpExpandDuration)

    let source2 = FakePopupSourceHandle(order: 2)
    harness.controller.handleOriginal(
      makeReceivedSms(order: 2, body: "No code here", source: source2))
    harness.controller.handlePopupUpdate(FakePopupUpdateHandle(source: source2, state: .pending))
    let state2 = try #require(harness.host.state(for: 2))
    let frame2 = try #require(harness.host.frame(for: 2))
    let updatesBeforeSilent = harness.host.frameUpdates.count
    harness.controller.handlePopupUpdate(
      FakePopupUpdateHandle(source: source2, state: .finished(code: nil)))
    #expect(state2.isExtracting == false)
    #expect(state2.otp == nil)
    #expect(harness.host.frame(for: 2) == frame2)
    #expect(harness.host.frameUpdates.count == updatesBeforeSilent)

    harness.controller.handlePopupUpdate(
      FakePopupUpdateHandle(
        isCurrent: false, source: source2, state: .finished(code: "999999")))
    #expect(state2.otp == nil)
  }

  @Test("Copy code writes the full privacy-marked OTP before dismissing and guards stale sources")
  func copyCodeAndRaceGuards() throws {
    let harness = try PopupStackHarness()
    defer { harness.cleanup() }
    let longCode = String(repeating: "9137", count: 30)
    let source = FakePopupSourceHandle(order: 1, isActive: true, isPaired: true)
    harness.controller.handleOriginal(
      makeReceivedSms(order: 1, body: "Long code", otp: longCode, source: source))
    let state = try #require(harness.host.state(for: 1))
    state.onCopyCode?()

    let item = try #require(harness.clipboard.items.first)
    #expect(harness.clipboard.writeCalls == 1)
    #expect(item.string(forType: .string) == longCode)
    #expect(item.types.contains(OtpClipboardWriter.transientType))
    #expect(item.types.contains(OtpClipboardWriter.concealedType))
    #expect(harness.client.commands == [.popupClosed(order: 1, reason: .dismissed)])
    #expect(harness.host.dismissals == [.init(order: 1, animated: true)])
    #expect(harness.controller.entries.isEmpty)

    let guarded = FakePopupSourceHandle(order: 2, isActive: true, isPaired: false)
    harness.controller.handleOriginal(
      makeReceivedSms(order: 2, body: "Code", otp: "123456", source: guarded))
    let guardedState = try #require(harness.host.state(for: 2))
    guardedState.onCopyCode?()
    #expect(harness.clipboard.writeCalls == 1)
    #expect(harness.controller.entries.map(\.order) == [2])

    guarded.isPairedValue = true
    harness.sessionState.updateUnlocked(2)
    guardedState.onCopyCode?()
    #expect(harness.clipboard.writeCalls == 1)
    #expect(harness.controller.entries.map(\.order) == [2])
    harness.sessionState.updateUnlocked(1)

    guarded.closedValue = .dismissed
    guardedState.onCopyCode?()
    #expect(harness.clipboard.writeCalls == 1)
    #expect(harness.controller.entries.map(\.order) == [2])

    guarded.closedValue = nil
    guardedState.onCopyCode?()
    #expect(harness.clipboard.writeCalls == 2)
    #expect(harness.clipboard.items.last?.string(forType: .string) == "123456")
    #expect(harness.controller.entries.isEmpty)
  }

  @Test("Expiry ignores hover, dismiss is idempotent, and Reduce Motion is instant")
  func expiryHoverDismissAndReduceMotion() throws {
    let harness = try PopupStackHarness()
    defer { harness.cleanup() }
    harness.controller.handleOriginal(makeReceivedSms(order: 1, otp: "482913"))
    let state = try #require(harness.host.state(for: 1))
    state.isHovered = true
    #expect(harness.scheduler.fireNext())
    #expect(harness.controller.entries.isEmpty)
    #expect(harness.client.commands == [.popupClosed(order: 1, reason: .expired)])
    #expect(harness.host.dismissals == [.init(order: 1, animated: true)])

    harness.controller.handleOriginal(makeReceivedSms(order: 2, otp: "123456"))
    let state2 = try #require(harness.host.state(for: 2))
    state2.onDismiss?()
    let commandCount = harness.client.commands.count
    state2.onDismiss?()
    #expect(harness.client.commands.count == commandCount)
    #expect(harness.client.commands.last == .popupClosed(order: 2, reason: .dismissed))

    let reduced = try PopupStackHarness(reduceMotionEnabled: true)
    defer { reduced.cleanup() }
    reduced.controller.handleOriginal(makeReceivedSms(order: 1, otp: "482913"))
    #expect(reduced.host.presentations.last?.animated == false)
    reduced.controller.handleOriginal(makeReceivedSms(order: 2, otp: "123456"))
    #expect(reduced.host.frameUpdates.last?.animated == false)
    reduced.controller.handleUserDismiss(order: 1)
    #expect(reduced.host.dismissals.last?.animated == false)
  }

  @Test("Unreachable durations never schedule expiry and stale arrivals are ignored")
  func unreachableAndStaleArrivals() throws {
    let harness = try PopupStackHarness(duration: "18446744073709551616")
    defer { harness.cleanup() }
    harness.controller.handleOriginal(
      makeReceivedSms(order: 1, displayEpoch: nil))
    harness.controller.handleOriginal(
      makeReceivedSms(order: 2, displayEpoch: 7))
    let inactive = FakePopupSourceHandle(order: 3, isActive: false)
    harness.controller.handleOriginal(
      makeReceivedSms(order: 3, source: inactive))
    #expect(harness.controller.entries.isEmpty)
    #expect(harness.host.presentations.isEmpty)
    #expect(harness.client.commands.isEmpty)
    #expect(harness.client.poppedUndisplayableOrders.isEmpty)

    harness.controller.handleOriginal(makeReceivedSms(order: 4, otp: "482913"))
    #expect(harness.controller.entries.count == 1)
    #expect(harness.scheduler.allScheduledDurations.isEmpty)
  }
}
