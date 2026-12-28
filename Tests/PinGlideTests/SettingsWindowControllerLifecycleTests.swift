import AppKit
import Foundation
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

    controller.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
    #expect(recorder.labels == ["key", "key", "key"])
  }

  @Test("resigning key and moving the window broadcast transient cleanup hooks")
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

    controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
    controller.windowWillMove(Notification(name: NSWindow.willMoveNotification))

    #expect(recorder.labels == ["cleanup", "cleanup"])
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
    #expect(overlay.activeOverlayCount == 2)
    controller.selectTab(.aiExtraction)
    #expect(overlay.activeOverlayCount == 0)
    #expect(!picker.isPresented)

    model.toggleDisplayPicker(anchorRect: anchor, screenVisibleFrame: nil)
    controller.broadcastTransientCleanup()
    #expect(overlay.activeOverlayCount == 0)
    controller.close()
    #expect(overlay.activeOverlayCount == 0)
  }
}
