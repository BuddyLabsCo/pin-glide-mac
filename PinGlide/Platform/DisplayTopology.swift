import AppKit
import Foundation

public struct DisplayDescriptor: Equatable, Hashable, Sendable {
  public let displayID: CGDirectDisplayID
  public let frame: CGRect
  public let visibleFrame: CGRect

  public init(displayID: CGDirectDisplayID, frame: CGRect, visibleFrame: CGRect) {
    self.displayID = displayID
    self.frame = frame
    self.visibleFrame = visibleFrame
  }
}

/// Pure-value active display ordering shared by the Display picker and popup placement.
public struct DisplayTopology: Equatable, Sendable {
  public struct Entry: Equatable, Hashable, Sendable {
    public let number: Int
    public let displayID: CGDirectDisplayID
    public let frame: CGRect
    public let visibleFrame: CGRect

    public var isPrimary: Bool {
      number == 1
    }
  }

  public let displays: [Entry]

  public init(descriptors: [DisplayDescriptor]) {
    var unique: [DisplayDescriptor] = []
    var frameIndex: [FrameKey: Int] = [:]
    for descriptor in descriptors {
      let key = FrameKey(frame: descriptor.frame)
      if let index = frameIndex[key] {
        if descriptor.displayID < unique[index].displayID {
          unique[index] = descriptor
        }
      } else {
        frameIndex[key] = unique.count
        unique.append(descriptor)
      }
    }
    guard !unique.isEmpty else {
      displays = []
      return
    }
    let primaryIndex = unique.firstIndex { $0.frame.origin == .zero } ?? 0
    let primary = unique[primaryIndex]
    let remaining = unique.enumerated()
      .filter { $0.offset != primaryIndex }
      .map { $0.element }
      .sorted { lhs, rhs in
        if lhs.frame.minX != rhs.frame.minX {
          return lhs.frame.minX < rhs.frame.minX
        }
        if lhs.frame.maxY != rhs.frame.maxY {
          return lhs.frame.maxY > rhs.frame.maxY
        }
        return lhs.displayID < rhs.displayID
      }
    var ordered: [Entry] = []
    ordered.append(
      Entry(
        number: 1,
        displayID: primary.displayID,
        frame: primary.frame,
        visibleFrame: primary.visibleFrame
      ))
    for (offset, descriptor) in remaining.enumerated() {
      ordered.append(
        Entry(
          number: offset + 2,
          displayID: descriptor.displayID,
          frame: descriptor.frame,
          visibleFrame: descriptor.visibleFrame
        ))
    }
    displays = ordered
  }

  public init(screens: [NSScreen]) {
    let descriptors = screens.map { screen in
      let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
      return DisplayDescriptor(
        displayID: number?.uint32Value ?? 0,
        frame: screen.frame,
        visibleFrame: screen.visibleFrame
      )
    }
    self.init(descriptors: descriptors)
  }

  public static func current() -> DisplayTopology {
    DisplayTopology(screens: NSScreen.screens)
  }

  public var activeCount: Int {
    displays.count
  }

  public func display(number: Int) -> Entry? {
    displays.first { $0.number == number }
  }

  public func isAvailable(_ number: Int) -> Bool {
    display(number: number) != nil
  }
}

private struct FrameKey: Hashable {
  let x: CGFloat
  let y: CGFloat
  let width: CGFloat
  let height: CGFloat

  init(frame: CGRect) {
    x = frame.origin.x
    y = frame.origin.y
    width = frame.size.width
    height = frame.size.height
  }
}
