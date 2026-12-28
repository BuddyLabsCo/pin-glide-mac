import AppKit
import SwiftUI

@MainActor
public protocol WindowTransitionScheduling: AnyObject {
  var transitionDuration: TimeInterval { get }
  func setFrame(_ frame: NSRect, for window: NSWindow, display: Bool, animate: Bool)
  func scheduleCompletion(after delay: TimeInterval, _ work: @escaping @MainActor () -> Void)
}

@MainActor
public final class SystemWindowTransitionScheduler: WindowTransitionScheduling {
  public let transitionDuration: TimeInterval

  public init(transitionDuration: TimeInterval = 0.26) {
    self.transitionDuration = transitionDuration
  }

  public func setFrame(_ frame: NSRect, for window: NSWindow, display: Bool, animate: Bool) {
    (window as? SettingsWindow)?.resizeAnimationDuration = transitionDuration
    window.setFrame(frame, display: display, animate: animate)
  }

  public func scheduleCompletion(
    after _: TimeInterval, _ work: @escaping @MainActor () -> Void
  ) {
    // setFrame(display:animate:) blocks until AppKit finishes the animation.
    work()
  }
}

final class SettingsWindow: NSWindow {
  var resizeAnimationDuration: TimeInterval = 0.26

  override func animationResizeTime(_ newFrame: NSRect) -> TimeInterval {
    resizeAnimationDuration
  }
}

final class SettingsScrollView: NSScrollView {
  var allowsScrolling = false

  override func scrollWheel(with event: NSEvent) {
    guard allowsScrolling else { return }
    super.scrollWheel(with: event)
  }
}

public enum SettingsTab: String, CaseIterable, Equatable, Hashable, Sendable {
  case general
  case aiExtraction

  public var localizedKey: String {
    switch self {
    case .general: return "settings.tab.general"
    case .aiExtraction: return "settings.tab.ai_extraction"
    }
  }

  public var symbolName: String {
    switch self {
    case .general: return "gearshape"
    case .aiExtraction: return "sparkles"
    }
  }

  var toolbarIdentifier: NSToolbarItem.Identifier {
    NSToolbarItem.Identifier("com.buddylabs.pinglide.settings.tab.\(rawValue)")
  }

  init?(toolbarIdentifier: NSToolbarItem.Identifier) {
    guard let tab = Self.allCases.first(where: { $0.toolbarIdentifier == toolbarIdentifier }) else {
      return nil
    }
    self = tab
  }
}

public struct SettingsContentHeightReporterKey: EnvironmentKey {
  public static let defaultValue: @MainActor @Sendable (CGFloat) -> Void = { _ in }
}

extension EnvironmentValues {
  public var settingsContentHeightReporter: @MainActor @Sendable (CGFloat) -> Void {
    get { self[SettingsContentHeightReporterKey.self] }
    set { self[SettingsContentHeightReporterKey.self] = newValue }
  }
}

/// Non-resizable dynamic-height Settings window shell with toolbar tabs and transient cleanup.
public final class SettingsWindowController: NSWindowController, NSWindowDelegate {
  public let localization: LocalizationController
  public let reduceMotion: ReduceMotionObserver
  public let contentWidth: CGFloat
  public private(set) var selectedTab: SettingsTab
  public private(set) var isSuppressingScrollbars = false
  public private(set) var isScrollingEnabled = false
  public private(set) var requiresScrolling = false
  public private(set) var desiredContentHeight: CGFloat = 0
  public var onClose: (() -> Void)?
  var isClosing = false

  let scrollView: SettingsScrollView
  private let hostingController: NSHostingController<AnyView>
  private let contentBuilder: @MainActor (SettingsTab) -> AnyView
  private let scheduler: any WindowTransitionScheduling
  private let maximumWindowHeightProvider: (@MainActor () -> CGFloat)?
  private var transitionGeneration = 0
  var isShowingSettingsWindow = false
  var didNotifyBecomeKeyDuringShow = false
  var cleanupHooks: [(id: UUID, action: @MainActor () -> Void)] = []
  var moveCleanupHooks: [(id: UUID, action: @MainActor () -> Void)] = []
  var becomeKeyHooks: [(id: UUID, action: @MainActor () -> Void)] = []
  nonisolated(unsafe) private var localizationObserver: NSObjectProtocol?

  public convenience init(
    tab: SettingsTab = .general,
    localization: LocalizationController = LocalizationController(),
    reduceMotion: ReduceMotionObserver = ReduceMotionObserver(),
    scheduler: any WindowTransitionScheduling = SystemWindowTransitionScheduler(),
    contentWidth: CGFloat = 484,
    initialContentHeight: CGFloat? = nil,
    maximumWindowHeightProvider: (@MainActor () -> CGFloat)? = nil,
    generalSettings: GeneralSettingsModel? = nil
  ) {
    self.init(
      tab: tab,
      localization: localization,
      reduceMotion: reduceMotion,
      scheduler: scheduler,
      contentWidth: contentWidth,
      initialContentHeight: initialContentHeight,
      maximumWindowHeightProvider: maximumWindowHeightProvider,
      contentBuilder: { tab in
        AnyView(SettingsRootView(tab: tab, generalSettings: generalSettings))
      }
    )
    if let generalSettings {
      addTransientCleanupHook { [weak generalSettings] in
        generalSettings?.handleTransientCleanup()
      }
      addMoveCleanupHook { [weak generalSettings] in
        generalSettings?.dismissDisplayPicker()
      }
      addBecomeKeyHook { [weak generalSettings] in
        generalSettings?.refreshExternalState()
      }
    }
  }

  public init(
    tab: SettingsTab = .general,
    localization: LocalizationController,
    reduceMotion: ReduceMotionObserver,
    scheduler: any WindowTransitionScheduling,
    contentWidth: CGFloat = 484,
    initialContentHeight: CGFloat? = nil,
    maximumWindowHeightProvider: (@MainActor () -> CGFloat)? = nil,
    contentBuilder: @escaping @MainActor (SettingsTab) -> AnyView
  ) {
    self.localization = localization
    self.reduceMotion = reduceMotion
    self.contentWidth = contentWidth
    self.selectedTab = tab
    self.scheduler = scheduler
    self.maximumWindowHeightProvider = maximumWindowHeightProvider
    self.contentBuilder = contentBuilder

    let hosting = NSHostingController(rootView: AnyView(EmptyView()))
    hosting.view.frame = NSRect(
      x: 0, y: 0, width: contentWidth, height: initialContentHeight ?? 280)
    let scroll = SettingsScrollView(
      frame: NSRect(x: 0, y: 0, width: contentWidth, height: initialContentHeight ?? 280))
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = false
    scroll.scrollerStyle = .overlay
    scroll.autohidesScrollers = false
    scroll.borderType = .noBorder
    scroll.documentView = hosting.view
    scroll.verticalScrollElasticity = .none
    self.scrollView = scroll
    self.hostingController = hosting

    let window = SettingsWindow(
      contentRect: NSRect(x: 0, y: 0, width: contentWidth, height: initialContentHeight ?? 280),
      styleMask: [.titled, .closable, .miniaturizable],
      backing: .buffered,
      defer: false
    )
    super.init(window: window)

    window.isReleasedWhenClosed = false
    window.tabbingMode = .disallowed
    window.isRestorable = false
    window.standardWindowButton(.zoomButton)?.isEnabled = false
    window.delegate = self
    window.contentView = scroll

    let toolbar = NSToolbar(identifier: "com.buddylabs.pinglide.settings")
    toolbar.delegate = self
    toolbar.displayMode = .iconAndLabel
    toolbar.allowsUserCustomization = false
    toolbar.autosavesConfiguration = false
    toolbar.showsBaselineSeparator = false
    window.toolbar = toolbar
    window.toolbarStyle = .preference
    toolbar.selectedItemIdentifier = tab.toolbarIdentifier
    window.title = localization.localized("settings.title")

    hostingController.rootView = makeRootView(for: tab)
    localizationObserver = MainActorNotificationObserver.observe(
      center: localization.notificationCenter,
      name: LocalizationController.didChangeNotification,
      object: localization
    ) { [weak self] in
      self?.refreshLocalizedChrome()
    }

    window.layoutIfNeeded()
    let initial = initialContentHeight ?? measuredContentHeight()
    setContentHeight(initial, animated: false)
    window.center()
  }

  required init?(coder: NSCoder) {
    fatalError("SettingsWindowController does not support NSCoder")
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

  public var currentContentHeight: CGFloat {
    desiredContentHeight
  }

  public func show() {
    let wasKey = window?.isKeyWindow ?? false
    presentWindow(wasKey: wasKey) {
      showWindow(nil)
      window?.makeKeyAndOrderFront(nil)
      window?.makeFirstResponder(nil)
    }
  }

  func presentWindow(wasKey: Bool, display: @MainActor () -> Void) {
    isClosing = false
    didNotifyBecomeKeyDuringShow = false
    isShowingSettingsWindow = true
    defer { isShowingSettingsWindow = false }
    display()
    if !wasKey && !didNotifyBecomeKeyDuringShow {
      broadcastBecomeKey()
    }
  }

  public func selectTab(_ tab: SettingsTab) {
    guard tab != selectedTab else { return }
    broadcastTransientCleanup()
    selectedTab = tab
    window?.toolbar?.selectedItemIdentifier = tab.toolbarIdentifier
    refreshLocalizedChrome()
    hostingController.rootView = makeRootView(for: tab)
    refreshScrollingAfterLayout()
    let measured = measuredContentHeight()
    if measured > 0 {
      setContentHeight(measured, animated: isVisible)
    }
  }

  public func setContentHeight(_ height: CGFloat, animated: Bool = true) {
    guard let window else { return }
    let desired = max(0, height)
    let chrome = chromeHeight(in: window)
    let maximumWindowHeight =
      maximumWindowHeightProvider?() ?? window.screen?.visibleFrame.height
      ?? NSScreen.main?.visibleFrame.height ?? 900
    let maximumContentHeight = max(0, maximumWindowHeight - chrome)
    let targetContentHeight = min(desired, maximumContentHeight)
    let needsScrolling = desired > maximumContentHeight + 0.5
    desiredContentHeight = desired
    requiresScrolling = needsScrolling
    hostingController.view.frame = NSRect(x: 0, y: 0, width: contentWidth, height: desired)

    let currentFrame = window.frame
    let targetFrame = NSRect(
      x: currentFrame.origin.x,
      y: currentFrame.maxY - (targetContentHeight + chrome),
      width: contentWidth,
      height: targetContentHeight + chrome
    )
    let heightChanged = abs(currentFrame.height - targetFrame.height) > 0.5
    transitionGeneration += 1
    let generation = transitionGeneration

    if !heightChanged && !isSuppressingScrollbars {
      window.setFrame(targetFrame, display: true, animate: false)
      settleTransition(generation: generation)
      return
    }

    isSuppressingScrollbars = true
    scrollView.hasVerticalScroller = false
    scrollView.allowsScrolling = false
    isScrollingEnabled = false

    let shouldAnimate = animated && !reduceMotion.reduceMotion
    scheduler.setFrame(targetFrame, for: window, display: true, animate: shouldAnimate)
    if shouldAnimate {
      scheduler.scheduleCompletion(after: scheduler.transitionDuration) { [weak self] in
        self?.settleTransition(generation: generation)
      }
    } else {
      settleTransition(generation: generation)
    }
  }

  private func makeRootView(for tab: SettingsTab) -> AnyView {
    let reporter: @MainActor @Sendable (CGFloat) -> Void = { [weak self] height in
      self?.setContentHeight(height)
    }
    return AnyView(
      contentBuilder(tab)
        .environment(localization)
        .environment(reduceMotion)
        .environment(\.settingsContentHeightReporter, reporter)
    )
  }

  private func measuredContentHeight() -> CGFloat {
    let size = hostingController.sizeThatFits(
      in: CGSize(width: contentWidth, height: .greatestFiniteMagnitude))
    return max(0, ceil(size.height))
  }

  private func refreshScrollingAfterLayout() {
    scrollView.documentView?.frame = NSRect(
      x: 0, y: 0, width: contentWidth, height: desiredContentHeight)
  }

  private func chromeHeight(in window: NSWindow) -> CGFloat {
    let contentRect = window.contentRect(forFrameRect: window.frame)
    let measured = window.frame.height - contentRect.height
    if measured > 0 { return measured }
    return max(0, window.frame.height - scrollView.frame.height)
  }

  private func settleTransition(generation: Int) {
    guard generation == transitionGeneration else { return }
    isSuppressingScrollbars = false
    scrollView.hasVerticalScroller = requiresScrolling
    scrollView.allowsScrolling = requiresScrolling
    isScrollingEnabled = requiresScrolling
    scrollView.verticalScrollElasticity = requiresScrolling ? .automatic : .none
  }
}
