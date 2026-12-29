import AppKit
import Carbon
import Foundation
import SwiftUI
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

  @Test("opening the display picker cancels active shortcut recording")
  func displayPickerCancelsRecording() throws {
    let optionCommand = ShortcutModifiers(
      control: false, option: true, shift: false, command: true)
    let oldChord = ShortcutChord(keyCode: UInt32(kVK_ANSI_B), modifiers: optionCommand)
    let fixture = try GeneralSettingsFixture(settings: HostSettings(shortcut: oldChord))
    defer {
      fixture.model.dismissDisplayPicker()
      fixture.cleanup()
    }
    fixture.model.shortcutRecorder.toggleRecording()
    #expect(fixture.model.shortcutRecorder.isRecording)

    fixture.model.toggleDisplayPicker(
      anchorRect: CGRect(x: 0, y: 0, width: 176, height: 28), screenVisibleFrame: nil)

    #expect(!fixture.model.shortcutRecorder.isRecording)
    #expect(!fixture.localKeyMonitor.isRunning)
    #expect(fixture.hotKeyRegistrar.registeredChords == [oldChord])
  }

  @Test("shortcut confirmation and error rows adjust and restore Settings height")
  func dynamicHeightForConfirmationAndError() throws {
    let optionCommand = ShortcutModifiers(
      control: false, option: true, shift: false, command: true)
    let oldChord = ShortcutChord(keyCode: UInt32(kVK_ANSI_B), modifiers: optionCommand)
    let command = ShortcutModifiers(control: false, option: false, shift: false, command: true)
    let fixture = try GeneralSettingsFixture(
      settings: HostSettings(language: .english, shortcut: oldChord),
      keyEquivalentResolver: { keyCode in
        switch Int(keyCode) {
        case kVK_ANSI_C: return "c"
        case kVK_ANSI_K: return "k"
        default: return nil
        }
      }
    )
    defer { fixture.cleanup() }
    let hosting = NSHostingController(
      rootView: AnyView(
        SettingsRootView(tab: .general, generalSettings: fixture.model)
          .environment(fixture.localization)
          .environment(ControllableReduceMotion(true).makeObserver())
      )
    )
    hosting.view.frame = NSRect(x: 0, y: 0, width: 484, height: 400)

    func contentHeight() -> CGFloat {
      hosting.view.layoutSubtreeIfNeeded()
      return ceil(
        hosting.sizeThatFits(
          in: CGSize(width: 484, height: CGFloat.greatestFiniteMagnitude)
        ).height)
    }

    pumpRunLoop(0.05)
    let baseline = contentHeight()
    #expect(baseline >= 250)

    fixture.model.shortcutRecorder.toggleRecording()
    pumpRunLoop(0.05)
    _ = fixture.localKeyMonitor.emit(
      .flagsChanged(modifiers: command, hasFunctionFlag: false))
    _ = fixture.localKeyMonitor.emit(
      .keyDown(
        keyCode: UInt32(kVK_ANSI_C), modifiers: command, hasFunctionFlag: false,
        isRepeat: false))
    pumpRunLoop(0.05)
    #expect(fixture.model.shortcutRecorder.pendingCommonChord != nil)
    let confirmationHeight = contentHeight()
    #expect(confirmationHeight > baseline + 20)

    fixture.model.shortcutRecorder.cancelCommon()
    pumpRunLoop(0.05)
    #expect(abs(contentHeight() - baseline) < 1)

    fixture.mainMenuShortcuts.bindings = [
      MenuShortcutBinding(keyEquivalent: "k", modifiers: command)
    ]
    fixture.model.shortcutRecorder.toggleRecording()
    pumpRunLoop(0.05)
    _ = fixture.localKeyMonitor.emit(
      .flagsChanged(modifiers: command, hasFunctionFlag: false))
    _ = fixture.localKeyMonitor.emit(
      .keyDown(
        keyCode: UInt32(kVK_ANSI_K), modifiers: command, hasFunctionFlag: false,
        isRepeat: false))
    pumpRunLoop(0.05)
    #expect(
      fixture.model.shortcutRecorder.feedback == .error("shortcut.error.menu_conflict"))
    let errorHeight = contentHeight()
    #expect(errorHeight > baseline + 10)

    fixture.model.shortcutRecorder.refreshExternalState()
    pumpRunLoop(0.05)
    #expect(abs(contentHeight() - baseline) < 1)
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
    _ = fixture.localKeyMonitor.emit(
      .keyDown(
        keyCode: newChord.keyCode, modifiers: newChord.modifiers, hasFunctionFlag: false,
        isRepeat: false))
    #expect(recorder.feedback == nil)
    #expect(recorder.savedShortcut == newChord)
    #expect(fixture.store.load().settings.shortcut == newChord)
  }
}

@MainActor
private func pumpRunLoop(_ interval: TimeInterval = 0.2) {
  RunLoop.current.run(until: Date().addingTimeInterval(interval))
}
