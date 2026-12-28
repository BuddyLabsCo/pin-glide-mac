import AppKit
import Darwin
import Foundation

@MainActor
struct AppRuntimeDependencies {
  var paths: StoragePaths
  var environment: any ApplicationEnvironment
  var localization: LocalizationController
  var reduceMotion: ReduceMotionObserver
  var settingsStore: HostSettingsStore
  var loginItemService: any LoginItemService = SystemLoginItemService()
  var loginItemExecutor: @Sendable (@escaping @Sendable () -> Void) -> Void = { work in
    DispatchQueue.global(qos: .utility).async(execute: work)
  }
  var launchMode: LaunchMode = LaunchModeDetector.detect()
  var currentPID: pid_t = getpid()
  var bundleIdentifier: String? = Bundle.main.bundleIdentifier
  var instanceActivator: any ExistingInstanceActivating = SystemExistingInstanceActivator()
  var postOpenMainNotification: @MainActor (Notification.Name) -> Void = { name in
    DistributedNotificationCenter.default().postNotificationName(
      name, object: nil, userInfo: nil, deliverImmediately: true)
  }
  var distributedCenter: NotificationCenter = DistributedNotificationCenter.default()
  var workspaceCenter: NotificationCenter = NSWorkspace.shared.notificationCenter
  var sessionQuery: @MainActor () -> Bool? = { SessionLockMonitor.currentSessionUnlocked() }
  var retryScheduler: any RetryScheduling = TaskRetryScheduler()
  var networkPathMonitor: any NetworkPathMonitoring = SystemNetworkPathMonitor()
  var makeCore: @MainActor () throws -> CoreRuntime
  var makeStatusItemHost: @MainActor () -> any StatusItemHosting = { SystemStatusItemHost() }
  var displayTopologyProvider: @MainActor () -> DisplayTopology = { DisplayTopology.current() }
  var makeDisplayOverlayPresenter: @MainActor () -> any DisplayOverlayPresenting = {
    DisplayOverlayController()
  }
  var makeDisplayPickerPresenter: @MainActor () -> any DisplayPickerPresenting = {
    DisplayPickerPanelController()
  }
  var makeHotKeyRegistrar: @MainActor () -> any HotKeyRegistering = { CarbonHotKeyRegistrar() }
  var makeLocalKeyEventMonitor: @MainActor () -> any LocalKeyEventMonitoring = {
    AppKitLocalKeyEventMonitor()
  }
  var symbolicHotKeyProvider: any SymbolicHotKeyProviding = SystemSymbolicHotKeyProvider()
  var mainMenuShortcutProvider: (any MainMenuShortcutProviding)?
  var mainMenuProvider: @MainActor () -> NSMenu? = { NSApp.mainMenu }
  var secureEventInputChecker: any SecureEventInputChecking = SystemSecureEventInputChecker()
  var makeClipboardPasteboard: @MainActor () -> any ClipboardPasteboard = {
    SystemClipboardPasteboard()
  }
  var shortcutTimerScheduler: any RetryScheduling = TaskRetryScheduler()
  var makePopupRuntime: @MainActor () -> PopupRuntime = PopupRuntime.live
  var appNotificationCenter: NotificationCenter = .default
  var onClosePopupsForLock: @MainActor () -> Void = {}
  var onTeardownHotkeysAndPanels: @MainActor () -> Void = {}
  var flushBeforeExit: @MainActor () -> Void = {
    RunLoop.current.run(until: Date().addingTimeInterval(0.05))
  }
  var exitProcess: @MainActor (Int32) -> Void = { code in
    Darwin.exit(code)
  }
}
