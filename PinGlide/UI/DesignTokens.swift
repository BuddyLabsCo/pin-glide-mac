import AppKit
import SwiftUI

public enum PinGlideColor {
  public static let brand = adaptive(light: 0x006B60, dark: 0x138A7C)
  public static let brandHover = adaptive(light: 0x00584F, dark: 0x17A090)
  public static let brandPress = adaptive(light: 0x004941, dark: 0x0E7266)
  public static let brandText = adaptive(light: 0x006B60, dark: 0x45DBC9)
  public static let brandSoft = adaptive(
    light: 0x006B60, dark: 0x2DD4BF, lightAlpha: 0.11, darkAlpha: 0.15)
  public static let brandSoftBorder = adaptive(
    light: 0x006B60, dark: 0x2DD4BF, lightAlpha: 0.22, darkAlpha: 0.28)

  public static let dangerFill = adaptive(light: 0xC62828, dark: 0xD9382E)
  public static let dangerHover = adaptive(light: 0xB42323, dark: 0xC93026)
  public static let dangerText = adaptive(light: 0xC62828, dark: 0xFF6961)
  public static let dangerBorder = adaptive(
    light: 0xC62828, dark: 0xFF6961, lightAlpha: 0.25, darkAlpha: 0.30)
  public static let dangerSoft = adaptive(
    light: 0xC62828, dark: 0xFF6961, lightAlpha: 0.10, darkAlpha: 0.16)

  public static let warningText = adaptive(light: 0x9A5B13, dark: 0xFBBF24)
  public static let warningSoft = adaptive(
    light: 0xB4690E, dark: 0xFBBF24, lightAlpha: 0.13, darkAlpha: 0.16)

  public static let textPrimary = adaptive(light: 0x172724, dark: 0xEEF6F4)
  public static let textSecondary = adaptive(light: 0x536762, dark: 0xA2B8B3)
  public static let textTertiary = adaptive(light: 0x7B8E89, dark: 0x758C86)
  public static let separator = adaptive(
    light: 0x103028, dark: 0xFFFFFF, lightAlpha: 0.09, darkAlpha: 0.10)

  public static let cardBackground = adaptive(
    light: 0xFFFFFF, dark: 0x2C3735, lightAlpha: 0.86, darkAlpha: 0.76)
  public static let cardBorder = adaptive(
    light: 0x103028, dark: 0xFFFFFF, lightAlpha: 0.09, darkAlpha: 0.10)
  public static let inputBackground = adaptive(
    light: 0xFFFFFF, dark: 0x141B1A, darkAlpha: 0.84)
  public static let inputBorder = adaptive(
    light: 0x103028, dark: 0xFFFFFF, lightAlpha: 0.18, darkAlpha: 0.16)
  public static let editorFill = adaptive(
    light: 0x809691, dark: 0x809691, lightAlpha: 0.045, darkAlpha: 0.06)
  public static let secondaryButtonBackground = adaptive(
    light: 0xFFFFFF, dark: 0x3A4845, lightAlpha: 0.90, darkAlpha: 0.78)
  public static let secondaryButtonHover = adaptive(
    light: 0xECF5F2, dark: 0x465854, lightAlpha: 0.95, darkAlpha: 0.88)
  public static let secondaryButtonBorder = adaptive(
    light: 0x103028, dark: 0xFFFFFF, lightAlpha: 0.14, darkAlpha: 0.14)
  public static let stageFrameBackground = adaptive(
    light: 0xFFFFFF, dark: 0x2C3735, darkAlpha: 0.76)
  public static let titlebarBackground = adaptive(
    light: 0xF5F9F8, dark: 0x232C2B, lightAlpha: 0.72, darkAlpha: 0.74)
  public static let windowBackgroundTint = adaptive(
    light: 0xF7FAF9, dark: 0x1E2625, lightAlpha: 0.92, darkAlpha: 0.88)

  public static let popupBackground = adaptive(
    light: 0xFBFDFC, dark: 0x222C2B, lightAlpha: 0.86, darkAlpha: 0.84)
  public static let popupBorder = adaptive(
    light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.72, darkAlpha: 0.19)
  public static let popupOuterBorder = adaptive(
    light: 0x103028, dark: 0x000000, lightAlpha: 0.12, darkAlpha: 0.45)
  public static let popupCloseBackground = adaptive(
    light: 0xF4F7F6, dark: 0x303B39, lightAlpha: 0.94, darkAlpha: 0.95)
  public static let popupCloseColor = adaptive(light: 0x465B55, dark: 0xCFE0DC)
  public static let popupOtpBackground = adaptive(
    light: 0x006B60, dark: 0x2DD4BF, lightAlpha: 0.075, darkAlpha: 0.12)
  public static let popupGlassBorder = adaptive(
    light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.61, darkAlpha: 0.24)
  public static let popupVibrancyBorder = adaptive(
    light: 0x103028, dark: 0xFFFFFF, lightAlpha: 0.16, darkAlpha: 0.16)
  public static let popupSpecularTop = adaptive(
    light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.72, darkAlpha: 0.22)
  public static let popupSpecularBottom = adaptive(
    light: 0x000000, dark: 0x000000, lightAlpha: 0.04, darkAlpha: 0.25)
  public static let popupSheenStart = adaptive(
    light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.36, darkAlpha: 0.13)
  public static let popupSheenMid = adaptive(
    light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.05, darkAlpha: 0.02)
  public static let popupSheenEnd = adaptive(
    light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.16, darkAlpha: 0.06)

  private static func adaptive(
    light: UInt32,
    dark: UInt32,
    lightAlpha: CGFloat = 1,
    darkAlpha: CGFloat = 1
  ) -> Color {
    let lightColor = makeColor(hex: light, alpha: lightAlpha)
    let darkColor = makeColor(hex: dark, alpha: darkAlpha)
    return Color(
      nsColor: NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark ? darkColor : lightColor
      })
  }
  public static func fixed(_ hex: UInt32, opacity: CGFloat = 1) -> Color {
    Color(nsColor: makeColor(hex: hex, alpha: opacity))
  }

  public static func brandNSColor(for appearance: NSAppearance) -> NSColor {
    resolvedNSColor(light: 0x006B60, dark: 0x138A7C, appearance: appearance)
  }

  public static func textPrimaryNSColor() -> NSColor {
    NSColor(name: nil) { appearance in
      resolvedNSColor(light: 0x172724, dark: 0xEEF6F4, appearance: appearance)
    }
  }

  private static func resolvedNSColor(
    light: UInt32, dark: UInt32, appearance: NSAppearance
  ) -> NSColor {
    let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    return makeColor(hex: isDark ? dark : light, alpha: 1)
  }

  private static func makeColor(hex: UInt32, alpha: CGFloat) -> NSColor {
    let red = CGFloat((hex >> 16) & 0xFF) / 255
    let green = CGFloat((hex >> 8) & 0xFF) / 255
    let blue = CGFloat(hex & 0xFF) / 255
    return NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
  }
}

public enum PinGlideRadius {
  public static let popup: CGFloat = 22
  public static let otpCapsule: CGFloat = 13
  public static let displayFrame: CGFloat = 16
  public static let groupedList: CGFloat = 12
  public static let control: CGFloat = 9
}

public enum PinGlideTypography {
  public static let body = Font.system(size: 13)
  public static let lead = Font.system(size: 14)
  public static let bodyEmphasized = Font.system(size: 13, weight: .semibold)
  public static let secondary = Font.system(size: 12)
  public static let caption = Font.system(size: 11.5)
  public static let headline = Font.system(size: 26, weight: .bold)
  public static let title = Font.system(size: 15, weight: .semibold)
  public static let sectionLabel = Font.system(size: 12, weight: .semibold)
  public static let otp = Font.system(size: 26, weight: .bold, design: .monospaced)
  public static let tabularDigits = Font.system(size: 13, weight: .medium).monospacedDigit()
  public static let tabularMonospaced = Font.system(
    size: 13, weight: .medium, design: .monospaced
  ).monospacedDigit()
}
