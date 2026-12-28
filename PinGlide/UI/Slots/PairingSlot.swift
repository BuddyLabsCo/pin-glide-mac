import SwiftUI

enum PairingSlotMode: Equatable, Sendable {
  case enrollment
  case addSender
  case recoverReceiver
}

struct PairingSlot: View {
  let localization: LocalizationController
  let mode: PairingSlotMode

  private var titleKey: String {
    switch mode {
    case .enrollment: return "pairing.title"
    case .addSender: return "pairing.add_device_title"
    case .recoverReceiver: return "pairing.recover_title"
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(localization.localized(titleKey))
        .font(PinGlideTypography.title)
        .foregroundStyle(PinGlideColor.textPrimary)
      Text(localization.localized("pairing.stage.preparing_qr"))
        .font(PinGlideTypography.body)
        .foregroundStyle(PinGlideColor.textSecondary)
      Spacer()
    }
    .padding(24)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}
