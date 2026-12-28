import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  private var client: LiveReceiverCoreClient?
  private var coordinator: MainRouteCoordinator?
  private var settingsStore: HostSettingsStore?

  func applicationDidFinishLaunching(_ notification: Notification) {
    #if DEBUG
      let arguments = ProcessInfo.processInfo.arguments
      if let fixture = UIFixtureConfiguration.parse(arguments: arguments) {
        launchFixture(fixture)
        return
      }
    #endif
    launchLive()
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    false
  }

  func applicationWillTerminate(_ notification: Notification) {
    client?.stop()
  }

  #if DEBUG
    private func launchFixture(_ fixture: UIFixtureConfiguration) {
      NSApp.setActivationPolicy(.regular)
      NSApp.appearance = NSAppearance(
        named: fixture.appearance == .dark ? .darkAqua : .aqua)
      let localization = LocalizationController(
        preference: fixture.language == .chinese ? .chinese : .english,
        bundle: .main,
        notificationCenter: NotificationCenter(),
        preferredLanguages: { [fixture.language.localeIdentifier] }
      )
      let reduceMotion = ReduceMotionObserver(
        notificationCenter: NotificationCenter(),
        provider: { fixture.reduceMotion }
      )
      let client = UIFixtureReceiverCoreClient(fixture: fixture)
      let coordinator = MainRouteCoordinator(
        route: fixture.route,
        localization: localization,
        reduceMotion: reduceMotion,
        client: client
      )
      self.coordinator = coordinator
      coordinator.showMain(route: fixture.route)
      NSApp.activate(ignoringOtherApps: true)
      if let flow = coordinator.flow, fixture.progress != nil {
        switch fixture.mode {
        case .enrollment:
          flow.startEnrollment()
        case .addSender:
          flow.startAddSender()
        case .recoverReceiver:
          flow.startRecoverReceiver()
        }
        if let draft = fixture.nameDraft {
          flow.setNameDraft(draft)
          flow.submitSenderName()
        }
      }
      scheduleFixtureSnapshotIfRequested(coordinator: coordinator)
    }

    private func scheduleFixtureSnapshotIfRequested(coordinator: MainRouteCoordinator) {
      let arguments = ProcessInfo.processInfo.arguments
      guard
        let path = arguments.first(where: { $0.hasPrefix("--ui-fixture-snapshot=") })?
          .split(separator: "=", maxSplits: 1).last.map(String.init)
      else { return }
      let phase = arguments.first(where: { $0.hasPrefix("--ui-fixture-snapshot-phase=") })?
        .split(separator: "=", maxSplits: 1).last.flatMap { Double($0) }
      let delay: TimeInterval
      if let phase {
        var delta = phase - WelcomeIllustrationTiming.phase(at: Date())
        if delta <= 0 { delta += 1 }
        delay = delta * WelcomeIllustrationTiming.loopDuration
      } else {
        delay = 0.2
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
        if let window = coordinator.mainWindowController.window {
          let root = window.contentView?.superview ?? window.contentView
          if let root, let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) {
            root.cacheDisplay(in: root.bounds, to: rep)
            if let data = rep.representation(using: .png, properties: [:]) {
              try? data.write(to: URL(fileURLWithPath: path))
            }
          }
        }
        NSApp.terminate(nil)
      }
    }
  #endif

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
      let reception = try? client.startReceiver()
      let coordinator = MainRouteCoordinator(localization: localization, client: client)
      self.coordinator = coordinator
      let route = initialRoute(
        registration: client.receiverRegistration().snapshot(),
        operation: client.pairingOperation(),
        reception: reception
      )
      coordinator.showMain(route: route)
    } catch {
      NSLog("Pin Glide startup failed: \(error)")
      NSApp.setActivationPolicy(.accessory)
    }
  }

  private func initialRoute(
    registration: RegistrationSnapshot,
    operation: (any PairingOperationHandle)?,
    reception: ReceptionStart?
  ) -> MainRoute {
    if let operation {
      if operation.recoveringReceiver() { return .recoverReceiver }
      if operation.addingSender() { return .addSender }
      return .pairing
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
