import AppKit
import Foundation
import Testing

@testable import PinGlide

@Suite("Display overlays and floating picker")
@MainActor
struct DisplayPickerAndOverlayTests {
  private let anchor = CGRect(x: 300, y: 300, width: 176, height: 28)
  private let visibleFrame = CGRect(x: 0, y: 0, width: 1_440, height: 900)

  @Test("Overlay panels are click-through status-bar badges 48 pt from visibleFrame origin")
  func overlayPanels() {
    let topology = makeTestTopology(count: 2)
    var presented: [NSPanel] = []
    var dismissed: [NSPanel] = []
    let controller = DisplayOverlayController(
      presentPanel: { presented.append($0) },
      dismissPanel: { dismissed.append($0) }
    )

    controller.show(displays: topology.displays)

    #expect(controller.presentedPanels.count == 2)
    #expect(presented.count == 2)
    for (index, entry) in topology.displays.enumerated() {
      let panel = controller.presentedPanels[index]
      #expect(panel.ignoresMouseEvents)
      #expect(panel.level == .statusBar)
      #expect(!panel.isOpaque)
      #expect(panel.backgroundColor == NSColor.clear)
      #expect(!panel.hidesOnDeactivate)
      #expect(panel.styleMask.contains(.nonactivatingPanel))
      #expect(!panel.styleMask.contains(.titled))
      #expect(
        panel.collectionBehavior.isSuperset(of: [
          .canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle,
        ]))
      #expect(panel.frame == DisplayOverlayGeometry.panelFrame(for: entry))
      let glyphOrigin = DisplayOverlayGeometry.glyphOrigin(for: entry)
      #expect(
        glyphOrigin
          == CGPoint(
            x: entry.visibleFrame.minX + 48,
            y: entry.visibleFrame.minY + 48
          ))
      let badge = panel.contentView as? DisplayNumberBadgeView
      #expect(badge?.number == entry.number)
    }

    controller.dismissAll()
    #expect(controller.presentedPanels.isEmpty)
    #expect(controller.activeOverlayCount == 0)
    #expect(dismissed.count == 2)
    controller.dismissAll()
    #expect(dismissed.count == 2)

    controller.show(displays: Array(topology.displays.prefix(1)))
    #expect(controller.activeOverlayCount == 1)
    controller.show(displays: topology.displays)
    #expect(controller.presentedPanels.count == 2)
    #expect(dismissed.count == 3)
    controller.dismissAll()
    #expect(dismissed.count == 5)
  }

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
      anchorRect: anchor,
      screenVisibleFrame: visibleFrame,
      options: options,
      selectedDisplay: 2,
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
      anchorRect: anchor,
      screenVisibleFrame: visibleFrame,
      options: [
        DisplayPickerOption(number: 1, label: "Display 1"),
        DisplayPickerOption(number: 2, label: "Display 2"),
      ],
      selectedDisplay: 1,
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
      anchorRect: anchor,
      screenVisibleFrame: visibleFrame,
      options: [DisplayPickerOption(number: 1, label: "Display 1")],
      selectedDisplay: 1,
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
}
