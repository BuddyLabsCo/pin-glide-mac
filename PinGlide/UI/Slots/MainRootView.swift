import SwiftUI

struct MainRootView: View {
  let route: MainRoute
  let localization: LocalizationController
  let reduceMotion: ReduceMotionObserver
  var flow: MainFlowModel?
  var onOpenSettings: (() -> Void)?

  private var showsSettingsGear: Bool {
    guard route == .devices else { return false }
    return (flow?.registration.status ?? .registered) != .unregistered
  }

  var body: some View {
    ZStack {
      PinGlideWindowBackdrop()
      VStack(spacing: 0) {
        MainTitlebar(
          localization: localization,
          showsSettingsGear: showsSettingsGear,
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
        reduceMotion: reduceMotion,
        fallbackMode: .enrollment,
        flow: flow)
    case .addSender:
      PairingSlot(
        localization: localization,
        reduceMotion: reduceMotion,
        fallbackMode: .addSender,
        flow: flow)
    case .recoverReceiver:
      PairingSlot(
        localization: localization,
        reduceMotion: reduceMotion,
        fallbackMode: .recoverReceiver,
        flow: flow)
    case .devices:
      DevicesSlot(localization: localization, reduceMotion: reduceMotion, flow: flow)
    }
  }
}
