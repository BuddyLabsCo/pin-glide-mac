import SwiftUI

struct SettingsAIExtractionSlot: View {
  @Environment(LocalizationController.self) private var localization

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(localization.localized("ai.toggle"))
        .font(PinGlideTypography.bodyEmphasized)
        .foregroundStyle(PinGlideColor.textPrimary)
      Text(localization.localized("ai.disclosure"))
        .font(PinGlideTypography.secondary)
        .foregroundStyle(PinGlideColor.textSecondary)
    }
    .padding(20)
    .frame(width: 484, height: 180, alignment: .topLeading)
  }
}
