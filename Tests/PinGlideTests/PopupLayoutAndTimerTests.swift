import AppKit
import Foundation
import Testing

@testable import PinGlide

@Suite("Popup layout, display work area, and expiry scheduling")
@MainActor
struct PopupLayoutAndTimerTests {
  @Test("Effective work area clears full-screen notches without double-insetting normal Spaces")
  func safeAreaWorkArea() {
    let frame = CGRect(x: 0, y: 0, width: 1_440, height: 900)
    let normalDescriptor = DisplayDescriptor(
      displayID: 1,
      frame: frame,
      visibleFrame: CGRect(x: 0, y: 0, width: 1_440, height: 875),
      safeAreaInsets: DisplaySafeAreaInsets(top: 25, left: 0, bottom: 0, right: 0)
    )
    let normal = DisplayTopology(descriptors: [normalDescriptor])
    #expect(
      normal.display(number: 1)?.effectiveWorkArea
        == CGRect(
          x: 0, y: 0, width: 1_440, height: 875))

    let fullScreenDescriptor = DisplayDescriptor(
      displayID: 1,
      frame: frame,
      visibleFrame: frame,
      safeAreaInsets: DisplaySafeAreaInsets(top: 38, left: 0, bottom: 0, right: 0)
    )
    let fullScreen = DisplayTopology(descriptors: [fullScreenDescriptor])
    #expect(
      fullScreen.display(number: 1)?.effectiveWorkArea
        == CGRect(
          x: 0, y: 0, width: 1_440, height: 862))
  }

  @Test("Saved display resolves live, falls back to Display 1, and returns nil when empty")
  func displayTargetResolution() {
    let topology = makeTestTopology(count: 2)
    #expect(PopupDisplayTarget.resolve(savedDisplay: 2, topology: topology)?.number == 2)
    #expect(PopupDisplayTarget.resolve(savedDisplay: 9, topology: topology)?.number == 1)
    #expect(
      PopupDisplayTarget.resolve(savedDisplay: 1, topology: DisplayTopology(descriptors: []))
        == nil)
  }

  @Test("Stack anchors top-right, orders newest on top, and gaps downward by 14 pt")
  func stackAnchoringAndStacking() {
    let workArea = CGRect(x: 0, y: 25, width: 1_440, height: 850)
    let layout = PopupStackLayout.compute(
      workArea: workArea,
      items: [
        PopupStackItem(order: 2, height: 160),
        PopupStackItem(order: 1, height: 120),
      ]
    )
    #expect(layout.evictedOrders.isEmpty)
    guard let top = layout.frames[2], let lower = layout.frames[1] else {
      Issue.record("expected frames for both popups")
      return
    }
    #expect(top.maxX == 1_424)
    #expect(top.width == 376)
    #expect(top.maxY == 861)
    #expect(top.height == 160)
    #expect(lower.maxY == top.minY - 14)
    #expect(lower.height == 120)
    #expect(lower.minX == top.minX)
  }

  @Test("Work-area overflow evicts oldest bottom items and clamps the surviving card")
  func overflowEvictionAndClamp() {
    let workArea = CGRect(x: 0, y: 0, width: 1_440, height: 350)
    let items = (1...5).map { PopupStackItem(order: UInt64($0), height: 95) }
    let layout = PopupStackLayout.compute(workArea: workArea, items: items)
    #expect(layout.evictedOrders == [5, 4])
    #expect(layout.frames.keys.sorted() == [1, 2, 3])
    #expect(layout.frames[1]?.maxY == 336)
    #expect(layout.frames[3]?.maxY == 118)

    let single = PopupStackLayout.compute(
      workArea: workArea,
      items: [PopupStackItem(order: 1, height: 1_000)]
    )
    #expect(single.evictedOrders.isEmpty)
    #expect(single.frames[1]?.height == 322)
    #expect(single.frames[1]?.minY == 14)
  }

  @Test("Panel frame leaves room for the hover close button without overlapping neighbors")
  func panelFrameOverhang() {
    let top = CGRect(x: 1_048, y: 701, width: 376, height: 160)
    let lower = CGRect(x: 1_048, y: 567, width: 376, height: 120)
    let topPanel = PopupStackLayout.panelFrame(for: top)
    let lowerPanel = PopupStackLayout.panelFrame(for: lower)
    #expect(topPanel == CGRect(x: 1_041, y: 701, width: 383, height: 167))
    #expect(lowerPanel.maxY < topPanel.minY)
  }

  @Test("Card height stays under 248 pt, caps long bodies, and OTP grows by a constant 47 pt")
  func cardHeightCaps() {
    let shortBody = "Test SMS verification code: 482913."
    let shortWithOtp = PopupCardHeightCalculator.height(
      for: shortBody, hasOtp: true, availableHeight: 822)
    let shortWithoutOtp = PopupCardHeightCalculator.height(
      for: shortBody, hasOtp: false, availableHeight: 822)
    #expect(shortWithOtp - shortWithoutOtp == 47)
    #expect(shortWithOtp <= 248)

    let longBody = String(repeating: "Long SMS paragraph with verbatim content.\n", count: 30)
    let longWithOtp = PopupCardHeightCalculator.height(
      for: longBody, hasOtp: true, availableHeight: 822)
    #expect(longWithOtp == 248)
    #expect(
      PopupCardHeightCalculator.heights(
        for: longBody, hasOtp: true, availableHeight: 822
      ).body
        == PopupLayoutMetrics.maxBodyHeight)
    #expect(
      PopupCardHeightCalculator.height(
        for: longBody, hasOtp: true, availableHeight: 150) <= 150)
  }

  @Test("Body typography enforces the 1.48 line height and shares one attributed builder")
  func bodyTypography() throws {
    let attributed = PopupCardHeightCalculator.attributedBody("line one\nline two")
    let paragraph = try #require(
      attributed.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
    #expect(paragraph.minimumLineHeight == PopupLayoutMetrics.bodyLineHeight)
    #expect(paragraph.maximumLineHeight == PopupLayoutMetrics.bodyLineHeight)
    #expect(PopupLayoutMetrics.bodyLineHeight == 19.24)
    let twoLines = PopupCardHeightCalculator.bodyHeight(for: "line one\nline two")
    #expect(twoLines >= 38 && twoLines <= 40)
  }

  @Test("Arbitrary-precision duration parsing distinguishes reachable and unreachable values")
  func durationParsing() {
    #expect(PopupExpiryDuration.parse("30") == .seconds(30))
    #expect(PopupExpiryDuration.parse(" 45 ") == .seconds(45))
    #expect(PopupExpiryDuration.parse("\(UInt64.max)") == .seconds(UInt64.max))
    #expect(PopupExpiryDuration.parse("18446744073709551616") == .unreachable)
    #expect(PopupExpiryDuration.parse("0") == .seconds(30))
    #expect(PopupExpiryDuration.parse("abc") == .seconds(30))
    #expect(ContinuousPopupExpiryScheduler.maxChunkSeconds == 30 * 24 * 60 * 60)
  }

  private func awaitExpiry(
    scheduler: ContinuousPopupExpiryScheduler,
    duration: PopupExpiryDuration
  ) async -> Bool {
    await withCheckedContinuation { continuation in
      let token = scheduler.schedule(duration: duration) {
        continuation.resume(returning: true)
      }
      if token == nil {
        continuation.resume(returning: false)
      }
    }
  }

  @Test("Expiry sleeps in at most 30-day ContinuousClock chunks and expires on completion")
  func boundedChunks() async {
    let clock = FakePopupClock()
    let scheduler = ContinuousPopupExpiryScheduler(clock: clock)
    let twoMonths = UInt64(60 * 24 * 60 * 60)
    let expired = await awaitExpiry(scheduler: scheduler, duration: .seconds(twoMonths))
    #expect(expired)
    #expect(
      clock.sleeps == [
        .seconds(Int64(30 * 24 * 60 * 60)),
        .seconds(Int64(30 * 24 * 60 * 60)),
      ])
  }

  @Test("Sleep overshoot is deducted from monotonic elapsed time and unreachable never fires")
  func overshootAndUnreachable() async {
    let clock = FakePopupClock(overshoot: .seconds(24 * 60 * 60))
    let scheduler = ContinuousPopupExpiryScheduler(clock: clock)
    let thirtyOneDays = UInt64(31 * 24 * 60 * 60)
    let expired = await awaitExpiry(scheduler: scheduler, duration: .seconds(thirtyOneDays))
    #expect(expired)
    #expect(clock.sleeps == [.seconds(Int64(30 * 24 * 60 * 60))])

    #expect(scheduler.schedule(duration: .unreachable) {} == nil)
    #expect(
      ContinuousPopupExpiryScheduler.elapsedSecondsCeil(.seconds(30) + .milliseconds(1)) == 31)
  }
}
