import AppKit
import SwiftUI

/// Fixed-size, non-resizable Main window shell with Zoom disabled.
@MainActor
public final class MainWindowController: NSWindowController, NSWindowDelegate {
  public private(set) var contentSize: CGSize
  public var onClose: (() -> Void)?
  private let hostingView: NSHostingView<AnyView>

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
    let hosting = NSHostingView(rootView: rootView)
    hosting.sizingOptions = []
    hosting.translatesAutoresizingMaskIntoConstraints = true
    hosting.autoresizingMask = [.width, .height]
    hosting.frame = NSRect(origin: .zero, size: contentSize)
    hostingView = hosting
    let window = NSWindow(
      contentRect: NSRect(origin: .zero, size: contentSize),
      styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
      backing: .buffered,
      defer: false
    )
    super.init(window: window)

    window.isReleasedWhenClosed = false
    window.tabbingMode = .disallowed
    window.isRestorable = false
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    if #available(macOS 11.0, *) {
      window.titlebarSeparatorStyle = .none
    }
    window.delegate = self
    window.contentView = hosting
    applyFixedSize(contentSize)
    window.center()
  }

  required init?(coder: NSCoder) {
    fatalError("MainWindowController does not support NSCoder")
  }

  public var isVisible: Bool {
    window?.isVisible ?? false
  }

  public func show() {
    showWindow(nil)
    window?.makeKeyAndOrderFront(nil)
  }

  public func setRootView(_ rootView: AnyView) {
    hostingView.rootView = rootView
  }

  public func setContentSize(_ size: CGSize) {
    contentSize = size
    applyFixedSize(size)
  }

  public func windowWillClose(_ notification: Notification) {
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
