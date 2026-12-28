import AppKit
import CoreText

public enum DisplayOverlayGeometry {
  public static let offsetFromVisibleFrame: CGFloat = 48
  public static let shadowInset: CGFloat = 32
  public static let fontSize: CGFloat = 92
  public static let strokeWidthPercent: CGFloat = 4.5

  public static func glyphOrigin(for entry: DisplayTopology.Entry) -> CGPoint {
    CGPoint(
      x: entry.visibleFrame.minX + offsetFromVisibleFrame,
      y: entry.visibleFrame.minY + offsetFromVisibleFrame
    )
  }

  public static func font() -> NSFont {
    NSFont.systemFont(ofSize: fontSize, weight: .heavy)
  }

  public static func glyphBounds(for number: Int) -> CGRect {
    let line = CTLineCreateWithAttributedString(
      NSAttributedString(
        string: String(number),
        attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font() as CTFont]
      ))
    return CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])
  }

  public static func panelFrame(for entry: DisplayTopology.Entry) -> NSRect {
    let origin = glyphOrigin(for: entry)
    let bounds = glyphBounds(for: entry.number)
    return NSRect(
      x: origin.x - shadowInset,
      y: origin.y - shadowInset,
      width: ceil(bounds.width) + shadowInset * 2,
      height: ceil(bounds.height) + shadowInset * 2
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
    let bounds = DisplayOverlayGeometry.glyphBounds(for: number)
    let font = DisplayOverlayGeometry.font()
    let fontKey = NSAttributedString.Key(kCTFontAttributeName as String)
    let foregroundKey = NSAttributedString.Key(kCTForegroundColorAttributeName as String)
    let strokeColorKey = NSAttributedString.Key(kCTStrokeColorAttributeName as String)
    let strokeWidthKey = NSAttributedString.Key(kCTStrokeWidthAttributeName as String)
    let strokeLine = CTLineCreateWithAttributedString(
      NSAttributedString(
        string: String(number),
        attributes: [
          fontKey: font as CTFont,
          foregroundKey: NSColor.clear.cgColor,
          strokeColorKey: NSColor.white.cgColor,
          strokeWidthKey: NSNumber(value: DisplayOverlayGeometry.strokeWidthPercent),
        ]
      ))
    let fillLine = CTLineCreateWithAttributedString(
      NSAttributedString(
        string: String(number),
        attributes: [
          fontKey: font as CTFont,
          foregroundKey: PinGlideColor.brandNSColor(for: effectiveAppearance).cgColor,
        ]
      ))
    let textOrigin = CGPoint(
      x: DisplayOverlayGeometry.shadowInset - bounds.minX,
      y: DisplayOverlayGeometry.shadowInset - bounds.minY
    )

    context.saveGState()
    context.setShadow(
      offset: CGSize(width: 0, height: -6),
      blur: 16,
      color: NSColor.black.withAlphaComponent(0.28).cgColor
    )
    context.beginTransparencyLayer(auxiliaryInfo: nil)
    context.textPosition = textOrigin
    CTLineDraw(strokeLine, context)
    context.textPosition = textOrigin
    CTLineDraw(fillLine, context)
    context.endTransparencyLayer()
    context.restoreGState()
  }
}
