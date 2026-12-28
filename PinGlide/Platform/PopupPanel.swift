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
  private var hoverTrackingArea: NSTrackingArea?

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
    true
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let hoverTrackingArea {
      removeTrackingArea(hoverTrackingArea)
    }
    let area = NSTrackingArea(
      rect: bounds,
      options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self,
      userInfo: nil
    )
    addTrackingArea(area)
    hoverTrackingArea = area
  }

  override func mouseEntered(with event: NSEvent) {
    onHoverChanged?(true)
  }

  override func mouseExited(with event: NSEvent) {
    onHoverChanged?(false)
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
  private var panels: [UInt64: PopupPanel] = [:]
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
    hosting.frame = NSRect(origin: .zero, size: targetFrame.size)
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
    panel.alphaValue = 0
    panel.orderFrontRegardless()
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
