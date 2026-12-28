import AppKit
import QuartzCore
import SwiftUI

enum ScrollRevealGeometry {
  static let padding: CGFloat = 6

  static func targetOriginY(
    rowRect: CGRect,
    visibleRect: CGRect,
    contentHeight: CGFloat,
    padding: CGFloat = padding
  ) -> CGFloat? {
    let desiredMax = rowRect.maxY + padding
    let desiredMin = rowRect.minY - padding
    let targetY: CGFloat
    if desiredMax > visibleRect.maxY {
      targetY = desiredMax - visibleRect.height
    } else if desiredMin < visibleRect.minY {
      targetY = desiredMin
    } else {
      return nil
    }
    let maximumY = max(0, contentHeight - visibleRect.height)
    return min(max(targetY, 0), maximumY)
  }
}

struct DeviceRowRevealBridge: NSViewRepresentable {
  let token: Int?
  let reduceMotion: Bool

  func makeNSView(context: Context) -> DeviceRowRevealView {
    DeviceRowRevealView()
  }

  func updateNSView(_ nsView: DeviceRowRevealView, context: Context) {
    nsView.update(token: token, reduceMotion: reduceMotion)
  }

  static func dismantleNSView(_ nsView: DeviceRowRevealView, coordinator: ()) {
    nsView.cancel()
  }
}

final class DeviceRowRevealView: NSView {
  private var lastToken: Int?
  private var tasks: [Task<Void, Never>] = []

  func update(token: Int?, reduceMotion: Bool) {
    guard token != lastToken else { return }
    lastToken = token
    cancel()
    guard token != nil else { return }
    if reduceMotion {
      schedule(after: .milliseconds(10), animated: false)
      schedule(after: .milliseconds(60), animated: false)
      schedule(after: .milliseconds(160), animated: false)
    } else {
      schedule(after: .milliseconds(130), animated: true)
      schedule(after: .milliseconds(270), animated: true)
      schedule(after: .milliseconds(420), animated: true)
    }
  }

  func cancel() {
    for task in tasks {
      task.cancel()
    }
    tasks.removeAll()
  }

  private func schedule(after delay: Duration, animated: Bool) {
    let task = Task { @MainActor [weak self] in
      try? await Task.sleep(for: delay)
      guard !Task.isCancelled else { return }
      self?.reveal(animated: animated)
    }
    tasks.append(task)
  }

  private func reveal(animated: Bool) {
    guard let scrollView = enclosingScrollView,
      let documentView = scrollView.documentView
    else { return }
    window?.layoutIfNeeded()
    scrollView.layoutSubtreeIfNeeded()
    documentView.layoutSubtreeIfNeeded()
    let clipView = scrollView.contentView
    let rowRect = convert(bounds, to: documentView)
    let visibleRect = clipView.documentVisibleRect
    guard
      let targetY = ScrollRevealGeometry.targetOriginY(
        rowRect: rowRect,
        visibleRect: visibleRect,
        contentHeight: documentView.bounds.height
      )
    else { return }
    var origin = clipView.bounds.origin
    origin.y += targetY - visibleRect.origin.y
    if animated {
      NSAnimationContext.runAnimationGroup { context in
        context.duration = 0.22
        context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
        clipView.animator().setBoundsOrigin(origin)
      } completionHandler: {
        MainActor.assumeIsolated {
          scrollView.reflectScrolledClipView(clipView)
        }
      }
    } else {
      clipView.setBoundsOrigin(origin)
      scrollView.reflectScrolledClipView(clipView)
    }
  }
}

struct EscapeKeyMonitorBridge: NSViewRepresentable {
  let isActive: Bool
  let onEscape: () -> Void

  func makeNSView(context: Context) -> EscapeKeyMonitorView {
    EscapeKeyMonitorView()
  }

  func updateNSView(_ nsView: EscapeKeyMonitorView, context: Context) {
    nsView.configure(isActive: isActive, onEscape: onEscape)
  }

  static func dismantleNSView(_ nsView: EscapeKeyMonitorView, coordinator: ()) {
    nsView.stop()
  }
}

final class EscapeKeyMonitorView: NSView {
  private var isActive = false
  private var onEscape: (() -> Void)?
  nonisolated(unsafe) private var monitor: Any?

  var isMonitoring: Bool {
    monitor != nil
  }

  deinit {
    if let monitor {
      NSEvent.removeMonitor(monitor)
    }
  }

  func configure(isActive: Bool, onEscape: @escaping () -> Void) {
    self.isActive = isActive
    self.onEscape = onEscape
    if isActive, window != nil {
      installMonitorIfNeeded()
    } else {
      removeMonitor()
    }
  }

  func stop() {
    isActive = false
    onEscape = nil
    removeMonitor()
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window == nil {
      removeMonitor()
    } else if isActive {
      installMonitorIfNeeded()
    }
  }

  private func installMonitorIfNeeded() {
    guard window != nil, monitor == nil else { return }
    monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard let self else { return event }
      return self.handle(event)
    }
  }

  func handle(_ event: NSEvent) -> NSEvent? {
    guard isActive, event.keyCode == 53, event.window === window,
      event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift])
    else { return event }
    if let editor = window?.firstResponder as? NSTextView, editor.hasMarkedText() {
      return event
    }
    onEscape?()
    return nil
  }

  private func removeMonitor() {
    if let monitor {
      NSEvent.removeMonitor(monitor)
    }
    monitor = nil
  }
}
