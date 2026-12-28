import AppKit
import Testing

@testable import PinGlide

@Suite("Popup body scroll view")
@MainActor
struct PopupBodyScrollTests {
  @Test("Long SMS bodies scroll internally while preserving the scroll offset on update")
  func scrollAndOffsetPreservation() throws {
    let container = PopupBodyScrollContainer(onTap: {})
    let longBody = String(repeating: "Verbatim SMS body paragraph.\n", count: 20)
    container.configure(text: longBody, width: 340, height: 128)
    let contentView = container.contentView
    let maxOffset = try #require(container.documentView?.frame.height)
    #expect(maxOffset > 128)
    contentView.scroll(to: CGPoint(x: 0, y: 60))
    container.reflectScrolledClipView(contentView)
    #expect(contentView.bounds.origin.y == 60)

    container.configure(text: longBody, width: 340, height: 128)
    #expect(contentView.bounds.origin.y == 60)
    container.configure(text: longBody, width: 340, height: 140)
    #expect(contentView.bounds.origin.y == 60)
  }

  @Test("Body text view accepts first mouse clicks and forwards taps")
  func tapForwarding() throws {
    let textView = PopupBodyTextView()
    var taps = 0
    textView.onTap = { taps += 1 }
    #expect(textView.acceptsFirstMouse(for: nil))
    let event = try #require(
      NSEvent.mouseEvent(
        with: .leftMouseDown,
        location: NSPoint(x: 4, y: 4),
        modifierFlags: [],
        timestamp: 0,
        windowNumber: 0,
        context: nil,
        eventNumber: 0,
        clickCount: 1,
        pressure: 1
      ))
    textView.mouseDown(with: event)
    #expect(taps == 1)
  }
}
