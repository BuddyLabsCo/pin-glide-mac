import AppKit
import Foundation
import Testing

@testable import PinGlide

@Suite("Floating display picker")
@MainActor
struct DisplayPickerTests {
  private let anchor = CGRect(x: 300, y: 300, width: 176, height: 28)
  private let visibleFrame = CGRect(x: 0, y: 0, width: 1_440, height: 900)

  @Test("Floating picker caps at three visible rows and flips or clamps on screen")
  func pickerLayout() {
    let four = DisplayPickerLayout.compute(
      anchorRect: anchor, visibleFrame: visibleFrame, optionCount: 4)
    #expect(four.visibleRowCount == 3)
    #expect(four.viewportHeight == 100)
    #expect(four.frame == CGRect(x: 300, y: 188, width: 204, height: 108))

    let two = DisplayPickerLayout.compute(
      anchorRect: anchor, visibleFrame: visibleFrame, optionCount: 2)
    #expect(two.visibleRowCount == 2)
    #expect(two.viewportHeight == 66)
    #expect(two.frame == CGRect(x: 300, y: 222, width: 204, height: 74))

    let ten = DisplayPickerLayout.compute(
      anchorRect: anchor, visibleFrame: visibleFrame, optionCount: 10)
    #expect(ten.visibleRowCount == 3)
    #expect(ten.viewportHeight == 100)

    let lowAnchor = CGRect(x: 300, y: 40, width: 176, height: 28)
    let flipped = DisplayPickerLayout.compute(
      anchorRect: lowAnchor, visibleFrame: visibleFrame, optionCount: 4)
    #expect(flipped.frame.origin.y == 72)

    let rightAnchor = CGRect(x: 1_350, y: 300, width: 176, height: 28)
    let clamped = DisplayPickerLayout.compute(
      anchorRect: rightAnchor, visibleFrame: visibleFrame, optionCount: 4)
    #expect(clamped.frame.origin.x == 1_236)

    let wideAnchor = CGRect(x: 300, y: 300, width: 260, height: 28)
    let wide = DisplayPickerLayout.compute(
      anchorRect: wideAnchor, visibleFrame: visibleFrame, optionCount: 4)
    #expect(wide.frame.width == 260)

    let noScreen = DisplayPickerLayout.compute(
      anchorRect: rightAnchor, visibleFrame: nil, optionCount: 4)
    #expect(noScreen.frame.origin.x == 1_350)
    #expect(noScreen.frame.origin.y == 188)

    let tinyVisible = CGRect(x: 0, y: 0, width: 400, height: 100)
    let tinyAnchor = CGRect(x: 50, y: 50, width: 176, height: 28)
    let clampedVertical = DisplayPickerLayout.compute(
      anchorRect: tinyAnchor, visibleFrame: tinyVisible, optionCount: 4)
    #expect(clampedVertical.frame.origin.y == 0)
  }

  @Test("Scroll target only set when options exceed three visible rows")
  func scrollTarget() {
    let options = (1...4).map {
      DisplayPickerOption(number: Int32($0), label: "Display \($0)")
    }
    #expect(DisplayPickerLayout.scrollTarget(options: options, selectedDisplay: 4) == 4)
    #expect(DisplayPickerLayout.scrollTarget(options: options, selectedDisplay: 2) == 2)
    #expect(DisplayPickerLayout.scrollTarget(options: options, selectedDisplay: 5) == nil)
    #expect(
      DisplayPickerLayout.scrollTarget(
        options: Array(options.prefix(3)), selectedDisplay: 2) == nil)
  }

  @Test("Picker panel is unclipped nonactivating and removes monitors on dismiss")
  func pickerPanelLifecycle() throws {
    var presented: [NSPanel] = []
    var hidden: [NSPanel] = []
    var dismissCalls = 0
    let controller = DisplayPickerPanelController(
      presentPanel: { presented.append($0) },
      hidePanel: { hidden.append($0) }
    )
    let options = (1...4).map {
      DisplayPickerOption(number: Int32($0), label: "Display \($0)")
    }

    controller.present(
      DisplayPickerRequest(
        anchorRect: anchor,
        screenVisibleFrame: visibleFrame,
        options: options,
        selectedDisplay: 2
      ),
      onSelect: { _ in },
      onDismiss: { dismissCalls += 1 }
    )

    #expect(controller.isPresented)
    #expect(presented.count == 1)
    let panel = try #require(controller.panel)
    let expected = DisplayPickerLayout.compute(
      anchorRect: anchor, visibleFrame: visibleFrame, optionCount: 4
    ).frame
    #expect(panel.frame == expected)
    #expect(panel.level == .popUpMenu)
    #expect(panel.styleMask.contains(.nonactivatingPanel))
    #expect(!panel.ignoresMouseEvents)
    #expect(panel.hidesOnDeactivate == false)
    #expect(controller.hasActiveEventMonitors)

    controller.dismiss()
    #expect(!controller.isPresented)
    #expect(controller.panel == nil)
    #expect(hidden.count == 1)
    #expect(!controller.hasActiveEventMonitors)
    #expect(dismissCalls == 1)

    controller.dismiss()
    #expect(dismissCalls == 1)
  }

  @Test("Picker selection dismisses before reporting the chosen display")
  func pickerSelection() {
    var events: [String] = []
    let controller = DisplayPickerPanelController(
      installsEventMonitors: false,
      presentPanel: { _ in },
      hidePanel: { _ in }
    )

    controller.present(
      DisplayPickerRequest(
        anchorRect: anchor,
        screenVisibleFrame: visibleFrame,
        options: [
          DisplayPickerOption(number: 1, label: "Display 1"),
          DisplayPickerOption(number: 2, label: "Display 2"),
        ],
        selectedDisplay: 1
      ),
      onSelect: { events.append("select:\($0)") },
      onDismiss: { events.append("dismiss") }
    )
    controller.selectOption(2)

    #expect(events == ["dismiss", "select:2"])
    #expect(!controller.isPresented)
  }

  @Test("Escape dismisses the picker while other keys pass through")
  func escapeDismissesPicker() throws {
    var dismissCalls = 0
    let controller = DisplayPickerPanelController(
      installsEventMonitors: false,
      presentPanel: { _ in },
      hidePanel: { _ in }
    )
    controller.present(
      DisplayPickerRequest(
        anchorRect: anchor,
        screenVisibleFrame: visibleFrame,
        options: [DisplayPickerOption(number: 1, label: "Display 1")],
        selectedDisplay: 1
      ),
      onSelect: { _ in },
      onDismiss: { dismissCalls += 1 }
    )

    let otherKey = try #require(
      NSEvent.keyEvent(
        with: .keyDown,
        location: .zero,
        modifierFlags: [],
        timestamp: 0,
        windowNumber: 0,
        context: nil,
        characters: "a",
        charactersIgnoringModifiers: "a",
        isARepeat: false,
        keyCode: 0
      ))
    #expect(controller.handleLocalEvent(otherKey) === otherKey)
    #expect(controller.isPresented)

    let escape = try #require(
      NSEvent.keyEvent(
        with: .keyDown,
        location: .zero,
        modifierFlags: [],
        timestamp: 0,
        windowNumber: 0,
        context: nil,
        characters: "\u{1b}",
        charactersIgnoringModifiers: "\u{1b}",
        isARepeat: false,
        keyCode: 53
      ))
    #expect(controller.handleLocalEvent(escape) == nil)
    #expect(!controller.isPresented)
    #expect(dismissCalls == 1)
  }

  @Test("Local mouse events pass inside clicks, consume anchor clicks, and dismiss outside")
  func localMouseEvents() throws {
    var dismissCalls = 0
    let host = NSWindow(
      contentRect: NSRect(x: 300, y: 300, width: 300, height: 300),
      styleMask: [.titled, .closable],
      backing: .buffered,
      defer: false
    )
    host.isReleasedWhenClosed = false
    defer { host.close() }
    host.setFrame(NSRect(x: 300, y: 300, width: 300, height: 300), display: false)
    let anchorRect = host.convertToScreen(NSRect(x: 0, y: 0, width: 176, height: 28))
    let controller = DisplayPickerPanelController(
      installsEventMonitors: false,
      presentPanel: { _ in },
      hidePanel: { _ in }
    )
    defer { controller.dismiss() }
    controller.present(
      DisplayPickerRequest(
        anchorRect: anchorRect,
        screenVisibleFrame: visibleFrame,
        options: [DisplayPickerOption(number: 1, label: "Display 1")],
        selectedDisplay: 1
      ),
      onSelect: { _ in },
      onDismiss: { dismissCalls += 1 }
    )
    let panel = try #require(controller.panel)

    func mouseEvent(window: NSWindow, location: NSPoint) throws -> NSEvent {
      try #require(
        NSEvent.mouseEvent(
          with: .leftMouseDown,
          location: location,
          modifierFlags: [],
          timestamp: 0,
          windowNumber: window.windowNumber,
          context: nil,
          eventNumber: 0,
          clickCount: 1,
          pressure: 1
        ))
    }

    let inside = try mouseEvent(window: panel, location: NSPoint(x: 20, y: 20))
    #expect(inside.window === panel)
    #expect(controller.handleLocalEvent(inside) === inside)
    #expect(controller.isPresented)

    let onAnchor = try mouseEvent(window: host, location: NSPoint(x: 10, y: 10))
    #expect(controller.handleLocalEvent(onAnchor) == nil)
    #expect(!controller.isPresented)
    #expect(dismissCalls == 1)

    controller.present(
      DisplayPickerRequest(
        anchorRect: anchorRect,
        screenVisibleFrame: visibleFrame,
        options: [DisplayPickerOption(number: 1, label: "Display 1")],
        selectedDisplay: 1
      ),
      onSelect: { _ in },
      onDismiss: { dismissCalls += 1 }
    )
    let outside = try mouseEvent(window: host, location: NSPoint(x: 10, y: 150))
    #expect(controller.handleLocalEvent(outside) === outside)
    #expect(!controller.isPresented)
    #expect(dismissCalls == 2)
  }
}
