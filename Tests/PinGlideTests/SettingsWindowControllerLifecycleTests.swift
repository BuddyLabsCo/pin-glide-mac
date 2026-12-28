import AppKit
import Foundation
import SwiftUI
import Testing

@testable import PinGlide

@MainActor
private final class LifecycleHookRecorder {
  var labels: [String] = []
  func record(_ label: String) {
    labels.append(label)
  }
}

@MainActor
private func makeLifecycleLocalization() -> LocalizationController {
  LocalizationController(
    preference: .english,
    bundle: .main,
    notificationCenter: NotificationCenter(),
    preferredLanguages: { ["en-US"] }
  )
}

@Suite("Settings window lifecycle hooks")
@MainActor
struct SettingsWindowControllerLifecycleTests {
  @Test("become-key hooks fire on show and key notification and can be removed")
  func becomeKeyHooks() {
    let controller = SettingsWindowController(
      localization: makeLifecycleLocalization(),
      reduceMotion: ControllableReduceMotion(false).makeObserver(),
      scheduler: ManualWindowTransitionScheduler(),
      initialContentHeight: 300
    )
    defer { controller.close() }
    let recorder = LifecycleHookRecorder()
    let removed = controller.addBecomeKeyHook {
      recorder.record("removed")
    }
    controller.addBecomeKeyHook {
      recorder.record("key")
    }
    controller.removeBecomeKeyHook(removed)

    controller.broadcastBecomeKey()
    #expect(recorder.labels == ["key"])

    controller.show()
    #expect(recorder.labels == ["key", "key"])

    controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
    controller.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
    #expect(recorder.labels == ["key", "key", "key"])
  }

  @Test("resigning key broadcasts transient cleanup and moving broadcasts move cleanup")
  func resignKeyAndMoveCleanup() {
    let controller = SettingsWindowController(
      localization: makeLifecycleLocalization(),
      reduceMotion: ControllableReduceMotion(false).makeObserver(),
      scheduler: ManualWindowTransitionScheduler(),
      initialContentHeight: 300
    )
    defer { controller.close() }
    let recorder = LifecycleHookRecorder()
    controller.addTransientCleanupHook {
      recorder.record("cleanup")
    }
    controller.addMoveCleanupHook {
      recorder.record("move")
    }

    controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
    #expect(recorder.labels == ["cleanup"])
    controller.windowWillMove(Notification(name: NSWindow.willMoveNotification))

    #expect(recorder.labels == ["cleanup", "move"])
  }

  @Test("General settings picker tears down on resign key, tab switch, and close")
  func generalSettingsCleanupWiring() throws {
    let directory = try makeTemporaryDirectory(prefix: "pinglide-settings-wiring")
    defer { removeTemporaryDirectory(directory) }
    let store = HostSettingsStore(directory: directory)
    let localization = makeLifecycleLocalization()
    let overlay = SpyDisplayOverlayPresenter()
    let picker = SpyDisplayPickerPresenter()
    let model = GeneralSettingsModel(
      settingsStore: store,
      localization: localization,
      loginItemService: FakeLoginItemService(status: .enabled),
      displayTopologyProvider: { makeTestTopology(count: 2) },
      overlayPresenter: overlay,
      pickerPresenter: picker,
      shortcuts: makeDefaultShortcutServices(store: store),
      notificationCenter: NotificationCenter()
    )
    let controller = SettingsWindowController(
      localization: localization,
      reduceMotion: ControllableReduceMotion(false).makeObserver(),
      generalSettings: model
    )
    defer { controller.close() }
    let anchor = CGRect(x: 0, y: 0, width: 176, height: 28)

    model.toggleDisplayPicker(anchorRect: anchor, screenVisibleFrame: nil)
    #expect(overlay.activeOverlayCount == 2)
    controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
    #expect(overlay.activeOverlayCount == 0)
    #expect(!picker.isPresented)

    model.toggleDisplayPicker(anchorRect: anchor, screenVisibleFrame: nil)
    model.popupDurationDraft = "80"
    #expect(overlay.activeOverlayCount == 2)
    controller.selectTab(.aiExtraction)
    #expect(overlay.activeOverlayCount == 0)
    #expect(!picker.isPresented)
    #expect(store.load().settings.popupDurationSeconds == "80")

    model.toggleDisplayPicker(anchorRect: anchor, screenVisibleFrame: nil)
    #expect(overlay.activeOverlayCount == 2)
    controller.close()
    #expect(overlay.activeOverlayCount == 0)
    #expect(!picker.isPresented)
  }

  @Test("General settings become-key hook refreshes live login item status")
  func generalSettingsBecomeKeyRefresh() throws {
    let directory = try makeTemporaryDirectory(prefix: "pinglide-settings-become-key")
    defer { removeTemporaryDirectory(directory) }
    let store = HostSettingsStore(directory: directory)
    let localization = makeLifecycleLocalization()
    let service = FakeLoginItemService(status: .notRegistered)
    let model = GeneralSettingsModel(
      settingsStore: store,
      localization: localization,
      loginItemService: service,
      displayTopologyProvider: { makeTestTopology(count: 1) },
      overlayPresenter: SpyDisplayOverlayPresenter(),
      pickerPresenter: SpyDisplayPickerPresenter(),
      shortcuts: makeDefaultShortcutServices(store: store),
      notificationCenter: NotificationCenter()
    )
    let controller = SettingsWindowController(
      localization: localization,
      reduceMotion: ControllableReduceMotion(false).makeObserver(),
      generalSettings: model
    )
    defer { controller.close() }
    #expect(!model.isLaunchAtLoginOn)

    service.setStatus(.enabled)
    controller.show()
    #expect(model.isLaunchAtLoginOn)

    service.setStatus(.notRegistered)
    controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
    controller.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
    #expect(!model.isLaunchAtLoginOn)
  }

  @Test("Hidden Settings tab switch updates height without animation")
  func hiddenTabSwitchIsInstant() {
    let scheduler = ManualWindowTransitionScheduler()
    let reduceMotion = ControllableReduceMotion(false)
    let controller = SettingsWindowController(
      tab: .general,
      localization: makeLifecycleLocalization(),
      reduceMotion: reduceMotion.makeObserver(),
      scheduler: scheduler,
      initialContentHeight: 300,
      contentBuilder: { tab in
        AnyView(Color.clear.frame(width: 484, height: tab == .general ? 300 : 360))
      }
    )
    defer { controller.close() }

    controller.selectTab(.aiExtraction)

    #expect(scheduler.pending.isEmpty)
    #expect(scheduler.frameCalls.last?.animate == false)
    #expect(controller.desiredContentHeight == 360)
  }
}
