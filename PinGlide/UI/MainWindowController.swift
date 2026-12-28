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
  public let localization: LocalizationController
  public var onClose: (() -> Void)?
  private let hostingView: NSHostingView<AnyView>
  nonisolated(unsafe) private var localizationObserver: NSObjectProtocol?
  private static let toolbarIdentifier = NSToolbar.Identifier("com.buddylabs.pinglide.main")
  private var isClosing = false

  public convenience init(
    rootView: AnyView? = nil,
    contentSize: CGSize = CGSize(width: 396, height: 560),
    localization: LocalizationController = LocalizationController()
  ) {
    if let rootView {
      self.init(rootView: rootView, contentSize: contentSize, localization: localization)
    } else {
      self.init(
        rootView: AnyView(
          MainRootView(
            route: .welcome,
            localization: localization,
            reduceMotion: ReduceMotionObserver()
          )),
        contentSize: contentSize,
        localization: localization
      )
    }
  }

  public init(
    rootView: AnyView,
    contentSize: CGSize,
    localization: LocalizationController = LocalizationController()
  ) {
    self.contentSize = contentSize
    self.localization = localization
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
    window.isOpaque = false
    window.backgroundColor = .clear
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.titlebarSeparatorStyle = .none
    window.title = localization.localized("product.name")
    let toolbar = NSToolbar(identifier: Self.toolbarIdentifier)
    toolbar.displayMode = .iconOnly
    toolbar.allowsUserCustomization = false
    toolbar.autosavesConfiguration = false
    window.toolbar = toolbar
    window.toolbarStyle = .unifiedCompact
    window.delegate = self
    window.contentView = hosting
    applyFixedSize(contentSize)
    localizationObserver = MainActorNotificationObserver.observe(
      center: localization.notificationCenter,
      name: LocalizationController.didChangeNotification,
      object: localization
    ) { [weak self] in
      self?.refreshWindowTitle()
    }
    window.center()
  }

  required init?(coder: NSCoder) {
    fatalError("MainWindowController does not support NSCoder")
  }

  deinit {
    if let localizationObserver {
      localization.notificationCenter.removeObserver(localizationObserver)
    }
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
    hostingView.rootView = rootView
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

  private func refreshWindowTitle() {
    window?.title = localization.localized("product.name")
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
