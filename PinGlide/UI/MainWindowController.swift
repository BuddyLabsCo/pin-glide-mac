import AppKit
import SwiftUI

enum WindowPresence {
  static func isOpen(isClosing: Bool, isVisible: Bool, isMiniaturized: Bool) -> Bool {
    !isClosing && (isVisible || isMiniaturized)
  }
}

/// Fixed-size, non-resizable Main window shell with Zoom disabled.
@MainActor
public final class MainWindowController: NSWindowController, NSWindowDelegate {
  public private(set) var contentSize: CGSize
  public var onClose: (() -> Void)?
  private var isClosing = false

  public convenience init(
    rootView: AnyView? = nil,
    contentSize: CGSize = CGSize(width: 396, height: 560)
  ) {
    if let rootView {
      self.init(rootView: rootView, contentSize: contentSize)
    } else {
      self.init(
        rootView: AnyView(
          MainRootView(
            route: .welcome,
            localization: LocalizationController(),
            reduceMotion: ReduceMotionObserver()
          )),
        contentSize: contentSize
      )
    }
  }

  public init(rootView: AnyView, contentSize: CGSize) {
    self.contentSize = contentSize
    let window = NSWindow(
      contentRect: NSRect(origin: .zero, size: contentSize),
      styleMask: [.titled, .closable, .miniaturizable],
      backing: .buffered,
      defer: false
    )
    super.init(window: window)

    window.isReleasedWhenClosed = false
    window.tabbingMode = .disallowed
    window.isRestorable = false
    window.delegate = self
    window.contentViewController = NSHostingController(rootView: rootView)
    applyFixedSize(contentSize)
    window.center()
  }

  required init?(coder: NSCoder) {
    fatalError("MainWindowController does not support NSCoder")
  }

  public var isVisible: Bool {
    WindowPresence.isOpen(
      isClosing: isClosing,
      isVisible: window?.isVisible ?? false,
      isMiniaturized: window?.isMiniaturized ?? false
    )
  }

  public func show() {
    isClosing = false
    showWindow(nil)
    window?.makeKeyAndOrderFront(nil)
  }

  public func setRootView(_ rootView: AnyView) {
    (window?.contentViewController as? NSHostingController<AnyView>)?.rootView = rootView
  }

  public func setContentSize(_ size: CGSize) {
    contentSize = size
    applyFixedSize(size)
  }

  public func windowWillClose(_ notification: Notification) {
    isClosing = true
    onClose?()
  }

  public func windowShouldZoom(_ window: NSWindow, toFrame newFrame: NSRect) -> Bool {
    false
  }

  private func applyFixedSize(_ size: CGSize) {
    guard let window else { return }
    window.styleMask.remove(.resizable)
    window.contentMinSize = size
    window.contentMaxSize = size
    window.setContentSize(size)
    window.standardWindowButton(.zoomButton)?.isEnabled = false
  }
}
