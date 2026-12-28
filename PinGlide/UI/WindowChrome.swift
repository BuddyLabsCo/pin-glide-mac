import AppKit
import SwiftUI

struct PinGlideWindowBackdrop: View {
  var body: some View {
    ZStack {
      PinGlideVisualEffectView(
        material: PinGlideSurfaceMaterial.windowBackground.fallbackEffectMaterial,
        blendingMode: .behindWindow
      )
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      PinGlideColor.windowBackgroundTint
    }
    .ignoresSafeArea()
  }
}

struct MainTitlebar: View {
  static let height: CGFloat = 44
  static let contentHeight: CGFloat = 40

  let localization: LocalizationController
  var showsSettingsGear = false
  var onOpenSettings: (() -> Void)?

  var body: some View {
    ZStack(alignment: .topLeading) {
      TitlebarDragArea()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      HStack(spacing: 7) {
        Image(nsImage: NSApp.applicationIconImage)
          .resizable()
          .frame(width: 20, height: 20)
          .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        Text(localization.localized("product.name"))
          .font(.system(size: 13.5, weight: .semibold))
          .foregroundStyle(PinGlideColor.textPrimary)
          .lineLimit(1)
        Spacer(minLength: 0)
        if showsSettingsGear, let onOpenSettings {
          Button(action: onOpenSettings) {
            Image(systemName: "gearshape")
              .font(.system(size: 14, weight: .medium))
              .foregroundStyle(PinGlideColor.textSecondary)
              .frame(width: 28, height: 28)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel(localization.localized("settings.title"))
          .help(localization.localized("settings.title"))
          .accessibilityIdentifier("main.settings")
        }
      }
      .padding(.leading, 78)
      .padding(.trailing, 8)
      .frame(height: Self.contentHeight)
    }
    .frame(height: Self.height)
    .background(PinGlideColor.titlebarBackground)
    .overlay(alignment: .bottom) {
      Rectangle()
        .fill(PinGlideColor.separator)
        .frame(height: 1)
    }
  }
}

struct TitlebarDragArea: NSViewRepresentable {
  func makeNSView(context: Context) -> TitlebarDragView {
    TitlebarDragView()
  }

  func updateNSView(_ nsView: TitlebarDragView, context: Context) {}
}

final class TitlebarDragView: NSView {
  override func mouseDown(with event: NSEvent) {
    window?.performDrag(with: event)
  }
}
