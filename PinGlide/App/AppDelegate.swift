import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  private var runtime: AppRuntimeController?

  override init() {
    super.init()
  }

  init(runtime: AppRuntimeController) {
    self.runtime = runtime
    super.init()
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    if runtime == nil {
      runtime = AppComposition.makeLiveRuntime()
    }
    runtime?.start()
  }

  func applicationShouldHandleReopen(
    _ sender: NSApplication, hasVisibleWindows flag: Bool
  ) -> Bool {
    runtime?.handleReopen()
    return true
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    false
  }

  func applicationWillTerminate(_ notification: Notification) {
    runtime?.terminate()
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
