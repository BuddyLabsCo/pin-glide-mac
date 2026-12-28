import SwiftUI

struct SettingsRootView: View {
  let tab: SettingsTab

  var body: some View {
    switch tab {
    case .general:
      SettingsGeneralSlot()
    case .aiExtraction:
      SettingsAIExtractionSlot()
    }
  }
}
