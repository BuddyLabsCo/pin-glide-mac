import Foundation
import os

@testable import PinGlide

@MainActor
final class RuntimeHarness {
  let directory: URL
  let paths: StoragePaths
  let settingsStore: HostSettingsStore
  let localizationCenter = NotificationCenter()
  let localization: LocalizationController
  let environment = FakeApplicationEnvironment()
  let statusHost = FakeStatusItemHost()
  let client = FakeReceiverCoreClient()
  let connectivity = RecordingConnectivity()
  let sessionState = SessionStateProvider()
  let retryScheduler = ManualRetryScheduler()
  let pathMonitor = FakeNetworkPathMonitor()
  let distributedCenter: NotificationCenter
  let workspaceCenter = NotificationCenter()
  let activator = FakeExistingInstanceActivator()
  let loginItemService = FakeLoginItemService()
  let teardownCounter = CounterBox()
  let makeCoreCounter = CounterBox()
  let notifications = NotificationRecorder()
  let exits = ExitRecorder()
  let topology: DisplayTopology
  let overlayPresenter = SpyDisplayOverlayPresenter()
  let pickerPresenter = SpyDisplayPickerPresenter()
  let appNotificationCenter = NotificationCenter()
  let hotKeyRegistrar = FakeHotKeyRegistrar()
  let localKeyEventMonitor = FakeLocalKeyEventMonitor()
  let symbolicHotKeyProvider = FakeSymbolicHotKeyProvider()
  let mainMenuShortcutProvider = FakeMainMenuShortcutProvider()
  let secureEventInput = FakeSecureEventInputChecker()
  let clipboardPasteboard = RecordingClipboardPasteboard()
  let shortcutTimerScheduler = ManualRetryScheduler()
  let popupWindowHost = FakePopupWindowHost()
  let popupExpiryScheduler = ManualPopupExpiryScheduler()

  var sessionUnlocked: Bool? = true
  var launchMode: LaunchMode = .silentLogin
  var currentPID: pid_t = 4_000
  var onClosePopupsCount = 0
  var onTeardownHookCount = 0
  var shouldFailCore = false
  var onMakeCore: (@MainActor () -> Void)?
  var coreTeardownRecorder: OrderRecorder?
  var teardownHookRecorder: OrderRecorder?
  var loginItemExecutor: @Sendable (@escaping @Sendable () -> Void) -> Void = { work in
    work()
  }
  private(set) var runtime: AppRuntimeController?

  var popupRuntime: PopupRuntime {
    PopupRuntime(windowHost: popupWindowHost, expiryScheduler: popupExpiryScheduler)
  }

  init(
    launchMode: LaunchMode = .silentLogin,
    sessionUnlocked: Bool? = true,
    status: RegistrationStatus = .registered,
    localizationPreference: HostLanguage = .english,
    distributedCenter: NotificationCenter = NotificationCenter()
  ) throws {
    directory = try makeTemporaryDirectory(prefix: "pinglide-lifecycle")
    paths = StoragePaths(applicationSupportDirectory: directory)
    settingsStore = HostSettingsStore(paths: paths)
    self.distributedCenter = distributedCenter
    localization = LocalizationController(
      preference: localizationPreference,
      bundle: .main,
      notificationCenter: localizationCenter,
      preferredLanguages: {
        [localizationPreference == .chinese ? "zh-Hans-CN" : "en-US"]
      }
    )
    self.launchMode = launchMode
    self.sessionUnlocked = sessionUnlocked
    topology = makeTestTopology(count: 2)
    client.registration.snapshotValue = RegistrationSnapshot(status: status, pairings: [])
  }

  @discardableResult
  func start() -> AppRuntimeController {
    let controller = makeRuntime()
    runtime = controller
    controller.start()
    return controller
  }

  func makeRuntime() -> AppRuntimeController {
    let teardownRecorder = coreTeardownRecorder
    let hookRecorder = teardownHookRecorder
    let dependencies = AppRuntimeController.Dependencies(
      paths: paths,
      environment: environment,
      localization: localization,
      reduceMotion: ReduceMotionObserver(notificationCenter: NotificationCenter()) { false },
      settingsStore: settingsStore,
      loginItemService: loginItemService,
      loginItemExecutor: loginItemExecutor,
      launchMode: launchMode,
      currentPID: currentPID,
      bundleIdentifier: "com.buddylabs.pinglide.test",
      instanceActivator: activator,
      postOpenMainNotification: { [notifications] name in
        notifications.append(name)
      },
      distributedCenter: distributedCenter,
      workspaceCenter: workspaceCenter,
      sessionQuery: { [weak self] in self?.sessionUnlocked },
      retryScheduler: retryScheduler,
      networkPathMonitor: pathMonitor,
      makeCore: { [self] in
        onMakeCore?()
        makeCoreCounter.increment()
        if shouldFailCore { throw LifecycleTestError.coreFailure }
        return CoreRuntime(
          client: client,
          connectivity: connectivity,
          sessionState: sessionState,
          teardown: { [teardownCounter] in
            teardownCounter.increment()
            teardownRecorder?.record("protectorTeardown")
          }
        )
      },
      makeStatusItemHost: { [statusHost] in statusHost },
      displayTopologyProvider: { [topology] in topology },
      makeDisplayOverlayPresenter: { [overlayPresenter] in overlayPresenter },
      makeDisplayPickerPresenter: { [pickerPresenter] in pickerPresenter },
      makeHotKeyRegistrar: { [hotKeyRegistrar] in hotKeyRegistrar },
      makeLocalKeyEventMonitor: { [localKeyEventMonitor] in localKeyEventMonitor },
      symbolicHotKeyProvider: symbolicHotKeyProvider,
      mainMenuShortcutProvider: mainMenuShortcutProvider,
      secureEventInputChecker: secureEventInput,
      makeClipboardPasteboard: { [clipboardPasteboard] in clipboardPasteboard },
      shortcutTimerScheduler: shortcutTimerScheduler,
      makePopupRuntime: { [popupRuntime = popupRuntime] in popupRuntime },
      appNotificationCenter: appNotificationCenter,
      onClosePopupsForLock: { [self] in onClosePopupsCount += 1 },
      onTeardownHotkeysAndPanels: { [self] in
        onTeardownHookCount += 1
        hookRecorder?.record("teardownHook")
      },
      exitProcess: { [exits] code in exits.append(code) }
    )
    return AppRuntimeController(dependencies: dependencies)
  }

  func cleanup() {
    runtime?.terminate()
    runtime = nil
    removeTemporaryDirectory(directory)
  }
}

@MainActor
final class SecondaryEnvironment {
  let environment: FakeApplicationEnvironment
  let activator: FakeExistingInstanceActivator
  let statusHost: FakeStatusItemHost
  let client: FakeReceiverCoreClient
  let connectivity: RecordingConnectivity
  let exits: ExitRecorder
  let notifications: NotificationRecorder
  let coreCreations: CounterBox
  let events: OrderRecorder
  let runtime: AppRuntimeController

  init(
    paths: StoragePaths,
    launchMode: LaunchMode = .explicit,
    currentPID: pid_t = 9_000,
    sessionUnlocked: Bool? = true
  ) {
    let environment = FakeApplicationEnvironment()
    let activator = FakeExistingInstanceActivator()
    let statusHost = FakeStatusItemHost()
    let client = FakeReceiverCoreClient()
    let connectivity = RecordingConnectivity()
    let exits = ExitRecorder()
    let notifications = NotificationRecorder()
    let coreCreations = CounterBox()
    let events = OrderRecorder()
    let registrar = FakeHotKeyRegistrar()
    let monitor = FakeLocalKeyEventMonitor()
    let symbolicProvider = FakeSymbolicHotKeyProvider()
    let mainMenuProvider = FakeMainMenuShortcutProvider()
    let secureInput = FakeSecureEventInputChecker()
    let pasteboard = RecordingClipboardPasteboard()
    let store = HostSettingsStore(paths: paths)
    let localization = LocalizationController(
      preference: .english,
      bundle: .main,
      notificationCenter: NotificationCenter(),
      preferredLanguages: { ["en-US"] }
    )
    let dependencies = AppRuntimeController.Dependencies(
      paths: paths,
      environment: environment,
      localization: localization,
      reduceMotion: ReduceMotionObserver(notificationCenter: NotificationCenter()) { false },
      settingsStore: store,
      loginItemService: FakeLoginItemService(),
      loginItemExecutor: { work in work() },
      launchMode: launchMode,
      currentPID: currentPID,
      bundleIdentifier: "com.buddylabs.pinglide.test",
      instanceActivator: activator,
      postOpenMainNotification: { name in
        notifications.append(name)
        events.record("post")
      },
      distributedCenter: NotificationCenter(),
      workspaceCenter: NotificationCenter(),
      sessionQuery: { sessionUnlocked },
      retryScheduler: ManualRetryScheduler(),
      networkPathMonitor: FakeNetworkPathMonitor(),
      makeCore: {
        coreCreations.increment()
        return CoreRuntime(
          client: client,
          connectivity: connectivity,
          sessionState: SessionStateProvider(),
          teardown: {}
        )
      },
      makeStatusItemHost: { statusHost },
      makeHotKeyRegistrar: { registrar },
      makeLocalKeyEventMonitor: { monitor },
      symbolicHotKeyProvider: symbolicProvider,
      mainMenuShortcutProvider: mainMenuProvider,
      secureEventInputChecker: secureInput,
      makeClipboardPasteboard: { pasteboard },
      shortcutTimerScheduler: ManualRetryScheduler(),
      onClosePopupsForLock: {},
      onTeardownHotkeysAndPanels: {},
      flushBeforeExit: { events.record("flush") },
      exitProcess: { code in
        exits.append(code)
        events.record("exit")
      }
    )
    self.environment = environment
    self.activator = activator
    self.statusHost = statusHost
    self.client = client
    self.connectivity = connectivity
    self.exits = exits
    self.notifications = notifications
    self.coreCreations = coreCreations
    self.events = events
    self.runtime = AppRuntimeController(dependencies: dependencies)
  }

  func start() {
    runtime.start()
  }

  func cleanup() {
    runtime.terminate()
  }
}

final class RecordingDistributedCenter: DistributedNotificationCenter, @unchecked Sendable {
  struct Registration {
    let observer: NSObject
    let selector: Selector
    let name: NSNotification.Name?
    let suspensionBehavior: DistributedNotificationCenter.SuspensionBehavior
  }

  private struct State {
    var registrations: [Registration] = []
    var removedObservers: [NSObject] = []
  }

  private let state = OSAllocatedUnfairLock(uncheckedState: State())

  var registrations: [Registration] {
    state.withLockUnchecked { $0.registrations }
  }

  var removedObservers: [NSObject] {
    state.withLockUnchecked { $0.removedObservers }
  }

  override func addObserver(
    _ observer: Any,
    selector aSelector: Selector,
    name aName: NSNotification.Name?,
    object anObject: String?,
    suspensionBehavior: DistributedNotificationCenter.SuspensionBehavior
  ) {
    guard let object = observer as? NSObject else { return }
    state.withLockUnchecked { state in
      state.registrations.append(
        Registration(
          observer: object,
          selector: aSelector,
          name: aName,
          suspensionBehavior: suspensionBehavior
        ))
    }
  }

  override func removeObserver(_ observer: Any) {
    guard let object = observer as? NSObject else { return }
    state.withLockUnchecked { state in
      state.removedObservers.append(object)
    }
  }

  @MainActor
  func deliver(_ name: NSNotification.Name) {
    let registration = state.withLockUnchecked { state in
      state.registrations.last(where: { $0.name == name })
    }
    guard let registration else { return }
    _ = registration.observer.perform(
      registration.selector, with: NSNotification(name: name, object: nil))
  }
}
