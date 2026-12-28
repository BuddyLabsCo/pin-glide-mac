import AppKit
import Carbon
import Foundation
import Testing

@testable import PinGlide

@Suite("Resident runtime shortcut integration")
@MainActor
struct AppRuntimeShortcutIntegrationTests {
  @Test("silent startup restores saved hotkey and copies current OTP without windows")
  func silentStartupRestoreAndTrigger() throws {
    let optionCommand = ShortcutModifiers(
      control: false, option: true, shift: false, command: true)
    let chord = ShortcutChord(keyCode: UInt32(kVK_ANSI_V), modifiers: optionCommand)
    let harness = try RuntimeHarness(
      launchMode: .silentLogin, sessionUnlocked: true, status: .registered)
    defer { harness.cleanup() }
    try harness.settingsStore.save(HostSettings(shortcut: chord))
    harness.client.latestOtpHandle = FakeLatestOtpHandle(code: "482913")

    let runtime = harness.start()

    #expect(runtime.globalHotKeyController?.isRegistered == true)
    #expect(harness.hotKeyRegistrar.registeredChords == [chord])
    #expect(!runtime.coordinator.isMainVisible)
    #expect(!runtime.coordinator.isSettingsVisible)

    harness.hotKeyRegistrar.simulatePress()
    #expect(harness.clipboardPasteboard.writeCalls == 1)
    let item = try #require(harness.clipboardPasteboard.items.first)
    #expect(item.string(forType: .string) == "482913")
    #expect(item.types.contains(OtpClipboardWriter.transientType))
    #expect(item.types.contains(OtpClipboardWriter.concealedType))

    harness.sessionState.updateLocked()
    harness.hotKeyRegistrar.simulatePress()
    #expect(harness.clipboardPasteboard.writeCalls == 1)
    harness.sessionState.updateUnlocked(1)
    harness.hotKeyRegistrar.simulatePress()
    #expect(harness.clipboardPasteboard.writeCalls == 2)
    #expect(harness.settingsStore.load().settings.shortcut == chord)

    runtime.terminate()
    #expect(harness.hotKeyRegistrar.teardownCount == 1)
    #expect(runtime.globalHotKeyController == nil)
  }

  @Test("startup conflict keeps settings and shows inline error when Settings opens")
  func startupConflictShowsInSettings() throws {
    let optionCommand = ShortcutModifiers(
      control: false, option: true, shift: false, command: true)
    let chord = ShortcutChord(keyCode: UInt32(kVK_ANSI_V), modifiers: optionCommand)
    let harness = try RuntimeHarness(
      launchMode: .explicit, sessionUnlocked: true, status: .registered)
    defer { harness.cleanup() }
    try harness.settingsStore.save(HostSettings(shortcut: chord))
    harness.hotKeyRegistrar.failureProvider = { _ in .conflict }

    let runtime = harness.start()
    #expect(runtime.globalHotKeyController?.isRegistered == false)
    #expect(runtime.globalHotKeyController?.startupConflict == .conflict)
    #expect(harness.settingsStore.load().settings.shortcut == chord)

    runtime.openSettings()

    let recorder = try #require(runtime.coordinator.generalSettings?.shortcutRecorder)
    #expect(recorder.savedShortcut == chord)
    #expect(recorder.feedback == .error("shortcut.error.system_conflict"))
    #expect(harness.settingsStore.load().settings.shortcut == chord)
  }

  @Test("termination unregisters hotkey without mutating saved settings or clipboard")
  func terminationCleanup() throws {
    let optionCommand = ShortcutModifiers(
      control: false, option: true, shift: false, command: true)
    let chord = ShortcutChord(keyCode: UInt32(kVK_ANSI_V), modifiers: optionCommand)
    let harness = try RuntimeHarness(
      launchMode: .silentLogin, sessionUnlocked: true, status: .registered)
    defer { harness.cleanup() }
    try harness.settingsStore.save(HostSettings(shortcut: chord))

    let runtime = harness.start()
    #expect(harness.hotKeyRegistrar.registeredChords == [chord])
    runtime.terminate()

    #expect(harness.hotKeyRegistrar.teardownCount == 1)
    #expect(harness.hotKeyRegistrar.registeredChords.isEmpty)
    #expect(harness.clipboardPasteboard.writeCalls == 0)
    #expect(harness.settingsStore.load().settings.shortcut == chord)
  }

  @Test("fallback controller created for an early coordinator is torn down on termination")
  func fallbackControllerTeardown() throws {
    let harness = try RuntimeHarness(
      launchMode: .explicit, sessionUnlocked: true, status: .registered)
    defer { harness.cleanup() }
    let runtime = harness.makeRuntime()
    _ = runtime.coordinator
    #expect(harness.hotKeyRegistrar.teardownCount == 0)
    runtime.terminate()
    #expect(harness.hotKeyRegistrar.teardownCount == 1)
  }
}
