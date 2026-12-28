import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  private var client: LiveReceiverCoreClient?
  private var coordinator: MainRouteCoordinator?
  private var settingsStore: HostSettingsStore?

  func applicationDidFinishLaunching(_ notification: Notification) {
    launchLive()
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    false
  }

  func applicationWillTerminate(_ notification: Notification) {
    client?.stop()
  }

  private func launchLive() {
    NSApp.setActivationPolicy(.regular)
    do {
      let paths = StoragePaths.default()
      try paths.ensureDirectory()
      let store = HostSettingsStore(paths: paths)
      let loaded = store.load()
      settingsStore = store
      let localization = LocalizationController(preference: loaded.settings.language)
      let protector = KeychainSecretProtector.makeDefault()
      try? protector.prewarm()
      let client = try LiveReceiverCoreClient(
        storageDirectory: paths.applicationSupportDirectory,
        secretProtector: protector
      )
      self.client = client
      let reception = try client.startReceiver()
      let route = Self.initialRoute(
        registration: client.receiverRegistration().snapshot(),
        operation: client.pairingOperation(),
        reception: reception
      )
      let coordinator = MainRouteCoordinator(
        route: route,
        localization: localization,
        client: client,
        reception: reception
      )
      self.coordinator = coordinator
      coordinator.showMain()
    } catch {
      NSLog("Pin Glide startup failed: \(error)")
      NSApp.setActivationPolicy(.accessory)
    }
  }

  static func initialRoute(
    registration: RegistrationSnapshot,
    operation: (any PairingOperationHandle)?,
    reception: ReceptionStart?
  ) -> MainRoute {
    if let operation = operation ?? reception?.operation {
      return operation.pairingMode.route
    }
    if let reception, case .pendingEnrollment(let recovering) = reception.startup {
      return recovering ? .recoverReceiver : .pairing
    }
    return registration.status == .unregistered ? .welcome : .devices
  }
}

@MainActor
final class TestingAppDelegate: NSObject, NSApplicationDelegate {
  func applicationDidFinishLaunching(_ notification: Notification) {
    // Test hosting boots without live Core, Menu Bar, hotkeys, or single-instance locking.
  }
}
