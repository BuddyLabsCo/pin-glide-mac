import AppKit
import Foundation
import Testing

@testable import PinGlide

@MainActor
private func makeTestWindow() -> NSWindow {
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 320, height: 200),
    styleMask: [.titled],
    backing: .buffered,
    defer: false
  )
  window.isReleasedWhenClosed = false
  return window
}

@MainActor
private func makeKeyEvent(
  keyCode: UInt16,
  window: NSWindow,
  modifiers: NSEvent.ModifierFlags = []
) -> NSEvent? {
  NSEvent.keyEvent(
    with: .keyDown,
    location: .zero,
    modifierFlags: modifiers,
    timestamp: ProcessInfo.processInfo.systemUptime,
    windowNumber: window.windowNumber,
    context: nil,
    characters: keyCode == 53 ? "\u{1b}" : "a",
    charactersIgnoringModifiers: keyCode == 53 ? "\u{1b}" : "a",
    isARepeat: false,
    keyCode: keyCode
  )
}

@Suite("Devices AppKit key and caret bridges")
@MainActor
struct DevicesKeyBridgeTests {
  @Test("Escape collapse fires only for unmodified Esc in the monitored window")
  func escapeCollapseMatching() throws {
    let window = makeTestWindow()
    let otherWindow = makeTestWindow()
    window.orderFront(nil)
    otherWindow.orderFront(nil)
    defer {
      window.orderOut(nil)
      otherWindow.orderOut(nil)
    }
    let monitor = EscapeKeyMonitorView(frame: .zero)
    window.contentView?.addSubview(monitor)
    var escapes = 0
    monitor.configure(isActive: true, onEscape: { escapes += 1 })

    let escape = try #require(makeKeyEvent(keyCode: 53, window: window))
    #expect(monitor.handle(escape) == nil)
    #expect(escapes == 1)

    let commandEscape = try #require(makeKeyEvent(keyCode: 53, window: window, modifiers: .command))
    #expect(monitor.handle(commandEscape) != nil)
    #expect(escapes == 1)

    let otherEscape = try #require(makeKeyEvent(keyCode: 53, window: otherWindow))
    #expect(monitor.handle(otherEscape) != nil)
    #expect(escapes == 1)

    let regularKey = try #require(makeKeyEvent(keyCode: 0, window: window))
    #expect(monitor.handle(regularKey) != nil)
    #expect(escapes == 1)
    monitor.stop()
  }

  @Test("Escape passes through while the field editor has marked text")
  func escapePassesThroughMarkedText() throws {
    let window = makeTestWindow()
    window.orderFront(nil)
    defer { window.orderOut(nil) }
    let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 120, height: 40))
    window.contentView?.addSubview(textView)
    #expect(window.makeFirstResponder(textView))
    textView.setMarkedText(
      "に",
      selectedRange: NSRange(location: 1, length: 0),
      replacementRange: NSRange(location: NSNotFound, length: 0)
    )
    #expect(textView.hasMarkedText())
    let monitor = EscapeKeyMonitorView(frame: .zero)
    window.contentView?.addSubview(monitor)
    var escapes = 0
    monitor.configure(isActive: true, onEscape: { escapes += 1 })

    let escape = try #require(makeKeyEvent(keyCode: 53, window: window))
    #expect(monitor.handle(escape) != nil)
    #expect(escapes == 0)
    monitor.stop()
  }

  @Test("Escape monitor installs only while attached and active")
  func monitorLifecycle() {
    let monitor = EscapeKeyMonitorView(frame: .zero)
    monitor.configure(isActive: true, onEscape: {})
    #expect(!monitor.isMonitoring)
    let window = makeTestWindow()
    defer { window.close() }
    window.contentView?.addSubview(monitor)
    #expect(monitor.isMonitoring)
    monitor.configure(isActive: false, onEscape: {})
    #expect(!monitor.isMonitoring)
    monitor.configure(isActive: true, onEscape: {})
    #expect(monitor.isMonitoring)
    monitor.removeFromSuperview()
    #expect(!monitor.isMonitoring)
  }

  @Test("Cancelling caret bridge clears pending request and observers")
  func caretCancellationClearsObservers() {
    let view = WindowCaretToEndView(frame: .zero)
    view.requestCaretToEnd(1)
    #expect(view.hasPendingRequest)
    #expect(view.activeObserverCount > 0)
    view.cancel()
    #expect(!view.hasPendingRequest)
    #expect(view.activeObserverCount == 0)

    view.requestCaretToEnd(2)
    #expect(view.hasPendingRequest)
    #expect(view.activeObserverCount > 0)
    view.cancel()
    #expect(!view.hasPendingRequest)
    #expect(view.activeObserverCount == 0)
  }
}

private final class FlippedTestView: NSView {
  override var isFlipped: Bool { true }
}

@MainActor
private struct ScrollRevealFixture {
  let window: NSWindow
  let scrollView: NSScrollView
  let row: DeviceRowRevealView
}

@MainActor
private func makeScrollRevealFixture() -> ScrollRevealFixture {
  let window = makeTestWindow()
  let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
  scrollView.hasVerticalScroller = true
  window.contentView?.addSubview(scrollView)
  let documentView = FlippedTestView(frame: NSRect(x: 0, y: 0, width: 300, height: 400))
  scrollView.documentView = documentView
  let row = DeviceRowRevealView(frame: NSRect(x: 0, y: 280, width: 300, height: 80))
  documentView.addSubview(row)
  window.contentView?.layoutSubtreeIfNeeded()
  scrollView.layoutSubtreeIfNeeded()
  documentView.layoutSubtreeIfNeeded()
  return ScrollRevealFixture(window: window, scrollView: scrollView, row: row)
}

@Suite("Devices AppKit scroll reveal bridge")
@MainActor
struct DevicesRevealBridgeTests {
  @Test("Reduce Motion reveal scrolls instantly to the clipped row")
  func reduceMotionRevealScrollsInstantly() async {
    let fixture = makeScrollRevealFixture()
    defer { fixture.window.close() }
    fixture.row.update(token: 1, reduceMotion: true)
    try? await Task.sleep(for: .milliseconds(150))
    #expect(abs(fixture.scrollView.contentView.bounds.origin.y - 266) < 1)
  }

  @Test("Reduce Motion reveal follows a row that grows after the reveal token")
  func reduceMotionRevealFollowsGrowth() async {
    let fixture = makeScrollRevealFixture()
    defer { fixture.window.close() }
    fixture.row.frame = NSRect(x: 0, y: 280, width: 300, height: 40)
    fixture.row.update(token: 1, reduceMotion: true)
    try? await Task.sleep(for: .milliseconds(25))
    fixture.row.frame = NSRect(x: 0, y: 280, width: 300, height: 80)
    try? await Task.sleep(for: .milliseconds(120))
    #expect(abs(fixture.scrollView.contentView.bounds.origin.y - 266) < 1)
  }

  @Test("Animated reveal scrolls smoothly to the clipped row")
  func animatedRevealScrolls() async {
    let fixture = makeScrollRevealFixture()
    defer { fixture.window.close() }
    fixture.row.update(token: 1, reduceMotion: false)
    try? await Task.sleep(for: .milliseconds(150))
    let midOrigin = fixture.scrollView.contentView.bounds.origin.y
    #expect(midOrigin < 266)
    try? await Task.sleep(for: .milliseconds(700))
    #expect(abs(fixture.scrollView.contentView.bounds.origin.y - 266) < 1)
  }

  @Test("Collapsing a row cancels pending reveal scrolls")
  func collapseCancelsPendingReveal() async {
    let fixture = makeScrollRevealFixture()
    defer { fixture.window.close() }
    fixture.row.update(token: 1, reduceMotion: false)
    fixture.row.update(token: nil, reduceMotion: false)
    try? await Task.sleep(for: .milliseconds(400))
    #expect(fixture.scrollView.contentView.bounds.origin.y == 0)
  }
}
