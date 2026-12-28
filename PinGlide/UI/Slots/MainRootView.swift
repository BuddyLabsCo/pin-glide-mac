import SwiftUI

struct MainRootView: View {
  let route: MainRoute
  let localization: LocalizationController
  let reduceMotion: ReduceMotionObserver

  var body: some View {
    switch route {
    case .welcome:
      WelcomeSlot(localization: localization, reduceMotion: reduceMotion)
    case .pairing:
      PairingSlot(localization: localization, mode: .enrollment)
    case .addSender:
      PairingSlot(localization: localization, mode: .addSender)
    case .recoverReceiver:
      PairingSlot(localization: localization, mode: .recoverReceiver)
    case .devices:
      DevicesSlot(localization: localization)
    }
  }
}
