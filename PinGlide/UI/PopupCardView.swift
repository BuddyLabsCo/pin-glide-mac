import AppKit
import SwiftUI

struct PopupCardView: View {
  let state: PopupCardState
  let localization: LocalizationController
  let reduceMotion: ReduceMotionObserver

  var body: some View {
    let reduce = reduceMotion.reduceMotion
    ZStack(alignment: .topLeading) {
      card(reduceMotion: reduce)
        .offset(
          x: PopupLayoutMetrics.closeButtonOverhang,
          y: PopupLayoutMetrics.closeButtonOverhang
        )
      closeButton(reduceMotion: reduce)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .allowsHitTesting(!state.isDismissing)
  }

  private func card(reduceMotion: Bool) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      header(reduceMotion: reduceMotion)
        .frame(height: PopupLayoutMetrics.headerHeight)
      otpSection(reduceMotion: reduceMotion)
      PopupBodyScrollView(
        text: state.body,
        width: PopupCardHeightCalculator.bodyWidth,
        height: state.bodyHeight,
        onTap: { state.onDismiss?() }
      )
      .frame(
        width: PopupCardHeightCalculator.bodyWidth,
        height: state.bodyHeight,
        alignment: .topLeading
      )
      .padding(.top, PopupLayoutMetrics.sectionSpacing)
      footer
        .frame(height: PopupLayoutMetrics.footerHeight)
        .padding(.top, PopupLayoutMetrics.sectionSpacing)
    }
    .padding(.top, PopupLayoutMetrics.topPadding)
    .padding(.leading, PopupLayoutMetrics.horizontalPadding)
    .padding(.trailing, PopupLayoutMetrics.horizontalPadding)
    .padding(.bottom, PopupLayoutMetrics.bottomPadding)
    .frame(width: PopupLayoutMetrics.cardWidth, alignment: .topLeading)
    .background {
      PopupCardBackdrop()
        .contentShape(
          RoundedRectangle(cornerRadius: PinGlideRadius.popup, style: .continuous)
        )
        .onTapGesture { state.onDismiss?() }
    }
    .clipShape(RoundedRectangle(cornerRadius: PinGlideRadius.popup, style: .continuous))
    .overlay { PopupCardBorderOverlay() }
    .animation(otpAnimation(reduceMotion: reduceMotion), value: state.otp)
  }

  private func otpAnimation(reduceMotion: Bool) -> Animation? {
    reduceMotion
      ? nil
      : .timingCurve(0.22, 1, 0.36, 1, duration: PopupLayoutMetrics.otpExpandDuration)
  }

  private func header(reduceMotion: Bool) -> some View {
    HStack(spacing: 7) {
      Image(nsImage: NSApp.applicationIconImage)
        .resizable()
        .frame(width: 20, height: 20)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
      Text(localization.localized("product.name"))
        .font(.system(size: 12.5, weight: .semibold))
        .foregroundStyle(PinGlideColor.textPrimary)
        .lineLimit(1)
      Spacer(minLength: 8)
      if state.isExtracting {
        ExtractingIndicator(
          label: localization.localized("popup.extracting"),
          reduceMotion: reduceMotion
        )
        .transition(.opacity.combined(with: .offset(y: -3)))
      }
    }
    .contentShape(Rectangle())
    .onTapGesture { state.onDismiss?() }
    .animation(
      reduceMotion ? nil : .easeOut(duration: PopupLayoutMetrics.extractingFadeDuration),
      value: state.isExtracting
    )
  }

  private func otpSection(reduceMotion: Bool) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      otpCapsule(reduceMotion: reduceMotion)
        .padding(.top, PopupLayoutMetrics.sectionSpacing)
    }
    .frame(
      height: state.hasOtp ? PopupLayoutMetrics.otpSectionHeight(hasOtp: true) : 0,
      alignment: .top
    )
    .clipped()
    .allowsHitTesting(state.hasOtp)
    .accessibilityHidden(!state.hasOtp)
  }

  private func otpCapsule(reduceMotion: Bool) -> some View {
    let otp = state.otp ?? ""
    let reveal = state.hasOtp
    return ZStack(alignment: .leading) {
      RoundedRectangle(cornerRadius: PinGlideRadius.otpCapsule, style: .continuous)
        .fill(PinGlideColor.popupOtpBackground)
        .contentShape(
          RoundedRectangle(cornerRadius: PinGlideRadius.otpCapsule, style: .continuous)
        )
        .onTapGesture { state.onDismiss?() }
      RoundedRectangle(cornerRadius: PinGlideRadius.otpCapsule, style: .continuous)
        .strokeBorder(PinGlideColor.brandSoftBorder, lineWidth: 1)
        .allowsHitTesting(false)
      HStack(spacing: 10) {
        Text(otp)
          .font(PinGlideTypography.otp)
          .tracking(26 * 0.04)
          .lineLimit(1)
          .truncationMode(.tail)
          .foregroundStyle(PinGlideColor.textPrimary)
          .frame(maxWidth: .infinity, alignment: .leading)
          .help(otp)
          .onTapGesture { state.onDismiss?() }
          .opacity(reveal ? 1 : 0)
          .offset(y: reveal ? 0 : 6)
          .animation(
            reduceMotion
              ? nil
              : .timingCurve(0.22, 1, 0.36, 1, duration: 0.28).delay(0.06),
            value: reveal
          )
        CopyCodeButton(label: localization.localized("popup.copy_code")) {
          state.onCopyCode?()
        }
        .opacity(reveal ? 1 : 0)
        .offset(x: reveal ? 0 : 8)
        .animation(
          reduceMotion
            ? nil
            : .timingCurve(0.22, 1, 0.36, 1, duration: 0.26).delay(0.11),
          value: reveal
        )
        .layoutPriority(1)
      }
      .padding(.leading, 12)
      .padding(.trailing, 8)
      .frame(height: PopupLayoutMetrics.otpCapsuleHeight)
    }
    .frame(height: PopupLayoutMetrics.otpCapsuleHeight)
    .clipShape(RoundedRectangle(cornerRadius: PinGlideRadius.otpCapsule, style: .continuous))
  }

  private var footer: some View {
    HStack(spacing: 5) {
      Image(systemName: "iphone")
        .font(.system(size: 11))
        .foregroundStyle(PinGlideColor.textTertiary)
        .accessibilityHidden(true)
      Text(state.senderName)
        .font(.system(size: 11.5))
        .foregroundStyle(PinGlideColor.textTertiary)
        .lineLimit(1)
        .truncationMode(.tail)
        .help(state.senderName)
      Spacer(minLength: 0)
    }
    .contentShape(Rectangle())
    .onTapGesture { state.onDismiss?() }
  }

  private func closeButton(reduceMotion: Bool) -> some View {
    Button {
      state.onDismiss?()
    } label: {
      Image(systemName: "xmark")
        .font(.system(size: 9, weight: .semibold))
        .foregroundStyle(PinGlideColor.popupCloseColor)
        .frame(
          width: PopupLayoutMetrics.closeButtonSize,
          height: PopupLayoutMetrics.closeButtonSize
        )
        .background(Circle().fill(PinGlideColor.popupCloseBackground))
        .overlay(Circle().strokeBorder(PinGlideColor.cardBorder, lineWidth: 1))
        .shadow(color: .black.opacity(0.16), radius: 4, x: 0, y: 2)
    }
    .buttonStyle(.plain)
    .opacity(state.isHovered ? 1 : 0)
    .scaleEffect(state.isHovered ? 1 : 0.86)
    .allowsHitTesting(state.isHovered)
    .animation(
      reduceMotion ? nil : .easeOut(duration: PopupLayoutMetrics.closeRevealDuration),
      value: state.isHovered
    )
    .accessibilityLabel(localization.localized("popup.dismiss"))
    .help(localization.localized("popup.dismiss"))
  }
}

private struct CopyCodeButton: View {
  let label: String
  let action: @MainActor () -> Void

  @State private var isHovered = false

  var body: some View {
    Button {
      action()
    } label: {
      Text(label)
        .font(.system(size: 12.5, weight: .semibold))
        .foregroundStyle(Color.white)
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 13)
        .frame(height: 30)
        .background(
          Capsule().fill(isHovered ? PinGlideColor.brandHover : PinGlideColor.brand)
        )
    }
    .buttonStyle(.plain)
    .onHover { isHovered = $0 }
    .accessibilityIdentifier("popup.copy_code")
  }
}

private struct ExtractingIndicator: View {
  let label: String
  let reduceMotion: Bool

  var body: some View {
    HStack(spacing: 6) {
      if reduceMotion {
        dots(time: nil)
      } else {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
          dots(time: timeline.date.timeIntervalSinceReferenceDate)
        }
      }
      Text(label)
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(PinGlideColor.brandText)
        .lineLimit(1)
    }
    .accessibilityElement(children: .combine)
    .accessibilityLabel(label)
  }

  private func dots(time: TimeInterval?) -> some View {
    HStack(spacing: 3) {
      ForEach(0..<3, id: \.self) { index in
        let pulse = Self.pulse(time: time, delay: Double(index) * 0.22)
        Circle()
          .fill(PinGlideColor.brandText)
          .frame(width: 4, height: 4)
          .opacity(pulse.opacity)
          .scaleEffect(pulse.scale)
      }
    }
  }

  private static func pulse(time: TimeInterval?, delay: TimeInterval) -> (
    opacity: Double, scale: CGFloat
  ) {
    guard let time else {
      return (0.55, 1)
    }
    let period = PopupLayoutMetrics.extractingDotPeriod
    var phase = (time - delay).truncatingRemainder(dividingBy: period)
    if phase < 0 {
      phase += period
    }
    let wave = 0.5 - 0.5 * cos(2 * Double.pi * phase / period)
    return (0.28 + 0.72 * wave, 0.9 + 0.25 * wave)
  }
}
