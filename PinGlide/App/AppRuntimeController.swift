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
  private var singleInstanceLock: SingleInstanceLock?
  private var activityToken: NSObjectProtocol?
  private var openMainObserver: NSObjectProtocol?
  private var pendingOpenMain = false
  private var isAcceptingCommands = true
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
    let coordinator = MainRouteCoordinator(
      localization: dependencies.localization,
      reduceMotion: dependencies.reduceMotion
    )
    coordinator.onWindowVisibilityChange = { [weak self] in
      self?.syncActivationPolicy()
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

    let sessionMonitor = SessionLockMonitor(
      distributedCenter: dependencies.distributedCenter,
      workspaceCenter: dependencies.workspaceCenter,
      sessionState: core.sessionState,
      client: core.client,
      sessionQuery: dependencies.sessionQuery,
      retryScheduler: dependencies.retryScheduler,
      onClosePopupsForLock: dependencies.onClosePopupsForLock
    )
    sessionLockMonitor = sessionMonitor
    sessionMonitor.start()

    let connectivity = ConnectivityMonitor(
      connectivity: core.connectivity,
      workspaceCenter: dependencies.workspaceCenter,
      pathMonitor: dependencies.networkPathMonitor
    )
    connectivityMonitor = connectivity
    connectivity.start()

    do {
      _ = try core.client.startReceiver()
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
    coordinator.showMain(route: mainRoute(for: core.client))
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
    storedCoordinator?.settingsWindowController.broadcastTransientCleanup()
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
  }

  func handleCoreEvent(_ event: ReceiverCoreEvent) {
    switch event {
    case .refresh, .state:
      refreshChrome()
    case .original, .popupUpdate:
      break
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

private func mainRoute(for client: any ReceiverCoreClient) -> MainRoute {
  if let operation = client.pairingOperation() {
    if operation.recoveringReceiver() { return .recoverReceiver }
    if operation.addingSender() { return .addSender }
    return .pairing
  }
  return client.receiverRegistration().snapshot().status == .unregistered ? .welcome : .devices
}

private func log(_ message: String) {
  FileHandle.standardError.write(Data("[PinGlide] \(message)\n".utf8))
}
