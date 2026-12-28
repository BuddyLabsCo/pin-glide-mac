import AppKit
import SwiftUI

struct PinGlideWindowBackdrop: View {
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    GeometryReader { proxy in
      let diameter = max(proxy.size.width, proxy.size.height)
      ZStack {
        LinearGradient(
          colors: colorScheme == .dark
            ? [hex(0x0B181B), hex(0x101D2B), hex(0x0A1B1B)]
            : [hex(0xCDE7E5), hex(0xDCEEF5), hex(0xD7EBE2)],
          startPoint: .topLeading,
          endPoint: .bottomTrailing
        )
        if colorScheme == .dark {
          RadialGradient(
            colors: [hex(0x0F4C48), .clear], center: UnitPoint(x: 0.20, y: 0.24),
            startRadius: 0, endRadius: diameter * 0.55)
          RadialGradient(
            colors: [hex(0x16355E), .clear], center: UnitPoint(x: 0.82, y: 0.20),
            startRadius: 0, endRadius: diameter * 0.52)
          RadialGradient(
            colors: [hex(0x103B3A), .clear], center: UnitPoint(x: 0.58, y: 0.84),
            startRadius: 0, endRadius: diameter * 0.55)
          hex(0x123132).opacity(0.92)
        } else {
          RadialGradient(
            colors: [hex(0xB8E8DC), .clear], center: UnitPoint(x: 0.18, y: 0.22),
            startRadius: 0, endRadius: diameter * 0.55)
          RadialGradient(
            colors: [hex(0xB9DAF7), .clear], center: UnitPoint(x: 0.84, y: 0.18),
            startRadius: 0, endRadius: diameter * 0.52)
          RadialGradient(
            colors: [hex(0xD9EFE6), .clear], center: UnitPoint(x: 0.62, y: 0.86),
            startRadius: 0, endRadius: diameter * 0.55)
          RadialGradient(
            colors: [hex(0xCBE3F4), .clear], center: UnitPoint(x: 0.15, y: 0.88),
            startRadius: 0, endRadius: diameter * 0.50)
          hex(0xE8FBF6).opacity(0.78)
        }
      }
    }
    .ignoresSafeArea()
  }

  private func hex(_ value: UInt32) -> Color {
    Color(
      red: Double((value >> 16) & 0xFF) / 255,
      green: Double((value >> 8) & 0xFF) / 255,
      blue: Double(value & 0xFF) / 255
    )
  }
}

struct MainTitlebar: View {
  let localization: LocalizationController
  var showsSettingsGear = false
  var onOpenSettings: (() -> Void)?

  var body: some View {
    ZStack(alignment: .leading) {
      TitlebarDragArea()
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
          .accessibilityIdentifier("main.settings")
        }
      }
      .padding(.leading, 78)
      .padding(.trailing, 8)
    }
    .frame(height: 44)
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
