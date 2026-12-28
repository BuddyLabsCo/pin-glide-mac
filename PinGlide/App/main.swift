import AppKit

let application = NSApplication.shared
let delegate: NSApplicationDelegate
if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
  delegate = TestingAppDelegate()
} else {
  delegate = AppDelegate()
}
application.delegate = delegate
application.run()
