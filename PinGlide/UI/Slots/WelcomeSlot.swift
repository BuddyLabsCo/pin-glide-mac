import SwiftUI

struct WelcomeSlot: View {
  let localization: LocalizationController
  let reduceMotion: ReduceMotionObserver
  var onGetStarted: (() -> Void)?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      WelcomeIllustrationView(
        localization: localization,
        reduceMotion: reduceMotion.reduceMotion
      )
      Spacer(minLength: 0)
      VStack(alignment: .leading, spacing: 8) {
        Text(localization.localized("welcome.headline"))
          .font(PinGlideTypography.headline)
          .tracking(-0.52)
          .foregroundStyle(PinGlideColor.textPrimary)
          .fixedSize(horizontal: false, vertical: true)
        Text(localization.localized("welcome.subhead"))
          .font(PinGlideTypography.lead)
          .foregroundStyle(PinGlideColor.textSecondary)
          .lineSpacing(3)
          .frame(maxWidth: 372, alignment: .leading)
          .fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      Spacer(minLength: 0)
      HStack {
        PinGlideButton(
          title: localization.localized("welcome.get_started"),
          kind: .primary
        ) {
          onGetStarted?()
        }
        .accessibilityIdentifier("welcome.get_started")
        Spacer(minLength: 0)
      }
    }
    .padding(.horizontal, 20)
    .padding(.top, 18)
    .padding(.bottom, 18)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}
