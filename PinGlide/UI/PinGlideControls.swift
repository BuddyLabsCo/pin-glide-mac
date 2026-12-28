import AppKit
import SwiftUI

struct PinGlideButton: View {
  enum Kind {
    case primary
    case secondary
    case smallSecondary
    case heroPrimary
    case smallPrimary
    case smallDanger
  }

  let title: String
  var kind: Kind = .primary
  let action: () -> Void

  @Environment(\.isEnabled) private var isEnabled
  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      Text(title)
        .font(.system(size: fontSize, weight: .semibold))
        .foregroundStyle(foregroundColor)
        .lineLimit(1)
        .padding(.horizontal, horizontalPadding)
        .frame(maxWidth: kind == .heroPrimary ? .infinity : nil)
        .frame(height: height)
        .background(backgroundColor, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: radius, style: .continuous)
            .stroke(borderColor, lineWidth: kind == .primary ? 0 : 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .opacity(isEnabled ? 1 : 0.48)
    }
    .buttonStyle(PinGlideButtonPressStyle())
    .onHover { isHovered = $0 && isEnabled }
  }

  private var height: CGFloat {
    switch kind {
    case .primary, .secondary: return 32
    case .heroPrimary: return 36
    case .smallSecondary, .smallPrimary, .smallDanger: return 26
    }
  }

  private var fontSize: CGFloat {
    switch kind {
    case .smallSecondary, .smallPrimary, .smallDanger: return 12
    case .heroPrimary: return 13.5
    default: return 13
    }
  }

  private var horizontalPadding: CGFloat {
    switch kind {
    case .smallSecondary, .smallPrimary, .smallDanger: return 10
    default: return 14
    }
  }

  private var radius: CGFloat {
    switch kind {
    case .smallSecondary, .smallPrimary, .smallDanger: return 6
    default: return 8
    }
  }

  private var foregroundColor: Color {
    switch kind {
    case .primary, .heroPrimary, .smallPrimary, .smallDanger: return .white
    case .secondary, .smallSecondary: return PinGlideColor.textPrimary
    }
  }

  private var backgroundColor: Color {
    switch kind {
    case .primary, .heroPrimary, .smallPrimary:
      return isHovered ? PinGlideColor.brandHover : PinGlideColor.brand
    case .smallDanger:
      return isHovered ? PinGlideColor.dangerHover : PinGlideColor.dangerFill
    case .secondary, .smallSecondary:
      return isHovered
        ? PinGlideColor.secondaryButtonHover : PinGlideColor.secondaryButtonBackground
    }
  }

  private var borderColor: Color {
    switch kind {
    case .primary, .heroPrimary, .smallPrimary, .smallDanger: return .clear
    case .secondary, .smallSecondary: return PinGlideColor.secondaryButtonBorder
    }
  }
}

struct PinGlideButtonPressStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed ? 0.985 : 1)
      .opacity(configuration.isPressed ? 0.92 : 1)
  }
}

extension View {
  func pinGlideInput(isInvalid: Bool, isFocused: Bool) -> some View {
    let borderColor =
      isInvalid
      ? PinGlideColor.dangerText : (isFocused ? PinGlideColor.brand : PinGlideColor.inputBorder)
    let ringColor =
      isInvalid
      ? PinGlideColor.dangerSoft : (isFocused ? PinGlideColor.brandSoft : Color.clear)
    return
      self
      .textFieldStyle(.plain)
      .font(PinGlideTypography.body)
      .foregroundStyle(PinGlideColor.textPrimary)
      .padding(.horizontal, 10)
      .frame(height: 30)
      .background(
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .fill(PinGlideColor.inputBackground)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .stroke(borderColor, lineWidth: 1)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .stroke(ringColor, lineWidth: 3)
          .padding(-3)
      )
      .focusEffectDisabled()
  }
}

/// Moves the caret to the end of the field editor in this view's own window.
struct WindowCaretToEndBridge: NSViewRepresentable {
  let request: Int

  func makeNSView(context: Context) -> WindowCaretToEndView {
    WindowCaretToEndView()
  }

  func updateNSView(_ nsView: WindowCaretToEndView, context: Context) {
    nsView.requestCaretToEnd(request)
  }

  static func dismantleNSView(_ nsView: WindowCaretToEndView, coordinator: ()) {
    nsView.cancel()
  }
}

final class WindowCaretToEndView: NSView {
  private var handledRequest = 0
  private var pendingRequest: Int?
  private var settleScheduled = false
  private var observers: [NSObjectProtocol] = []

  func requestCaretToEnd(_ request: Int) {
    guard request != handledRequest else { return }
    handledRequest = request
    pendingRequest = request
    installObservers()
    _ = applyCaret()
    scheduleSettle()
  }

  func cancel() {
    pendingRequest = nil
    removeObservers()
  }

  private func applyCaret() -> Bool {
    guard pendingRequest != nil else { return false }
    guard let window, window.isKeyWindow,
      let editor = window.firstResponder as? NSTextView
    else { return false }
    let length = (editor.string as NSString).length
    editor.setSelectedRange(NSRange(location: length, length: 0))
    return true
  }

  private func scheduleSettle() {
    guard !settleScheduled else { return }
    settleScheduled = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.settleScheduled = false
      guard self.pendingRequest != nil else { return }
      if self.applyCaret() {
        self.pendingRequest = nil
        self.removeObservers()
      }
    }
  }

  private func handleFocusChange() {
    _ = applyCaret()
    scheduleSettle()
  }

  private func installObservers() {
    guard observers.isEmpty else { return }
    let center = NotificationCenter.default
    if let window {
      observers.append(
        MainActorNotificationObserver.observe(
          center: center,
          name: NSWindow.didBecomeKeyNotification,
          object: window
        ) { [weak self] in
          self?.handleFocusChange()
        })
      observers.append(
        MainActorNotificationObserver.observe(
          center: center,
          name: NSWindow.didUpdateNotification,
          object: window
        ) { [weak self] in
          self?.handleFocusChange()
        })
    }
    observers.append(
      MainActorNotificationObserver.observe(
        center: center,
        name: NSControl.textDidBeginEditingNotification,
        object: nil
      ) { [weak self] in
        self?.handleFocusChange()
      })
  }

  private func removeObservers() {
    let center = NotificationCenter.default
    for observer in observers {
      center.removeObserver(observer)
    }
    observers.removeAll()
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    guard pendingRequest != nil else { return }
    if window == nil {
      cancel()
    } else {
      removeObservers()
      installObservers()
      handleFocusChange()
    }
  }
}
