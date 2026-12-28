import SwiftUI

struct SettingsGeneralSlot: View {
  @Environment(LocalizationController.self) private var localization

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(localization.localized("settings.language.label"))
        .font(PinGlideTypography.sectionLabel)
        .foregroundStyle(PinGlideColor.textSecondary)
      Text(localization.localized("settings.launch_at_login"))
        .font(PinGlideTypography.body)
        .foregroundStyle(PinGlideColor.textPrimary)
      Text(localization.localized("settings.shortcut.label"))
        .font(PinGlideTypography.body)
        .foregroundStyle(PinGlideColor.textPrimary)
      Text(localization.localized("settings.popup_display.label"))
        .font(PinGlideTypography.body)
        .foregroundStyle(PinGlideColor.textPrimary)
      Text(localization.localized("settings.popup_duration.label"))
        .font(PinGlideTypography.body)
        .foregroundStyle(PinGlideColor.textPrimary)
    }
    .padding(20)
    .frame(width: 484, height: 280, alignment: .topLeading)
  }
}
