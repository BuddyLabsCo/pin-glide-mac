import AppKit
import Foundation
import Testing

@testable import PinGlide

@MainActor
private final class PresentationHookRecorder {
  var labels: [String] = []
  func record(_ label: String) {
    labels.append(label)
  }
}

@MainActor
private final class PresentationFixture {
  let directory: URL
  let store: HostSettingsStore
  let localization: LocalizationController
  let model: GeneralSettingsModel

  init(prefix: String) throws {
    directory = try makeTemporaryDirectory(prefix: prefix)
    store = HostSettingsStore(directory: directory)
    localization = LocalizationController(
      preference: .english,
      bundle: .main,
      notificationCenter: NotificationCenter(),
      preferredLanguages: { ["en-US"] }
    )
    model = GeneralSettingsModel(
      settingsStore: store,
      localization: localization,
      loginItemService: FakeLoginItemService(status: .enabled),
      displayTopologyProvider: { makeTestTopology(count: 2) },
      overlayPresenter: SpyDisplayOverlayPresenter(),
      pickerPresenter: SpyDisplayPickerPresenter(),
      shortcuts: makeDefaultShortcutServices(store: store),
      notificationCenter: NotificationCenter()
    )
  }

  func cleanup() {
    removeTemporaryDirectory(directory)
  }
}

@Suite("Settings window presentation")
@MainActor
struct SettingsWindowPresentationTests {
  @Test("become-key delivered during show suppresses the fallback broadcast")
  func becomeKeyDuringShowSuppressesFallback() {
    let controller = SettingsWindowController(
      localization: LocalizationController(
        preference: .english,
        bundle: .main,
        notificationCenter: NotificationCenter(),
        preferredLanguages: { ["en-US"] }
      ),
      reduceMotion: ControllableReduceMotion(false).makeObserver(),
      scheduler: ManualWindowTransitionScheduler(),
      initialContentHeight: 300
    )
    defer { controller.close() }
    let recorder = PresentationHookRecorder()
    controller.addBecomeKeyHook {
      recorder.record("key")
    }

    controller.presentWindow(wasKey: false) {
      controller.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
    }
    #expect(recorder.labels == ["key"])

    controller.presentWindow(wasKey: false) {}
    #expect(recorder.labels == ["key", "key"])

    controller.presentWindow(wasKey: true) {}
    #expect(recorder.labels == ["key", "key"])
  }

  @Test("Re-showing an already key window preserves the pending duration draft")
  func reshownWindowPreservesDraft() throws {
    let fixtures = try PresentationFixture(prefix: "pinglide-settings-reshow")
    defer { fixtures.cleanup() }
    let controller = SettingsWindowController(
      localization: fixtures.localization,
      reduceMotion: ControllableReduceMotion(false).makeObserver(),
      generalSettings: fixtures.model
    )
    defer { controller.close() }
    fixtures.model.popupDurationDraft = "80"

    controller.presentWindow(wasKey: true) {}

    #expect(fixtures.model.popupDurationDraft == "80")
    #expect(fixtures.model.confirmedPopupDuration == "30")
    #expect(fixtures.store.load().settings.popupDurationSeconds == "30")
  }

  @Test("Moving the window dismisses picker without committing the duration draft")
  func moveDismissesPickerWithoutCommit() throws {
    let fixtures = try PresentationFixture(prefix: "pinglide-settings-move")
    defer { fixtures.cleanup() }
    let overlay = SpyDisplayOverlayPresenter()
    let picker = SpyDisplayPickerPresenter()
    let model = GeneralSettingsModel(
      settingsStore: fixtures.store,
      localization: fixtures.localization,
      loginItemService: FakeLoginItemService(status: .enabled),
      displayTopologyProvider: { makeTestTopology(count: 2) },
      overlayPresenter: overlay,
      pickerPresenter: picker,
      shortcuts: makeDefaultShortcutServices(store: fixtures.store),
      notificationCenter: NotificationCenter()
    )
    let controller = SettingsWindowController(
      localization: fixtures.localization,
      reduceMotion: ControllableReduceMotion(false).makeObserver(),
      generalSettings: model
    )
    defer { controller.close() }
    model.toggleDisplayPicker(
      anchorRect: CGRect(x: 0, y: 0, width: 176, height: 28), screenVisibleFrame: nil)
    model.popupDurationDraft = "80"
    #expect(overlay.activeOverlayCount == 2)

    controller.windowWillMove(Notification(name: NSWindow.willMoveNotification))

    #expect(overlay.activeOverlayCount == 0)
    #expect(!picker.isPresented)
    #expect(model.confirmedPopupDuration == "30")
    #expect(model.popupDurationDraft == "80")
    #expect(fixtures.store.load().settings.popupDurationSeconds == "30")
  }
}
