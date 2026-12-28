import AppKit
import SwiftUI
import Testing

@testable import PinGlide

@Suite("Main window shell and route coordinator")
@MainActor
struct MainWindowShellTests {
  @Test("Main window is fixed-size non-resizable with Zoom disabled")
  func fixedMainWindow() throws {
    let controller = MainWindowController(
      rootView: AnyView(Color.clear), contentSize: CGSize(width: 396, height: 560))
    let window = try #require(controller.window)

    #expect(!window.styleMask.contains(.resizable))
    #expect(window.standardWindowButton(.zoomButton)?.isEnabled == false)
    #expect(!controller.windowShouldZoom(window, toFrame: window.frame))
    #expect(abs(window.contentRect(forFrameRect: window.frame).width - 396) < 0.5)
    #expect(abs(window.contentRect(forFrameRect: window.frame).height - 560) < 0.5)

    controller.setContentSize(CGSize(width: 432, height: 540))
    #expect(controller.contentSize == CGSize(width: 432, height: 540))
    #expect(abs(window.contentRect(forFrameRect: window.frame).width - 432) < 0.5)
    #expect(abs(window.contentRect(forFrameRect: window.frame).height - 540) < 0.5)
    #expect(window.standardWindowButton(.zoomButton)?.isEnabled == false)
  }

  @Test("MainRouteCoordinator shows, routes, and closes both window shells")
  func routeCoordinator() {
    let coordinator = MainRouteCoordinator()
    var visibilityChanges = 0
    coordinator.onWindowVisibilityChange = {
      visibilityChanges += 1
    }
    #expect(coordinator.route == .welcome)
    #expect(coordinator.mainWindowController.contentSize == CGSize(width: 432, height: 540))
    #expect(!coordinator.isMainVisible)
    #expect(!coordinator.isSettingsVisible)

    coordinator.showMain()
    #expect(coordinator.isMainVisible)
    #expect(visibilityChanges == 1)

    coordinator.navigate(to: .devices)
    #expect(coordinator.route == .devices)
    #expect(coordinator.mainWindowController.contentSize == CGSize(width: 396, height: 560))

    coordinator.navigate(to: .addSender)
    #expect(coordinator.route == .addSender)
    coordinator.navigate(to: .recoverReceiver)
    #expect(coordinator.route == .recoverReceiver)
    coordinator.navigate(to: .pairing)
    #expect(coordinator.route == .pairing)

    coordinator.showMain(route: .welcome)
    #expect(coordinator.route == .welcome)
    #expect(coordinator.mainWindowController.contentSize == CGSize(width: 432, height: 540))

    coordinator.showSettings(tab: .general)
    #expect(coordinator.isSettingsVisible)
    #expect(coordinator.settingsWindowController.selectedTab == .general)
    coordinator.showSettings(tab: .aiExtraction)
    #expect(coordinator.settingsWindowController.selectedTab == .aiExtraction)
    coordinator.closeSettings()
    #expect(!coordinator.isSettingsVisible)
    coordinator.closeMain()
    #expect(!coordinator.isMainVisible)
    #expect(coordinator.mainWindowController.window?.styleMask.contains(.resizable) == false)
    #expect(coordinator.settingsWindowController.window?.styleMask.contains(.resizable) == false)
    #expect(visibilityChanges > 1)
  }
}
