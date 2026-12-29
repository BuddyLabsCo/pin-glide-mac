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

    var height: CGFloat {
      switch self {
      case .primary, .secondary: return 32
      case .heroPrimary: return 36
      case .smallSecondary, .smallPrimary, .smallDanger: return 26
      }
    }

    var fontSize: CGFloat {
      switch self {
      case .smallSecondary, .smallPrimary, .smallDanger: return 12
      case .heroPrimary: return 13.5
      case .primary, .secondary: return 13
      }
    }

    var horizontalPadding: CGFloat {
      switch self {
      case .smallSecondary, .smallPrimary, .smallDanger: return 10
      case .primary, .secondary, .heroPrimary: return 14
      }
    }

    var radius: CGFloat {
      switch self {
      case .smallSecondary, .smallPrimary, .smallDanger: return 6
      case .primary, .secondary, .heroPrimary: return 8
      }
    }

    var usesWhiteForeground: Bool {
      switch self {
      case .primary, .heroPrimary, .smallPrimary, .smallDanger: return true
      case .secondary, .smallSecondary: return false
      }
    }

    var hasBorder: Bool {
      switch self {
      case .secondary, .smallSecondary: return true
      case .primary, .heroPrimary, .smallPrimary, .smallDanger: return false
      }
    }

    var expandsWidth: Bool {
      self == .heroPrimary
    }
  }

  let title: String
  var kind: Kind = .primary
  let action: () -> Void

  @Environment(\.isEnabled) private var isEnabled
  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      Text(title)
        .font(.system(size: kind.fontSize, weight: .semibold))
        .foregroundStyle(foregroundColor)
        .lineLimit(1)
        .padding(.horizontal, kind.horizontalPadding)
        .frame(maxWidth: kind.expandsWidth ? .infinity : nil)
        .frame(height: kind.height)
        .background(
          backgroundColor,
          in: RoundedRectangle(cornerRadius: kind.radius, style: .continuous)
        )
        .overlay(
          RoundedRectangle(cornerRadius: kind.radius, style: .continuous)
            .stroke(borderColor, lineWidth: kind.hasBorder ? 1 : 0)
        )
        .contentShape(RoundedRectangle(cornerRadius: kind.radius, style: .continuous))
        .opacity(isEnabled ? 1 : 0.48)
    }
    .buttonStyle(PinGlideButtonPressStyle())
    .onHover { isHovered = $0 }
  }

  private var showsHover: Bool {
    isHovered && isEnabled
  }

  private var foregroundColor: Color {
    kind.usesWhiteForeground ? .white : PinGlideColor.textPrimary
  }

  private var backgroundColor: Color {
    switch kind {
    case .primary, .heroPrimary, .smallPrimary:
      return showsHover ? PinGlideColor.brandHover : PinGlideColor.brand
    case .smallDanger:
      return showsHover ? PinGlideColor.dangerHover : PinGlideColor.dangerFill
    case .secondary, .smallSecondary:
      return showsHover
        ? PinGlideColor.secondaryButtonHover : PinGlideColor.secondaryButtonBackground
    }
  }

  private var borderColor: Color {
    kind.hasBorder ? PinGlideColor.secondaryButtonBorder : .clear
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
  func pinGlideInput(
    isInvalid: Bool,
    isFocused: Bool,
    font: Font = PinGlideTypography.body,
    trailingPadding: CGFloat = 10
  ) -> some View {
    let borderColor =
      isInvalid
      ? PinGlideColor.dangerText : (isFocused ? PinGlideColor.brand : PinGlideColor.inputBorder)
    let ringColor =
      isInvalid
      ? PinGlideColor.dangerSoft : (isFocused ? PinGlideColor.brandSoft : Color.clear)
    return
      self
      .textFieldStyle(.plain)
      .font(font)
      .foregroundStyle(PinGlideColor.textPrimary)
      .padding(.leading, 10)
      .padding(.trailing, trailingPadding)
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
  var isActive = true

  func makeNSView(context: Context) -> WindowCaretToEndView {
    WindowCaretToEndView()
  }

  func updateNSView(_ nsView: WindowCaretToEndView, context: Context) {
    if isActive {
      nsView.requestCaretToEnd(request)
    } else {
      nsView.cancel()
    }
  }

  static func dismantleNSView(_ nsView: WindowCaretToEndView, coordinator: ()) {
    nsView.cancel()
  }
}

final class WindowCaretToEndView: NSView {
  private var handledRequest = 0
  private var pendingRequest: Int?
  private var settleScheduled = false
  nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

  var hasPendingRequest: Bool {
    pendingRequest != nil
  }

  var activeObserverCount: Int {
    observers.count
  }

  deinit {
    Self.removeNotificationObservers(observers)
  }

  nonisolated private static func removeNotificationObservers(_ observers: [NSObjectProtocol]) {
    let center = NotificationCenter.default
    for observer in observers {
      center.removeObserver(observer)
    }
  }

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
    Self.removeNotificationObservers(observers)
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
