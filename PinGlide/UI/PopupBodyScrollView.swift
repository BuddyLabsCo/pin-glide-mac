import AppKit
import SwiftUI

struct PopupBodyScrollView: NSViewRepresentable {
  let text: String
  let width: CGFloat
  let height: CGFloat
  let onTap: @MainActor () -> Void

  func makeNSView(context: Context) -> PopupBodyScrollContainer {
    let container = PopupBodyScrollContainer(onTap: onTap)
    container.configure(text: text, width: width, height: height)
    return container
  }

  func updateNSView(_ view: PopupBodyScrollContainer, context: Context) {
    view.onTap = onTap
    view.textView.onTap = onTap
    view.configure(text: text, width: width, height: height)
  }
}

final class PopupBodyScrollContainer: NSScrollView {
  let textView = PopupBodyTextView(frame: .zero)
  var onTap: (@MainActor () -> Void)?

  private var lastText: String?
  private var lastWidth: CGFloat = -1
  private var lastHeight: CGFloat = -1

  init(onTap: @escaping @MainActor () -> Void) {
    self.onTap = onTap
    super.init(frame: .zero)
    textView.onTap = onTap
    configureScrollView()
    configureTextView()
    documentView = textView
  }

  required init?(coder: NSCoder) {
    fatalError("PopupBodyScrollContainer does not support NSCoder")
  }

  func configure(text: String, width: CGFloat, height: CGFloat) {
    guard width > 0, height > 0 else { return }
    let textChanged = text != lastText
    let widthChanged = width != lastWidth
    let heightChanged = height != lastHeight
    if textChanged {
      textView.textStorage?.setAttributedString(makeAttributedString(text))
      lastText = text
    }
    if widthChanged {
      textView.textContainer?.containerSize = CGSize(
        width: width, height: CGFloat.greatestFiniteMagnitude)
    }
    guard textChanged || widthChanged || heightChanged else { return }
    let contentHeight = max(
      height, PopupCardHeightCalculator.height(of: lastText ?? text, width: width))
    let previousOrigin = contentView.bounds.origin
    textView.frame = NSRect(x: 0, y: 0, width: width, height: contentHeight)
    let maxOffsetY = max(0, contentHeight - height)
    let restoredY = min(max(previousOrigin.y, 0), maxOffsetY)
    contentView.scroll(to: CGPoint(x: 0, y: restoredY))
    reflectScrolledClipView(contentView)
    lastWidth = width
    lastHeight = height
  }

  private func configureScrollView() {
    drawsBackground = false
    hasVerticalScroller = true
    autohidesScrollers = true
    scrollerStyle = .overlay
    borderType = .noBorder
    verticalScrollElasticity = .allowed
    horizontalScrollElasticity = .none
  }

  private func configureTextView() {
    textView.isEditable = false
    textView.isSelectable = false
    textView.drawsBackground = false
    textView.textContainerInset = .zero
    textView.isVerticallyResizable = true
    textView.isHorizontallyResizable = false
    textView.autoresizingMask = [.width]
    textView.textContainer?.lineFragmentPadding = 0
    textView.textContainer?.widthTracksTextView = true
    textView.textContainer?.heightTracksTextView = false
    textView.textContainer?.containerSize = CGSize(
      width: 0, height: CGFloat.greatestFiniteMagnitude)
  }

  private func makeAttributedString(_ text: String) -> NSAttributedString {
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineHeightMultiple = PopupLayoutMetrics.bodyLineHeightMultiple
    paragraph.lineBreakMode = .byWordWrapping
    return NSAttributedString(
      string: text,
      attributes: [
        .font: NSFont.systemFont(ofSize: PopupLayoutMetrics.bodyFontSize),
        .foregroundColor: PinGlideColor.textPrimaryNSColor(),
        .paragraphStyle: paragraph,
      ]
    )
  }
}

final class PopupBodyTextView: NSTextView {
  var onTap: (@MainActor () -> Void)?

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
    true
  }

  override func mouseDown(with event: NSEvent) {
    onTap?()
  }
}
