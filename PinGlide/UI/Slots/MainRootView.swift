import SwiftUI

struct MainRootView: View {
  let route: MainRoute
  let localization: LocalizationController
  let reduceMotion: ReduceMotionObserver
  var flow: MainFlowModel?
  var onOpenSettings: (() -> Void)?

  var body: some View {
    ZStack {
      PinGlideWindowBackdrop()
      VStack(spacing: 0) {
        MainTitlebar(
          localization: localization,
          showsSettingsGear: route == .devices,
          onOpenSettings: onOpenSettings
        )
        content
      }
    }
    .ignoresSafeArea()
    .environment(localization)
    .environment(reduceMotion)
  }

  @ViewBuilder
  private var content: some View {
    switch route {
    case .welcome:
      WelcomeSlot(
        localization: localization,
        reduceMotion: reduceMotion,
        onGetStarted: {
          flow?.startEnrollment()
        })
    case .pairing:
      PairingSlot(
        localization: localization,
        mode: .enrollment,
        reduceMotion: reduceMotion,
        flow: flow)
    case .addSender:
      PairingSlot(
        localization: localization,
        mode: .addSender,
        reduceMotion: reduceMotion,
        flow: flow)
    case .recoverReceiver:
      PairingSlot(
        localization: localization,
        mode: .recoverReceiver,
        reduceMotion: reduceMotion,
        flow: flow)
    case .devices:
      DevicesSlot(localization: localization)
    }
  }
}
