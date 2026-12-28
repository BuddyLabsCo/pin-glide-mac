import AppKit
import Foundation
import Testing

@testable import PinGlide

@Suite("Display identification overlays")
@MainActor
struct DisplayOverlayTests {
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

  @Test("Multi-digit overlays size the panel from glyph bounds without moving the glyph origin")
  func multiDigitOverlayGeometry() throws {
    let topology = makeTestTopology(count: 12)
    let single = try #require(topology.display(number: 1))
    let multi = try #require(topology.display(number: 12))
    let singleFrame = DisplayOverlayGeometry.panelFrame(for: single)
    let multiFrame = DisplayOverlayGeometry.panelFrame(for: multi)
    let multiGlyph = DisplayOverlayGeometry.glyphBounds(for: 12)

    #expect(multiFrame.width > singleFrame.width)
    #expect(multiFrame.width == ceil(multiGlyph.width) + DisplayOverlayGeometry.shadowInset * 2)
    #expect(multiFrame.height == ceil(multiGlyph.height) + DisplayOverlayGeometry.shadowInset * 2)
    let expectedOrigin = DisplayOverlayGeometry.glyphOrigin(for: multi)
    #expect(
      multiFrame.origin
        == CGPoint(
          x: expectedOrigin.x - DisplayOverlayGeometry.shadowInset,
          y: expectedOrigin.y - DisplayOverlayGeometry.shadowInset
        ))
    #expect(
      expectedOrigin
        == CGPoint(
          x: multi.visibleFrame.minX + 48,
          y: multi.visibleFrame.minY + 48
        ))
  }
}
