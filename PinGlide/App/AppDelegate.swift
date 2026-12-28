import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  private var runtime: AppRuntimeController?

  func applicationDidFinishLaunching(_ notification: Notification) {
    let runtime = AppComposition.makeLiveRuntime()
    self.runtime = runtime
    runtime.start()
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
}

@MainActor
final class TestingAppDelegate: NSObject, NSApplicationDelegate {
  func applicationDidFinishLaunching(_ notification: Notification) {
    // Test hosting boots without live Core, Menu Bar, hotkeys, or single-instance locking.
  }
}
