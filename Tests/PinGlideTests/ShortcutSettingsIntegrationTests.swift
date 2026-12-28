import AppKit
import Carbon
import Foundation
import Testing

@testable import PinGlide

@Suite("Shortcut settings window integration")
@MainActor
struct ShortcutSettingsIntegrationTests {
  @Test("resign key, tab switch, and close cancel recording and restore previous hotkey")
  func lifecycleCancelsRecording() throws {
    let optionCommand = ShortcutModifiers(
      control: false, option: true, shift: false, command: true)
    let oldChord = ShortcutChord(keyCode: UInt32(kVK_ANSI_B), modifiers: optionCommand)
    let fixture = try GeneralSettingsFixture(settings: HostSettings(shortcut: oldChord))
    defer { fixture.cleanup() }
    let controller = SettingsWindowController(
      localization: fixture.localization,
      reduceMotion: ControllableReduceMotion(false).makeObserver(),
      generalSettings: fixture.model
    )
    defer { controller.close() }
    let recorder = fixture.model.shortcutRecorder
    #expect(fixture.hotKeyRegistrar.registeredChords == [oldChord])

    recorder.toggleRecording()
    #expect(recorder.isRecording)
    #expect(fixture.hotKeyRegistrar.registeredChords.isEmpty)
    controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
    #expect(!recorder.isRecording)
    #expect(!fixture.localKeyMonitor.isRunning)
    #expect(fixture.hotKeyRegistrar.registeredChords == [oldChord])

    recorder.toggleRecording()
    #expect(recorder.isRecording)
    controller.selectTab(.aiExtraction)
    #expect(!recorder.isRecording)
    #expect(fixture.hotKeyRegistrar.registeredChords == [oldChord])

    recorder.toggleRecording()
    #expect(recorder.isRecording)
    controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
    #expect(!recorder.isRecording)
    #expect(fixture.hotKeyRegistrar.registeredChords == [oldChord])
  }

  @Test("opening Settings surfaces startup conflict until a new commit clears it")
  func startupConflictSurfacedOnOpen() throws {
    let optionCommand = ShortcutModifiers(
      control: false, option: true, shift: false, command: true)
    let oldChord = ShortcutChord(keyCode: UInt32(kVK_ANSI_B), modifiers: optionCommand)
    let newChord = ShortcutChord(keyCode: UInt32(kVK_ANSI_K), modifiers: optionCommand)
    let fixture = try GeneralSettingsFixture(settings: HostSettings(shortcut: oldChord))
    defer { fixture.cleanup() }
    fixture.hotKeyRegistrar.failureProvider = { _ in .macosDeclined }
    fixture.hotKeyController.restoreSavedShortcut()
    #expect(fixture.hotKeyController.startupConflict == .macosDeclined)
    #expect(fixture.store.load().settings.shortcut == oldChord)

    let controller = SettingsWindowController(
      localization: fixture.localization,
      reduceMotion: ControllableReduceMotion(false).makeObserver(),
      generalSettings: fixture.model
    )
    defer { controller.close() }
    controller.show()
    let recorder = fixture.model.shortcutRecorder
    #expect(recorder.savedShortcut == oldChord)
    #expect(recorder.feedback == .error("shortcut.error.macos_declined"))

    fixture.hotKeyRegistrar.failureProvider = nil
    recorder.toggleRecording()
    _ = recorder.handle(
      .keyDown(
        keyCode: newChord.keyCode, modifiers: newChord.modifiers, hasFunctionFlag: false,
        isRepeat: false))
    #expect(recorder.feedback == nil)
    #expect(recorder.savedShortcut == newChord)
    #expect(fixture.store.load().settings.shortcut == newChord)
  }
}
