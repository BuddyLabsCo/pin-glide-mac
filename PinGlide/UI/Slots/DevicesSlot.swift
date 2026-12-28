import SwiftUI

struct DevicesSlot: View {
  let localization: LocalizationController

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(localization.localized("main.paired_devices"))
        .font(PinGlideTypography.sectionLabel)
        .foregroundStyle(PinGlideColor.textSecondary)
      Text(localization.localized("main.pair_new_device"))
        .font(PinGlideTypography.bodyEmphasized)
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        .background(
          PinGlideColor.brand,
          in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
      Spacer()
    }
    .padding(20)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}
