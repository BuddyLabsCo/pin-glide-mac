import SwiftUI

struct SettingsRootView: View {
  let tab: SettingsTab
  var generalSettings: GeneralSettingsModel?
  var aiExtractionSettings: AIExtractionSettingsModel?

  var body: some View {
    content
      .frame(width: 484, alignment: .topLeading)
      .background(PinGlideWindowBackdrop())
      .reportsSettingsHeight()
  }

  @ViewBuilder
  private var content: some View {
    switch tab {
    case .general:
      SettingsGeneralSlot(model: generalSettings)
    case .aiExtraction:
      SettingsAIExtractionSlot(model: aiExtractionSettings)
    }
  }
}
