import AppKit
import Foundation

/// Variant B (`Liquid Glass Floating`) geometry, motion, and card-height constants.
public enum PopupLayoutMetrics {
  public static let cardWidth: CGFloat = 376
  public static let topEdgeInset: CGFloat = 14
  public static let rightEdgeInset: CGFloat = 16
  public static let bottomEdgeInset: CGFloat = 14
  public static let stackGap: CGFloat = 14
  public static let maxVisiblePopups = 5
  public static let maxCardHeight: CGFloat = 248
  public static let closeButtonSize: CGFloat = 22
  public static let closeButtonOverhang: CGFloat = 7

  public static let horizontalPadding: CGFloat = 16
  public static let topPadding: CGFloat = 13
  public static let bottomPadding: CGFloat = 12
  public static let headerHeight: CGFloat = 20
  public static let otpCapsuleHeight: CGFloat = 40
  public static let footerHeight: CGFloat = 14
  public static let sectionSpacing: CGFloat = 7
  public static let bodyFontSize: CGFloat = 13
  public static let bodyLineHeightMultiple: CGFloat = 1.48
  public static let bodyLineHeight: CGFloat = bodyFontSize * bodyLineHeightMultiple
  public static let bodyTrailingPadding: CGFloat = 4

  public static let enterDuration: TimeInterval = 0.21
  public static let enterOffsetX: CGFloat = 18
  public static let shiftDownDuration: TimeInterval = 0.24
  public static let exitDuration: TimeInterval = 0.17
  public static let exitOffsetX: CGFloat = 16
  public static let shiftUpDuration: TimeInterval = 0.22
  public static let extractingFadeDuration: TimeInterval = 0.15
  public static let otpExpandDuration: TimeInterval = 0.31
  public static let closeRevealDuration: TimeInterval = 0.13
  public static let extractingDotPeriod: TimeInterval = 1.1

  public static func availableHeight(for workArea: CGRect) -> CGFloat {
    max(0, workArea.height - topEdgeInset - bottomEdgeInset)
  }

  public static func otpSectionHeight(hasOtp: Bool) -> CGFloat {
    hasOtp ? sectionSpacing + otpCapsuleHeight : 0
  }

  public static func fixedChromeHeight(hasOtp: Bool) -> CGFloat {
    topPadding + headerHeight + otpSectionHeight(hasOtp: hasOtp) + sectionSpacing
      + footerHeight + sectionSpacing + bottomPadding
  }

  public static let maxBodyHeight: CGFloat =
    maxCardHeight - fixedChromeHeight(hasOtp: true)
}

public enum PopupDisplayTarget {
  public static func resolve(
    savedDisplay: Int, topology: DisplayTopology
  ) -> DisplayTopology.Entry? {
    topology.display(number: savedDisplay) ?? topology.display(number: 1)
      ?? topology.displays.first
  }
}

public struct PopupStackItem: Equatable, Sendable {
  public let order: UInt64
  public let height: CGFloat

  public init(order: UInt64, height: CGFloat) {
    self.order = order
    self.height = height
  }
}

public struct PopupStackLayoutResult: Equatable, Sendable {
  public let frames: [UInt64: CGRect]
  public let evictedOrders: [UInt64]

  public init(frames: [UInt64: CGRect], evictedOrders: [UInt64]) {
    self.frames = frames
    self.evictedOrders = evictedOrders
  }
}

/// Top-right downward stack geometry for one display, ordered newest first.
public enum PopupStackLayout {
  public static func compute(
    workArea: CGRect, items: [PopupStackItem]
  ) -> PopupStackLayoutResult {
    guard !items.isEmpty else {
      return PopupStackLayoutResult(frames: [:], evictedOrders: [])
    }
    let available = PopupLayoutMetrics.availableHeight(for: workArea)
    var surviving = items
    var evicted: [UInt64] = []
    while surviving.count > 1 && totalHeight(of: surviving, available: available) > available {
      evicted.append(surviving.removeLast().order)
    }
    var frames: [UInt64: CGRect] = [:]
    var topY = workArea.maxY - PopupLayoutMetrics.topEdgeInset
    let originX =
      workArea.maxX - PopupLayoutMetrics.rightEdgeInset - PopupLayoutMetrics.cardWidth
    for item in surviving {
      let height = min(max(item.height, 0), available)
      let frame = CGRect(
        x: originX,
        y: topY - height,
        width: PopupLayoutMetrics.cardWidth,
        height: height
      )
      frames[item.order] = frame
      topY = frame.minY - PopupLayoutMetrics.stackGap
    }
    return PopupStackLayoutResult(frames: frames, evictedOrders: evicted)
  }

  private static func totalHeight(of items: [PopupStackItem], available: CGFloat) -> CGFloat {
    let heights = items.reduce(CGFloat.zero) { partial, item in
      partial + min(max(item.height, 0), available)
    }
    return heights + CGFloat(max(0, items.count - 1)) * PopupLayoutMetrics.stackGap
  }

  /// Expands a visual card rect by the hover `×` overhang without overlapping neighbors.
  public static func panelFrame(for cardFrame: CGRect) -> CGRect {
    let overhang = PopupLayoutMetrics.closeButtonOverhang
    return CGRect(
      x: cardFrame.minX - overhang,
      y: cardFrame.minY,
      width: cardFrame.width + overhang,
      height: cardFrame.height + overhang
    )
  }
}

public enum PopupCardHeightCalculator {
  public static var bodyWidth: CGFloat {
    PopupLayoutMetrics.cardWidth - PopupLayoutMetrics.horizontalPadding * 2
      - PopupLayoutMetrics.bodyTrailingPadding
  }

  public static func attributedBody(_ text: String) -> NSAttributedString {
    let paragraph = NSMutableParagraphStyle()
    paragraph.minimumLineHeight = PopupLayoutMetrics.bodyLineHeight
    paragraph.maximumLineHeight = PopupLayoutMetrics.bodyLineHeight
    paragraph.lineBreakMode = .byWordWrapping
    return NSAttributedString(
      string: text.isEmpty ? " " : text,
      attributes: [
        .font: NSFont.systemFont(ofSize: PopupLayoutMetrics.bodyFontSize),
        .foregroundColor: PinGlideColor.textPrimaryNSColor(),
        .paragraphStyle: paragraph,
      ]
    )
  }

  public static func height(of text: String, width: CGFloat) -> CGFloat {
    let bounds = attributedBody(text).boundingRect(
      with: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin, .usesFontLeading]
    )
    return ceil(bounds.height)
  }

  public static func bodyHeight(for text: String) -> CGFloat {
    height(of: text, width: bodyWidth)
  }

  private struct HeightLimits {
    let cap: CGFloat
    let chrome: CGFloat
    let bodyCap: CGFloat
  }

  private static func limits(
    hasOtp: Bool, availableHeight: CGFloat
  ) -> HeightLimits {
    let cap = max(0, min(PopupLayoutMetrics.maxCardHeight, availableHeight))
    let chrome = PopupLayoutMetrics.fixedChromeHeight(hasOtp: hasOtp)
    let bodyCap = max(0, min(PopupLayoutMetrics.maxBodyHeight, cap - chrome))
    return HeightLimits(cap: cap, chrome: chrome, bodyCap: bodyCap)
  }

  public static func bodyViewportHeight(
    for text: String, hasOtp: Bool, availableHeight: CGFloat
  ) -> CGFloat {
    let limits = limits(hasOtp: hasOtp, availableHeight: availableHeight)
    return min(bodyHeight(for: text), limits.bodyCap)
  }

  public static func height(
    for body: String, hasOtp: Bool, availableHeight: CGFloat
  ) -> CGFloat {
    let limits = limits(hasOtp: hasOtp, availableHeight: availableHeight)
    let bodyHeight = min(bodyHeight(for: body), limits.bodyCap)
    return min(limits.cap, limits.chrome + bodyHeight)
  }
}
