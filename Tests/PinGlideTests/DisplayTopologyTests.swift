import AppKit
import Foundation
import Testing

@testable import PinGlide

private func descriptor(
  id: CGDirectDisplayID,
  x: CGFloat,
  y: CGFloat,
  width: CGFloat = 1_440,
  height: CGFloat = 900,
  visibleFrame: CGRect? = nil
) -> DisplayDescriptor {
  let frame = CGRect(x: x, y: y, width: width, height: height)
  return DisplayDescriptor(
    displayID: id,
    frame: frame,
    visibleFrame: visibleFrame ?? frame
  )
}

@Suite("DisplayTopology")
struct DisplayTopologyTests {
  @Test("Assigns Display 1 to origin-zero and sorts remaining by minX, -maxY, displayID")
  func ordering() {
    let topology = DisplayTopology(descriptors: [
      descriptor(id: 9, x: 1_440, y: 0),
      descriptor(id: 5, x: 1_440, y: 200, height: 1_080),
      descriptor(id: 7, x: 0, y: 0),
      descriptor(id: 3, x: -1_920, y: -100, width: 1_920, height: 1_080),
      descriptor(id: 4, x: 1_440, y: 100, height: 800),
    ])
    #expect(topology.activeCount == 5)
    #expect(topology.displays.map(\.number) == [1, 2, 3, 4, 5])
    #expect(topology.displays.map(\.displayID) == [7, 3, 5, 4, 9])
    #expect(topology.displays[0].isPrimary)
    #expect(!topology.displays[1].isPrimary)
    #expect(topology.display(number: 1)?.displayID == 7)
  }

  @Test("Falls back to the first descriptor when no frame starts at zero")
  func fallbackPrimary() {
    let topology = DisplayTopology(descriptors: [
      descriptor(id: 8, x: 100, y: 0, width: 1_000, height: 800),
      descriptor(id: 2, x: -500, y: 0, width: 1_000, height: 800),
    ])
    #expect(topology.displays.map(\.displayID) == [8, 2])
    #expect(topology.displays.map(\.number) == [1, 2])
    #expect(topology.display(number: 1)?.frame.origin == CGPoint(x: 100, y: 0))
  }

  @Test("Deduplicates mirrored screens sharing a frame keeping the lowest display ID")
  func mirroredDeduplication() {
    let visible = CGRect(x: 0, y: 0, width: 1_440, height: 875)
    let topology = DisplayTopology(descriptors: [
      descriptor(id: 10, x: 0, y: 0, visibleFrame: visible),
      descriptor(id: 4, x: 0, y: 0, visibleFrame: visible),
      descriptor(id: 20, x: 1_440, y: 0, width: 1_920, height: 1_080),
    ])
    #expect(topology.activeCount == 2)
    #expect(topology.displays.map(\.displayID) == [4, 20])
    #expect(topology.displays[0].visibleFrame == visible)
    #expect(topology.isAvailable(2))
    #expect(!topology.isAvailable(3))
    #expect(topology.display(number: 0) == nil)
  }

  @Test("Deduplicates mirrored non-primary frames without changing remaining order")
  func mirroredNonPrimaryDeduplication() {
    let topology = DisplayTopology(descriptors: [
      descriptor(id: 1, x: 0, y: 0),
      descriptor(id: 30, x: 1_440, y: 0, width: 1_920, height: 1_080),
      descriptor(id: 12, x: 1_440, y: 0, width: 1_920, height: 1_080),
    ])
    #expect(topology.activeCount == 2)
    #expect(topology.displays.map(\.displayID) == [1, 12])
    #expect(topology.displays.map(\.number) == [1, 2])
  }

  @Test("Empty descriptor lists yield an empty topology")
  func emptyTopology() {
    let topology = DisplayTopology(descriptors: [])
    #expect(topology.displays.isEmpty)
    #expect(topology.activeCount == 0)
    #expect(!topology.isAvailable(1))
  }

  @Test("NSScreen bridge maps screen numbers, frames, and visible frames")
  func screenBridge() {
    let screens = NSScreen.screens
    let topology = DisplayTopology(screens: screens)
    #expect(topology.activeCount <= screens.count)
    guard let screen = screens.first else { return }
    let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
    let entry = topology.displays.first { $0.displayID == number?.uint32Value }
    #expect(entry?.frame == screen.frame)
    #expect(entry?.visibleFrame == screen.visibleFrame)
  }
}
