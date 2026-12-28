import Foundation

struct CoreRuntime: Sendable {
  let client: any ReceiverCoreClient
  let connectivity: any ConnectivityControlling
  let sessionState: SessionStateProvider
  let teardown: @Sendable () -> Void
}

@MainActor
final class AppRuntimeController {
  typealias Dependencies = AppRuntimeDependencies

  private let dependencies: Dependencies
  private var storedCoordinator: MainRouteCoordinator?
  private let activationPolicyController: ActivationPolicyController
  private let loginItemRegistrar: LoginItemAutoRegistrar
  private(set) var statusBarController: StatusBarController?
  private(set) var mainMenuController: MainMenuController?
  private(set) var sessionLockMonitor: SessionLockMonitor?
  private(set) var connectivityMonitor: ConnectivityMonitor?
  private(set) var coreRuntime: CoreRuntime?
  private(set) var popupStackController: PopupStackController?
  private(set) var globalHotKeyController: GlobalHotKeyController?
  private var fallbackHotKeyController: GlobalHotKeyController?
  private var singleInstanceLock: SingleInstanceLock?
  private var activityToken: NSObjectProtocol?
  private var openMainObserver: NSObjectProtocol?
  private var pendingOpenMain = false
  private var isAcceptingCommands = true
  private var startupReception: ReceptionStart?
  private var hasStarted = false
  private var isTerminated = false

  init(dependencies: Dependencies) {
    self.dependencies = dependencies
    self.activationPolicyController = ActivationPolicyController(
      environment: dependencies.environment)
    self.loginItemRegistrar = LoginItemAutoRegistrar(
      store: dependencies.settingsStore, service: dependencies.loginItemService)
  }

  var coordinator: MainRouteCoordinator {
    if let storedCoordinator {
      return storedCoordinator
    }
    let coordinator = makeCoordinator()
    coordinator.onWindowVisibilityChange = { [weak self] in
      self?.syncActivationPolicy()
    }
    coordinator.onOpenSettingsRequest = { [weak self] in
      self?.openSettings()
    }
    storedCoordinator = coordinator
    return coordinator
  }

  var hasCreatedCoordinator: Bool {
    storedCoordinator != nil
  }

  func start() {
    guard !hasStarted else { return }
    hasStarted = true

    do {
      try dependencies.paths.ensureDirectory()
      switch try SingleInstanceLock.acquire(at: dependencies.paths.instanceLockFileURL) {
      case .acquired(let lock):
        singleInstanceLock = lock
      case .alreadyLocked(let ownerPID):
        handleSecondaryInstance(ownerPID: ownerPID)
        return
      }
    } catch {
      log("Failed to acquire instance lock: \(error)")
      return
    }

    let notificationName = InstanceScope.openMainNotificationName(
      for: dependencies.paths.applicationSupportDirectory)
    openMainObserver = MainActorNotificationObserver.observe(
      center: dependencies.distributedCenter,
      name: notificationName,
      object: nil
    ) { [weak self] in
      self?.handleReopen()
    }

    let loadResult = dependencies.settingsStore.load()
    dependencies.localization.setPreference(loadResult.settings.language)

    activityToken = dependencies.environment.beginActivity(
      options: [.userInitiatedAllowingIdleSystemSleep],
      reason: "Receive real-time SMS deliveries"
    )

    let core: CoreRuntime
    do {
      core = try dependencies.makeCore()
    } catch {
      log("Failed to start Receiver Core: \(error)")
      releaseStartupResources()
      return
    }
    coreRuntime = core
    loginItemRegistrar.schedule(executor: dependencies.loginItemExecutor)
    core.client.eventHandler = { [weak self] event in
      self?.handleCoreEvent(event)
    }

    installChrome()
    installPopupStackController(core: core)

    let sessionMonitor = makeSessionLockMonitor(core: core)
    sessionLockMonitor = sessionMonitor
    sessionMonitor.start()

    installGlobalHotKeyController(sessionState: core.sessionState)

    let connectivity = ConnectivityMonitor(
      connectivity: core.connectivity,
      workspaceCenter: dependencies.workspaceCenter,
      pathMonitor: dependencies.networkPathMonitor
    )
    connectivityMonitor = connectivity
    connectivity.start()

    do {
      startupReception = try core.client.startReceiver()
    } catch {
      log("Failed to start receiver: \(error)")
    }
    refreshChrome()

    if dependencies.launchMode == .explicit || pendingOpenMain {
      pendingOpenMain = false
      openMain()
    }
  }

  func openMain() {
    guard isAcceptingCommands else { return }
    guard let core = coreRuntime else {
      pendingOpenMain = true
      return
    }
    activationPolicyController.prepareToPresentWindow()
    let wasCreated = hasCreatedCoordinator
    let current = coordinator
    if wasCreated {
      current.showMain(route: reopenRoute(for: core.client, coordinator: current))
    } else {
      current.showMain()
    }
  }

  func openSettings(tab: SettingsTab? = nil) {
    guard isAcceptingCommands, coreRuntime != nil,
      currentRegistrationStatus() != .unregistered
    else {
      return
    }
    activationPolicyController.prepareToPresentWindow()
    coordinator.showSettings(tab: tab)
  }

  func handleReopen() {
    guard isAcceptingCommands else { return }
    openMain()
  }

  func terminate() {
    guard !isTerminated else { return }
    isTerminated = true
    isAcceptingCommands = false
    if let openMainObserver {
      dependencies.distributedCenter.removeObserver(openMainObserver)
      self.openMainObserver = nil
    }
    sessionLockMonitor?.stop()
    sessionLockMonitor = nil
    connectivityMonitor?.stop()
    connectivityMonitor = nil
    statusBarController?.teardown()
    statusBarController = nil
    mainMenuController?.teardown()
    mainMenuController = nil
    dependencies.environment.mainMenu = nil
    dependencies.environment.windowsMenu = nil
    globalHotKeyController?.teardown()
    globalHotKeyController = nil
    fallbackHotKeyController?.teardown()
    fallbackHotKeyController = nil
    storedCoordinator?.settingsWindowController.broadcastTransientCleanup()
    storedCoordinator?.settingsWindowController.broadcastDepartureCleanup()
    popupStackController?.teardown()
    popupStackController = nil
    dependencies.onTeardownHotkeysAndPanels()
    if let activityToken {
      dependencies.environment.endActivity(activityToken)
      self.activityToken = nil
    }
    if let core = coreRuntime {
      core.client.stop()
      core.teardown()
      coreRuntime = nil
    }
    singleInstanceLock?.release()
    singleInstanceLock = nil
    startupReception = nil
  }

  func handleCoreEvent(_ event: ReceiverCoreEvent) {
    guard !isTerminated else { return }
    storedCoordinator?.handleCoreEvent(event)
    switch event {
    case .refresh, .state:
      refreshChrome()
    case .original(let sms):
      popupStackController?.handleOriginal(sms)
    case .popupUpdate(let update):
      popupStackController?.handlePopupUpdate(update)
    }
  }

  func requestQuit() {
    guard isAcceptingCommands else { return }
    dependencies.environment.terminateApplication()
  }

  func syncActivationPolicy() {
    guard isAcceptingCommands else { return }
    activationPolicyController.setStandardWindowsVisible(
      coordinator.isMainVisible || coordinator.isSettingsVisible)
  }
}

@MainActor
extension AppRuntimeController {
  private func makeCoordinator() -> MainRouteCoordinator {
    let hotKeyController: any GlobalHotKeyControlling =
      globalHotKeyController ?? makeFallbackHotKeyController()
    let generalSettings = GeneralSettingsModel(
      settingsStore: dependencies.settingsStore,
      localization: dependencies.localization,
      loginItemService: dependencies.loginItemService,
      displayTopologyProvider: dependencies.displayTopologyProvider,
      overlayPresenter: dependencies.makeDisplayOverlayPresenter(),
      pickerPresenter: dependencies.makeDisplayPickerPresenter(),
      shortcuts: ShortcutServices(
        hotKeyController: hotKeyController,
        eventMonitor: dependencies.makeLocalKeyEventMonitor(),
        symbolicHotKeyProvider: dependencies.symbolicHotKeyProvider,
        mainMenuShortcutProvider: dependencies.mainMenuShortcutProvider
          ?? SystemMainMenuShortcutProvider(menuProvider: dependencies.mainMenuProvider),
        timerScheduler: dependencies.shortcutTimerScheduler
      ),
      notificationCenter: dependencies.appNotificationCenter
    )
    guard let core = coreRuntime else {
      return MainRouteCoordinator(
        localization: dependencies.localization,
        reduceMotion: dependencies.reduceMotion,
        generalSettings: generalSettings
      )
    }
    let route = AppDelegate.initialRoute(
      registration: core.client.receiverRegistration().snapshot(),
      operation: core.client.pairingOperation(),
      reception: startupReception
    )
    let coordinator = MainRouteCoordinator(
      route: route,
      localization: dependencies.localization,
      reduceMotion: dependencies.reduceMotion,
      client: core.client,
      reception: startupReception,
      attachCoreEventHandler: false,
      generalSettings: generalSettings,
      aiExtractionSettings: AIExtractionSettingsModel(client: core.client)
    )
    startupReception = nil
    return coordinator
  }

  private func installGlobalHotKeyController(sessionState: SessionStateProvider) {
    let hotKeyController = makeHotKeyController(
      sessionState: sessionState,
      latestOtpProvider: { [weak self] in self?.coreRuntime?.client.latestOtp() }
    )
    globalHotKeyController = hotKeyController
    hotKeyController.restoreSavedShortcut()
  }

  private func makeFallbackHotKeyController() -> GlobalHotKeyController {
    if let fallbackHotKeyController { return fallbackHotKeyController }
    let controller = makeHotKeyController(
      sessionState: SessionStateProvider(),
      latestOtpProvider: { nil }
    )
    fallbackHotKeyController = controller
    return controller
  }

  private func installPopupStackController(core: CoreRuntime) {
    let popupRuntime = dependencies.makePopupRuntime()
    popupStackController = PopupStackController(
      client: core.client,
      settingsStore: dependencies.settingsStore,
      localization: dependencies.localization,
      reduceMotion: dependencies.reduceMotion,
      sessionState: core.sessionState,
      clipboardWriter: OtpClipboardWriter(
        sessionState: core.sessionState,
        pasteboard: dependencies.makeClipboardPasteboard()
      ),
      displayTopologyProvider: dependencies.displayTopologyProvider,
      windowHost: popupRuntime.windowHost,
      expiryScheduler: popupRuntime.expiryScheduler,
      notificationCenter: dependencies.appNotificationCenter
    )
  }

  private func makeSessionLockMonitor(core: CoreRuntime) -> SessionLockMonitor {
    SessionLockMonitor(
      distributedCenter: dependencies.distributedCenter,
      workspaceCenter: dependencies.workspaceCenter,
      sessionState: core.sessionState,
      client: core.client,
      sessionQuery: dependencies.sessionQuery,
      retryScheduler: dependencies.retryScheduler,
      onClosePopupsForLock: { [weak self] in
        self?.popupStackController?.closeAllForLock()
        self?.dependencies.onClosePopupsForLock()
      }
    )
  }

  private func makeHotKeyController(
    sessionState: SessionStateProvider,
    latestOtpProvider: @escaping @MainActor () -> (any LatestOtpHandle)?
  ) -> GlobalHotKeyController {
    GlobalHotKeyController(
      settingsStore: dependencies.settingsStore,
      registrar: dependencies.makeHotKeyRegistrar(),
      sessionState: sessionState,
      latestOtpProvider: latestOtpProvider,
      clipboardWriter: OtpClipboardWriter(
        sessionState: sessionState,
        pasteboard: dependencies.makeClipboardPasteboard()
      ),
      secureEventInputChecker: dependencies.secureEventInputChecker
    )
  }

  private func reopenRoute(
    for client: any ReceiverCoreClient,
    coordinator: MainRouteCoordinator
  ) -> MainRoute {
    if let operation = client.pairingOperation(), !isDismissed(operation, client: client) {
      return operation.pairingMode.route
    }
    if let mode = coordinator.flow?.mode {
      return mode.route
    }
    return client.receiverRegistration().snapshot().status == .unregistered
      ? .welcome : .devices
  }

  private func isDismissed(
    _ operation: any PairingOperationHandle,
    client: any ReceiverCoreClient
  ) -> Bool {
    switch operation.progress() {
    case .completed:
      return true
    case .recoveryConnected:
      return client.receiverRegistration().reconciled()
    default:
      return false
    }
  }

  private func handleSecondaryInstance(ownerPID: pid_t?) {
    if dependencies.launchMode == .silentLogin {
      dependencies.exitProcess(0)
      return
    }
    dependencies.instanceActivator.activateExistingInstance(
      ownerPID: ownerPID,
      bundleIdentifier: dependencies.bundleIdentifier,
      currentPID: dependencies.currentPID
    )
    let notificationName = InstanceScope.openMainNotificationName(
      for: dependencies.paths.applicationSupportDirectory)
    dependencies.postOpenMainNotification(notificationName)
    dependencies.flushBeforeExit()
    dependencies.exitProcess(0)
  }

  private func installChrome() {
    let statusBar = StatusBarController(
      host: dependencies.makeStatusItemHost(),
      localization: dependencies.localization,
      registrationStatusProvider: { [weak self] in
        self?.currentRegistrationStatus() ?? .unavailable
      },
      onOpenMain: { [weak self] in
        self?.openMain()
      },
      onOpenSettings: { [weak self] in
        self?.openSettings()
      },
      onQuit: { [weak self] in
        self?.requestQuit()
      }
    )
    statusBarController = statusBar
    let mainMenu = MainMenuController(
      localization: dependencies.localization,
      registrationStatusProvider: { [weak self] in
        self?.currentRegistrationStatus() ?? .unavailable
      },
      onOpenSettings: { [weak self] in
        self?.openSettings()
      }
    )
    mainMenuController = mainMenu
    dependencies.environment.mainMenu = mainMenu.menu
    dependencies.environment.windowsMenu = mainMenu.windowsMenu
  }

  private func refreshChrome() {
    statusBarController?.refresh()
    mainMenuController?.refresh()
  }

  private func currentRegistrationStatus() -> RegistrationStatus {
    coreRuntime?.client.receiverRegistration().snapshot().status ?? .unavailable
  }

  private func releaseStartupResources() {
    isAcceptingCommands = false
    pendingOpenMain = false
    startupReception = nil
    if let openMainObserver {
      dependencies.distributedCenter.removeObserver(openMainObserver)
      self.openMainObserver = nil
    }
    if let activityToken {
      dependencies.environment.endActivity(activityToken)
      self.activityToken = nil
    }
    singleInstanceLock?.release()
    singleInstanceLock = nil
  }
}

private func log(_ message: String) {
  FileHandle.standardError.write(Data("[PinGlide] \(message)\n".utf8))
}
