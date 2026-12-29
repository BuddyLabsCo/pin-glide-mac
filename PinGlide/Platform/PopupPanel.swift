import AppKit
import QuartzCore
import SwiftUI

final class PopupPanel: NSPanel {
  override var canBecomeKey: Bool {
    false
  }

  override var canBecomeMain: Bool {
    false
  }

  /// Honors the exact `PopupStackLayout` coordinates, including the close-button
  /// overhang and multi-display placement, instead of clamping to the screen.
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    frameRect
  }

  init(frame: NSRect) {
    super.init(
      contentRect: frame,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    isFloatingPanel = true
    hidesOnDeactivate = false
    level = .floating
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    isOpaque = false
    backgroundColor = .clear
    hasShadow = true
    isReleasedWhenClosed = false
    animationBehavior = .none
    acceptsMouseMovedEvents = true
    isMovableByWindowBackground = false
  }
}

final class PopupHostingView<Content: View>: NSHostingView<Content> {
  var onHoverChanged: (@MainActor (Bool) -> Void)?
  private var hoverTracker = PopupHoverTracker()

  private var cardRect: CGRect {
    let overhang = PopupLayoutMetrics.closeButtonOverhang
    let originY: CGFloat = isFlipped ? overhang : 0
    return CGRect(
      x: overhang,
      y: originY,
      width: max(0, bounds.width - overhang),
      height: max(0, bounds.height - overhang)
    )
  }

  private var closeButtonRect: CGRect {
    let size = PopupLayoutMetrics.closeButtonSize
    let originY: CGFloat = isFlipped ? 0 : max(0, bounds.height - size)
    return CGRect(
      x: 0,
      y: originY,
      width: min(size, bounds.width),
      height: min(size, bounds.height)
    )
  }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
    true
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    hoverTracker.updateTrackingAreas(
      in: self, cardRect: cardRect, closeButtonRect: closeButtonRect)
  }

  override func mouseEntered(with event: NSEvent) {
    handleMouseEvent(event, entered: true)
  }

  override func mouseExited(with event: NSEvent) {
    handleMouseEvent(event, entered: false)
  }

  private func handleMouseEvent(_ event: NSEvent, entered: Bool) {
    if dispatchHoverEvent(trackingArea: event.trackingArea, entered: entered) {
      return
    }
    if entered {
      super.mouseEntered(with: event)
    } else {
      super.mouseExited(with: event)
    }
  }

  @discardableResult
  func dispatchHoverEvent(trackingArea: NSTrackingArea?, entered: Bool) -> Bool {
    let result = hoverTracker.dispatch(trackingArea: trackingArea, entered: entered)
    if let hovered = result.hovered {
      onHoverChanged?(hovered)
    }
    return result.handled
  }
}

@MainActor
struct PopupRuntime {
  let windowHost: any PopupWindowHosting
  let expiryScheduler: any PopupExpiryScheduling

  static func live() -> PopupRuntime {
    PopupRuntime(
      windowHost: AppKitPopupWindowHost(),
      expiryScheduler: ContinuousPopupExpiryScheduler()
    )
  }
}

@MainActor
protocol PopupWindowHosting: AnyObject {
  var visibleOrders: [UInt64] { get }
  func present(
    state: PopupCardState,
    cardFrame: CGRect,
    localization: LocalizationController,
    reduceMotion: ReduceMotionObserver,
    animated: Bool
  )
  func updateFrames(_ frames: [UInt64: CGRect], animated: Bool, duration: TimeInterval)
  func dismiss(order: UInt64, animated: Bool)
  func dismissAllImmediately()
}

@MainActor
final class AppKitPopupWindowHost: PopupWindowHosting {
  private(set) var panels: [UInt64: PopupPanel] = [:]
  private var dismissing: Set<UInt64> = []

  var visibleOrders: [UInt64] {
    panels.keys.filter { !dismissing.contains($0) }
  }

  func present(
    state: PopupCardState,
    cardFrame: CGRect,
    localization: LocalizationController,
    reduceMotion: ReduceMotionObserver,
    animated: Bool
  ) {
    let order = state.order
    if let existing = panels[order] {
      existing.orderOut(nil)
      panels.removeValue(forKey: order)
      dismissing.remove(order)
    }
    let targetFrame = PopupStackLayout.panelFrame(for: cardFrame)
    let startFrame =
      animated
      ? targetFrame.offsetBy(dx: PopupLayoutMetrics.enterOffsetX, dy: 0)
      : targetFrame
    let panel = PopupPanel(frame: startFrame)
    let hosting = PopupHostingView(
      rootView: PopupCardView(
        state: state,
        localization: localization,
        reduceMotion: reduceMotion
      ))
    hosting.sizingOptions = []
    hosting.autoresizingMask = [.width, .height]
    hosting.onHoverChanged = { [weak state] hovered in
      state?.isHovered = hovered
    }
    panel.contentView = hosting
    hosting.frame = NSRect(origin: .zero, size: targetFrame.size)
    panels[order] = panel

    guard animated else {
      panel.alphaValue = 1
      panel.orderFrontRegardless()
      panel.invalidateShadow()
      return
    }
    animateEnter(panel: panel, hosting: hosting, targetFrame: targetFrame)
  }

  private func animateEnter(
    panel: PopupPanel, hosting: PopupHostingView<PopupCardView>, targetFrame: CGRect
  ) {
    panel.alphaValue = 0
    panel.orderFrontRegardless()
    hosting.wantsLayer = true
    if let layer = hosting.layer {
      let bounds =
        layer.bounds.isEmpty
        ? CGRect(origin: .zero, size: targetFrame.size)
        : layer.bounds
      let scale = CABasicAnimation(keyPath: "transform")
      scale.fromValue = NSValue(
        caTransform3D: Self.centeredScaleTransform(
          bounds: bounds, anchorPoint: layer.anchorPoint, scale: 0.98))
      scale.toValue = NSValue(caTransform3D: CATransform3DIdentity)
      scale.duration = PopupLayoutMetrics.enterDuration
      scale.timingFunction = Self.easeOutCurve
      layer.add(scale, forKey: "popupEnterScale")
    }
    NSAnimationContext.runAnimationGroup { context in
      context.duration = PopupLayoutMetrics.enterDuration
      context.timingFunction = Self.easeOutCurve
      panel.animator().setFrame(targetFrame, display: true)
      panel.animator().alphaValue = 1
    } completionHandler: {
      MainActor.assumeIsolated {
        panel.invalidateShadow()
      }
    }
  }

  static func centeredScaleTransform(
    bounds: CGRect, anchorPoint: CGPoint, scale: CGFloat
  ) -> CATransform3D {
    let anchor = CGPoint(
      x: bounds.minX + anchorPoint.x * bounds.width,
      y: bounds.minY + anchorPoint.y * bounds.height
    )
    let translation = CATransform3DMakeTranslation(
      (1 - scale) * (bounds.midX - anchor.x),
      (1 - scale) * (bounds.midY - anchor.y),
      0
    )
    return CATransform3DConcat(
      CATransform3DMakeScale(scale, scale, 1), translation)
  }

  func updateFrames(
    _ frames: [UInt64: CGRect], animated: Bool, duration: TimeInterval
  ) {
    var targets: [(panel: PopupPanel, frame: CGRect)] = []
    for order in frames.keys.sorted() {
      guard let cardFrame = frames[order],
        let panel = panels[order],
        !dismissing.contains(order)
      else { continue }
      let targetFrame = PopupStackLayout.panelFrame(for: cardFrame)
      targets.append((panel, targetFrame))
      if !animated {
        panel.setFrame(targetFrame, display: true)
        panel.invalidateShadow()
      }
    }
    guard animated, !targets.isEmpty else { return }
    let animatedPanels = targets.map(\.panel)
    NSAnimationContext.runAnimationGroup { context in
      context.duration = duration
      context.timingFunction = Self.easeOutCurve
      for target in targets {
        target.panel.animator().setFrame(target.frame, display: true)
      }
    } completionHandler: {
      MainActor.assumeIsolated {
        for panel in animatedPanels {
          panel.invalidateShadow()
        }
      }
    }
  }

  func dismiss(order: UInt64, animated: Bool) {
    guard let panel = panels[order], !dismissing.contains(order) else { return }
    guard animated else {
      panels.removeValue(forKey: order)
      panel.orderOut(nil)
      panel.invalidateShadow()
      return
    }
    dismissing.insert(order)
    let targetFrame = panel.frame.offsetBy(dx: PopupLayoutMetrics.exitOffsetX, dy: 0)
    NSAnimationContext.runAnimationGroup { context in
      context.duration = PopupLayoutMetrics.exitDuration
      context.timingFunction = CAMediaTimingFunction(name: .easeOut)
      panel.animator().setFrame(targetFrame, display: true)
      panel.animator().alphaValue = 0
    } completionHandler: {
      MainActor.assumeIsolated {
        if self.panels[order] === panel {
          self.panels.removeValue(forKey: order)
        }
        self.dismissing.remove(order)
        panel.orderOut(nil)
        panel.invalidateShadow()
      }
    }
  }

  func dismissAllImmediately() {
    for panel in panels.values {
      panel.orderOut(nil)
      panel.invalidateShadow()
    }
    panels.removeAll()
    dismissing.removeAll()
  }

  private static let easeOutCurve = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
}
