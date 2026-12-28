import SwiftUI

struct WelcomeSlot: View {
  let localization: LocalizationController
  let reduceMotion: ReduceMotionObserver

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(localization.localized("welcome.headline"))
        .font(PinGlideTypography.headline)
        .foregroundStyle(PinGlideColor.textPrimary)
      Text(localization.localized("welcome.subhead"))
        .font(PinGlideTypography.body)
        .foregroundStyle(PinGlideColor.textSecondary)
      Spacer()
      Text(localization.localized("welcome.get_started"))
        .font(PinGlideTypography.bodyEmphasized)
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(
          PinGlideColor.brand,
          in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
    }
    .padding(24)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}
