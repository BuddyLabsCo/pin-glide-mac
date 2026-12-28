import AppKit
import Foundation
import SwiftUI
import Testing

@testable import PinGlide

@MainActor
private final class StubWindow: NSWindow {
  var stubVisible = false
  var stubMiniaturized = false

  override var isVisible: Bool { stubVisible }
  override var isMiniaturized: Bool { stubMiniaturized }
}

@Suite("Menu Bar chrome edge cases")
@MainActor
struct MenuBarChromeTests {
  @Test("Window presence counts miniaturized and excludes closing windows")
  func windowPresence() {
    #expect(WindowPresence.isOpen(isClosing: false, isVisible: true, isMiniaturized: false))
    #expect(WindowPresence.isOpen(isClosing: false, isVisible: false, isMiniaturized: true))
    #expect(!WindowPresence.isOpen(isClosing: true, isVisible: true, isMiniaturized: true))
    #expect(!WindowPresence.isOpen(isClosing: false, isVisible: false, isMiniaturized: false))
  }

  @Test("Main window stays open while miniaturized and closes immediately")
  func mainWindowMiniaturizedPresence() {
    let controller = MainWindowController(
      rootView: AnyView(Color.clear), contentSize: CGSize(width: 396, height: 560))
    let stub = StubWindow(
      contentRect: NSRect(x: 0, y: 0, width: 396, height: 560),
      styleMask: [.titled],
      backing: .buffered,
      defer: true
    )
    controller.window = stub
    #expect(!controller.isVisible)
    stub.stubVisible = true
    #expect(controller.isVisible)
    stub.stubVisible = false
    stub.stubMiniaturized = true
    #expect(controller.isVisible)
    controller.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: stub))
    #expect(!controller.isVisible)
  }

  @Test("Status Bar refresh after teardown leaves the removed status item untouched")
  func statusBarIgnoresRefreshAfterTeardown() {
    let host = FakeStatusItemHost()
    let localization = LocalizationController(
      preference: .english,
      bundle: .main,
      notificationCenter: NotificationCenter(),
      preferredLanguages: { ["en-US"] }
    )
    let controller = StatusBarController(
      host: host,
      localization: localization,
      registrationStatusProvider: { .registered },
      onOpenMain: {},
      onOpenSettings: {},
      onQuit: {}
    )
    let configureCount = host.configureCount
    controller.teardown()
    controller.refresh()
    #expect(host.removed)
    #expect(host.menu == nil)
    #expect(host.configureCount == configureCount)
  }
}
