import AppKit
import SwiftUI

struct SettingsSectionCard<Content: View>: View {
  let content: Content

  init(@ViewBuilder content: () -> Content) {
    self.content = content()
  }

  var body: some View {
    VStack(spacing: 0) {
      content
    }
    .background(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .fill(PinGlideColor.cardBackground)
    )
    .overlay(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .stroke(PinGlideColor.cardBorder, lineWidth: 1)
    )
  }
}

struct SettingsRow<Content: View>: View {
  var showsDivider = true
  let content: Content

  init(showsDivider: Bool = true, @ViewBuilder content: () -> Content) {
    self.showsDivider = showsDivider
    self.content = content()
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      content
    }
    .padding(.vertical, 11)
    .padding(.horizontal, 14)
    .overlay(alignment: .bottom) {
      if showsDivider {
        Rectangle()
          .fill(PinGlideColor.separator)
          .frame(height: 1)
      }
    }
  }
}

struct SettingsRowMain<Label: View, Control: View>: View {
  let label: Label
  let control: Control

  init(@ViewBuilder label: () -> Label, @ViewBuilder control: () -> Control) {
    self.label = label()
    self.control = control()
  }

  var body: some View {
    HStack(alignment: .center, spacing: 12) {
      label
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(PinGlideColor.textPrimary)
        .frame(maxWidth: .infinity, alignment: .leading)
      control
    }
  }
}

struct SettingsInlineError: View {
  let message: String

  var body: some View {
    Text(message)
      .font(.system(size: 11.5))
      .foregroundStyle(PinGlideColor.dangerText)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
  }
}

@MainActor
final class ScreenAnchorResolver {
  weak var view: NSView?

  func resolve() -> (rect: CGRect, visibleFrame: CGRect?)? {
    guard let view, let window = view.window else { return nil }
    let windowRect = view.convert(view.bounds, to: nil)
    return (window.convertToScreen(windowRect), window.screen?.visibleFrame)
  }
}

struct ScreenAnchorView: NSViewRepresentable {
  let resolver: ScreenAnchorResolver

  func makeNSView(context: Context) -> NSView {
    let view = NSView()
    resolver.view = view
    return view
  }

  func updateNSView(_ nsView: NSView, context: Context) {
    resolver.view = nsView
  }
}

private struct SettingsHeightPreferenceKey: PreferenceKey {
  static var defaultValue: CGFloat { 0 }

  static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
    value = max(value, nextValue())
  }
}

private struct SettingsHeightReportingModifier: ViewModifier {
  @Environment(\.settingsContentHeightReporter) private var reporter

  func body(content: Content) -> some View {
    let report = reporter
    return
      content
      .background(
        GeometryReader { proxy in
          Color.clear.preference(
            key: SettingsHeightPreferenceKey.self,
            value: ceil(proxy.size.height)
          )
        }
      )
      .onPreferenceChange(SettingsHeightPreferenceKey.self) { height in
        guard height > 0 else { return }
        Task { @MainActor in
          report(height)
        }
      }
  }
}

extension View {
  func reportsSettingsHeight() -> some View {
    modifier(SettingsHeightReportingModifier())
  }
}
