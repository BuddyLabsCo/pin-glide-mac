import AppKit
import SwiftUI

struct PopupCardBackdrop: View {
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: PinGlideRadius.popup, style: .continuous)
    if #available(macOS 26.0, *) {
      PinGlideColor.popupBackground
        .opacity(0.68)
        .glassEffect(.regular, in: shape)
        .overlay { PopupCardSheen() }
    } else {
      ZStack {
        PinGlideVisualEffectView(
          material: PinGlideSurfaceMaterial.liquidGlassPopup.fallbackEffectMaterial,
          blendingMode: .behindWindow
        )
        PinGlideColor.windowBackgroundTint
      }
      .clipShape(shape)
    }
  }
}

private struct PopupCardSheen: View {
  var body: some View {
    LinearGradient(
      colors: [
        PinGlideColor.popupSheenStart,
        PinGlideColor.popupSheenMid,
        PinGlideColor.popupSheenEnd,
      ],
      startPoint: UnitPoint(x: 0.1, y: 0),
      endPoint: UnitPoint(x: 0.9, y: 1)
    )
    .clipShape(RoundedRectangle(cornerRadius: PinGlideRadius.popup, style: .continuous))
    .allowsHitTesting(false)
  }
}

struct PopupCardBorderOverlay: View {
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: PinGlideRadius.popup, style: .continuous)
    if #available(macOS 26.0, *) {
      shape
        .strokeBorder(PinGlideColor.popupGlassBorder, lineWidth: 1)
        .overlay {
          shape
            .inset(by: 0.5)
            .strokeBorder(
              LinearGradient(
                colors: [
                  PinGlideColor.popupSpecularTop,
                  Color.clear,
                  Color.clear,
                  PinGlideColor.popupSpecularBottom,
                ],
                startPoint: .top,
                endPoint: .bottom
              ),
              lineWidth: 1
            )
        }
        .allowsHitTesting(false)
    } else {
      shape
        .strokeBorder(PinGlideColor.popupVibrancyBorder, lineWidth: 1)
        .allowsHitTesting(false)
    }
  }
}
