import AppKit
import CoreText
import SwiftUI

public enum DisplayOverlayGeometry {
  public static let offsetFromVisibleFrame: CGFloat = 48
  public static let shadowInset: CGFloat = 12
  public static let badgeSize = CGSize(width: 96, height: 112)

  public static func glyphOrigin(for entry: DisplayTopology.Entry) -> CGPoint {
    CGPoint(
      x: entry.visibleFrame.minX + offsetFromVisibleFrame,
      y: entry.visibleFrame.minY + offsetFromVisibleFrame
    )
  }

  public static func panelFrame(for entry: DisplayTopology.Entry) -> NSRect {
    let origin = glyphOrigin(for: entry)
    return NSRect(
      x: origin.x - shadowInset,
      y: origin.y - shadowInset,
      width: badgeSize.width + shadowInset * 2,
      height: badgeSize.height + shadowInset * 2
    )
  }
}

@MainActor
public protocol DisplayOverlayPresenting: AnyObject {
  var activeOverlayCount: Int { get }
  func show(displays: [DisplayTopology.Entry])
  func dismissAll()
}

/// Spawns one click-through status-bar-level numeral badge panel per active display.
@MainActor
public final class DisplayOverlayController: DisplayOverlayPresenting {
  public private(set) var presentedPanels: [NSPanel] = []
  private let presentPanel: @MainActor (NSPanel) -> Void
  private let dismissPanel: @MainActor (NSPanel) -> Void

  public var activeOverlayCount: Int {
    presentedPanels.count
  }

  public init(
    presentPanel: @escaping @MainActor (NSPanel) -> Void = { $0.orderFrontRegardless() },
    dismissPanel: @escaping @MainActor (NSPanel) -> Void = { $0.orderOut(nil) }
  ) {
    self.presentPanel = presentPanel
    self.dismissPanel = dismissPanel
  }

  public func show(displays: [DisplayTopology.Entry]) {
    dismissAll()
    for entry in displays {
      let panel = makePanel(for: entry)
      presentedPanels.append(panel)
      presentPanel(panel)
    }
  }

  public func dismissAll() {
    guard !presentedPanels.isEmpty else { return }
    let panels = presentedPanels
    presentedPanels.removeAll()
    for panel in panels {
      dismissPanel(panel)
    }
  }

  private func makePanel(for entry: DisplayTopology.Entry) -> NSPanel {
    let frame = DisplayOverlayGeometry.panelFrame(for: entry)
    let panel = NSPanel(
      contentRect: frame,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    panel.ignoresMouseEvents = true
    panel.level = .statusBar
    panel.collectionBehavior = [
      .canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle,
    ]
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.animationBehavior = .none
    let badge = DisplayNumberBadgeView(number: entry.number)
    badge.frame = NSRect(origin: .zero, size: frame.size)
    panel.contentView = badge
    return panel
  }
}

final class DisplayNumberBadgeView: NSView {
  let number: Int

  init(number: Int) {
    self.number = number
    super.init(frame: .zero)
  }

  required init?(coder: NSCoder) {
    fatalError("DisplayNumberBadgeView does not support NSCoder")
  }

  override var isOpaque: Bool {
    false
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    let brand =
      isDark
      ? NSColor(srgbRed: 0x13 / 255.0, green: 0x8A / 255.0, blue: 0x7C / 255.0, alpha: 1)
      : NSColor(srgbRed: 0x00 / 255.0, green: 0x6B / 255.0, blue: 0x60 / 255.0, alpha: 1)
    let font = NSFont.systemFont(ofSize: 92, weight: .heavy)
    let attributes: [CFString: Any] = [
      kCTFontAttributeName: font as CTFont,
      kCTForegroundColorAttributeName: brand.cgColor,
      kCTStrokeColorAttributeName: NSColor.white.cgColor,
      kCTStrokeWidthAttributeName: NSNumber(value: -4.5),
    ]
    let string = NSAttributedString(
      string: String(number),
      attributes: attributes as [NSAttributedString.Key: Any]
    )
    let line = CTLineCreateWithAttributedString(string)
    let bounds = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])

    context.saveGState()
    context.setShadow(
      offset: CGSize(width: 0, height: -6),
      blur: 16,
      color: NSColor.black.withAlphaComponent(0.28).cgColor
    )
    context.textPosition = CGPoint(
      x: DisplayOverlayGeometry.shadowInset - bounds.minX,
      y: DisplayOverlayGeometry.shadowInset - bounds.minY
    )
    CTLineDraw(line, context)
    context.restoreGState()
  }
}
