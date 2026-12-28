import AppKit
import Foundation

public struct DisplaySafeAreaInsets: Equatable, Hashable, Sendable {
  public let top: CGFloat
  public let left: CGFloat
  public let bottom: CGFloat
  public let right: CGFloat

  public static let zero = DisplaySafeAreaInsets(top: 0, left: 0, bottom: 0, right: 0)

  public init(top: CGFloat, left: CGFloat, bottom: CGFloat, right: CGFloat) {
    self.top = top
    self.left = left
    self.bottom = bottom
    self.right = right
  }

  init(_ insets: NSEdgeInsets) {
    self.init(top: insets.top, left: insets.left, bottom: insets.bottom, right: insets.right)
  }
}

public struct DisplayDescriptor: Equatable, Hashable, Sendable {
  public let displayID: CGDirectDisplayID
  public let frame: CGRect
  public let visibleFrame: CGRect
  public let safeAreaInsets: DisplaySafeAreaInsets

  public init(
    displayID: CGDirectDisplayID,
    frame: CGRect,
    visibleFrame: CGRect,
    safeAreaInsets: DisplaySafeAreaInsets = .zero
  ) {
    self.displayID = displayID
    self.frame = frame
    self.visibleFrame = visibleFrame
    self.safeAreaInsets = safeAreaInsets
  }
}

/// Pure-value active display ordering shared by the Display picker and popup placement.
public struct DisplayTopology: Equatable, Sendable {
  public struct Entry: Equatable, Hashable, Sendable {
    public let number: Int
    public let displayID: CGDirectDisplayID
    public let frame: CGRect
    public let visibleFrame: CGRect
    public let safeAreaInsets: DisplaySafeAreaInsets

    public var isPrimary: Bool {
      number == 1
    }

    /// Menu bar/full-screen notch clearance without double-insetting normal Spaces.
    public var effectiveWorkArea: CGRect {
      let insetFrame = CGRect(
        x: frame.minX + safeAreaInsets.left,
        y: frame.minY + safeAreaInsets.bottom,
        width: max(0, frame.width - safeAreaInsets.left - safeAreaInsets.right),
        height: max(0, frame.height - safeAreaInsets.top - safeAreaInsets.bottom)
      )
      let intersection = visibleFrame.intersection(insetFrame)
      if intersection.isNull || intersection.isEmpty {
        return visibleFrame
      }
      return intersection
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
        visibleFrame: primary.visibleFrame,
        safeAreaInsets: primary.safeAreaInsets
      ))
    for (offset, descriptor) in remaining.enumerated() {
      ordered.append(
        Entry(
          number: offset + 2,
          displayID: descriptor.displayID,
          frame: descriptor.frame,
          visibleFrame: descriptor.visibleFrame,
          safeAreaInsets: descriptor.safeAreaInsets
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
        visibleFrame: screen.visibleFrame,
        safeAreaInsets: DisplaySafeAreaInsets(screen.safeAreaInsets)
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
