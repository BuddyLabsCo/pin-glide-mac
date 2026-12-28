import AppKit
import Carbon
import Foundation
import Testing

@testable import PinGlide

private final class LatestOtpBox {
  var handle: (any LatestOtpHandle)?
}

private final class EpochFlipOtpHandle: LatestOtpHandle, @unchecked Sendable {
  private let session: SessionStateProvider

  init(session: SessionStateProvider) {
    self.session = session
  }

  func code() -> String {
    session.updateLocked()
    return "482913"
  }

  func order() -> UInt64 { 1 }
  func isCurrent() -> Bool { true }
}

@MainActor
private final class GlobalHotKeyHarness {
  let directory: URL
  let store: HostSettingsStore
  let registrar = FakeHotKeyRegistrar()
  let session = SessionStateProvider()
  let clipboard = RecordingClipboardPasteboard()
  let secureInput = FakeSecureEventInputChecker()
  let otpBox = LatestOtpBox()
  let controller: GlobalHotKeyController
  let optionCommand = ShortcutModifiers(
    control: false, option: true, shift: false, command: true)
  let oldChord: ShortcutChord
  let newChord: ShortcutChord

  init(settings: HostSettings? = nil, epoch: UInt64? = 3, restore: Bool = true) throws {
    directory = try makeTemporaryDirectory(prefix: "pinglide-hotkey")
    store = HostSettingsStore(directory: directory)
    if let settings {
      try store.save(settings)
    }
    if let epoch {
      session.updateUnlocked(epoch)
    }
    oldChord = ShortcutChord(keyCode: UInt32(kVK_ANSI_B), modifiers: optionCommand)
    newChord = ShortcutChord(keyCode: UInt32(kVK_ANSI_V), modifiers: optionCommand)
    controller = GlobalHotKeyController(
      settingsStore: store,
      registrar: registrar,
      sessionState: session,
      latestOtpProvider: { [otpBox] in otpBox.handle },
      clipboardWriter: OtpClipboardWriter(sessionState: session, pasteboard: clipboard),
      secureEventInputChecker: secureInput
    )
    if restore {
      controller.restoreSavedShortcut()
    }
  }

  func cleanup() {
    controller.teardown()
    removeTemporaryDirectory(directory)
  }

  func corruptSettingsFile() throws {
    try store.paths.ensureDirectory()
    try Data("{\"version\": 1, \"language\":".utf8).write(to: store.paths.settingsFileURL)
  }
}

@Suite("GlobalHotKeyController")
@MainActor
struct GlobalHotKeyControllerTests {
  @Test("startup restore registers saved shortcut and preserves file on -9878 and -9868")
  func startupRestoreAndConflicts() throws {
    let optionCommand = ShortcutModifiers(
      control: false, option: true, shift: false, command: true)
    let saved = ShortcutChord(keyCode: UInt32(kVK_ANSI_V), modifiers: optionCommand)

    let success = try GlobalHotKeyHarness(settings: HostSettings(shortcut: saved))
    defer { success.cleanup() }
    #expect(success.controller.savedShortcut == saved)
    #expect(success.controller.isRegistered)
    #expect(success.registrar.registeredChords == [saved])
    #expect(success.controller.startupConflict == nil)

    for (error, key) in [
      (HotKeyRegistrationError.conflict, "shortcut.error.system_conflict"),
      (.macosDeclined, "shortcut.error.macos_declined"),
    ] {
      let failing = try GlobalHotKeyHarness(
        settings: HostSettings(shortcut: saved), restore: false)
      defer { failing.cleanup() }
      failing.registrar.failureProvider = { _ in error }
      failing.controller.restoreSavedShortcut()
      #expect(failing.controller.savedShortcut == saved)
      #expect(!failing.controller.isRegistered)
      #expect(failing.controller.startupConflict == error)
      #expect(error.localizedErrorKey == key)
      #expect(failing.store.load().settings.shortcut == saved)
    }
    #expect(HotKeyRegistrationError(status: -9_878) == .conflict)
    #expect(HotKeyRegistrationError(status: -9_868) == .macosDeclined)
  }

  @Test("hotkey trigger copies current OTP and suppresses locked, paused, secure, stale, or absent")
  func triggerSafetyAndCopy() throws {
    let harness = try GlobalHotKeyHarness(epoch: 3)
    defer { harness.cleanup() }
    let chord = harness.newChord
    #expect(harness.controller.applyShortcut(chord) == nil)
    let token = try #require(harness.registrar.registrations.last?.token)
    let otp = FakeLatestOtpHandle(code: "482913")
    harness.otpBox.handle = otp

    harness.registrar.simulatePress()
    #expect(harness.clipboard.writeCalls == 1)
    let item = try #require(harness.clipboard.items.first)
    #expect(item.string(forType: .string) == "482913")
    #expect(item.types.contains(OtpClipboardWriter.transientType))
    #expect(item.types.contains(OtpClipboardWriter.concealedType))

    harness.secureInput.isSecure = true
    harness.registrar.simulatePress()
    #expect(harness.clipboard.writeCalls == 1)
    harness.secureInput.isSecure = false

    harness.session.updateLocked()
    harness.registrar.simulatePress()
    #expect(harness.clipboard.writeCalls == 1)
    harness.session.updateUnlocked(3)

    harness.otpBox.handle = nil
    harness.registrar.simulatePress()
    #expect(harness.clipboard.writeCalls == 1)

    harness.otpBox.handle = otp
    otp.isCurrentValue = false
    harness.registrar.simulatePress()
    #expect(harness.clipboard.writeCalls == 1)
    otp.isCurrentValue = true

    harness.controller.pauseForRecording()
    harness.registrar.onHotKeyPressed?(token)
    #expect(harness.clipboard.writeCalls == 1)
    harness.controller.resumeAfterRecording()
    #expect(harness.controller.isRegistered)

    harness.clipboard.result = false
    harness.registrar.simulatePress()
    #expect(harness.clipboard.writeCalls == 2)
    #expect(harness.clipboard.items.count == 1)
    #expect(otp.isCurrent())
    #expect(otp.code() == "482913")

    harness.clipboard.result = true
    harness.registrar.onHotKeyPressed?(HotKeyRegistrationToken(rawValue: 9_999))
    #expect(harness.clipboard.writeCalls == 2)
    harness.registrar.simulatePress()
    #expect(harness.clipboard.writeCalls == 3)
    #expect(harness.clipboard.items.last?.string(forType: .string) == "482913")
  }

  @Test("epoch flip during OTP read aborts clipboard write")
  func epochFlipAbortsCopy() throws {
    let harness = try GlobalHotKeyHarness(epoch: 3)
    defer { harness.cleanup() }
    #expect(harness.controller.applyShortcut(harness.newChord) == nil)
    let flipping = EpochFlipOtpHandle(session: harness.session)
    harness.otpBox.handle = flipping
    harness.registrar.simulatePress()
    #expect(harness.clipboard.writeCalls == 0)
  }

  @Test("atomic commit registers candidate before save and unregisters previous after")
  func atomicCommitOrder() throws {
    let harness = try GlobalHotKeyHarness(settings: HostSettings(shortcut: nil))
    defer { harness.cleanup() }
    #expect(harness.controller.applyShortcut(harness.oldChord) == nil)
    let oldToken = try #require(harness.registrar.registrations.last?.token)
    harness.registrar.resetEvents()

    harness.registrar.onRegister = { chord in
      guard chord == harness.newChord else { return }
      #expect(harness.store.load().settings.shortcut == harness.oldChord)
    }
    harness.registrar.onUnregister = { token in
      #expect(token == oldToken)
      #expect(harness.store.load().settings.shortcut == harness.newChord)
    }
    #expect(harness.controller.applyShortcut(harness.newChord) == nil)
    #expect(harness.registrar.events.first?.hasPrefix("register:") == true)
    #expect(harness.registrar.events.last?.hasPrefix("unregister:") == true)
    #expect(harness.controller.savedShortcut == harness.newChord)
    #expect(harness.registrar.registeredChords == [harness.newChord])
    #expect(harness.store.load().settings.shortcut == harness.newChord)
  }

  @Test("registration failure and save failure roll back while preserving previous shortcut")
  func rollbackPaths() throws {
    let harness = try GlobalHotKeyHarness(settings: HostSettings(shortcut: nil))
    defer { harness.cleanup() }
    #expect(harness.controller.applyShortcut(harness.oldChord) == nil)

    for error in [HotKeyRegistrationError.conflict, .macosDeclined] {
      harness.registrar.failureProvider = { chord in
        chord == harness.newChord ? error : nil
      }
      #expect(
        harness.controller.applyShortcut(harness.newChord)
          == .registrationFailed(error))
      #expect(harness.controller.savedShortcut == harness.oldChord)
      #expect(harness.registrar.registeredChords == [harness.oldChord])
      #expect(harness.store.load().settings.shortcut == harness.oldChord)
    }
    harness.registrar.failureProvider = nil

    try harness.corruptSettingsFile()
    let corruptData = try Data(contentsOf: harness.store.paths.settingsFileURL)
    #expect(harness.controller.applyShortcut(harness.newChord) == .saveFailed)
    #expect(harness.controller.savedShortcut == harness.oldChord)
    #expect(harness.registrar.registeredChords == [harness.oldChord])
    #expect(try Data(contentsOf: harness.store.paths.settingsFileURL) == corruptData)

    harness.controller.pauseForRecording()
    #expect(harness.controller.applyShortcut(harness.newChord) == .saveFailed)
    #expect(harness.registrar.registeredChords == [harness.oldChord])
    #expect(harness.controller.isRegistered)
  }

  @Test("same chord while paused re-registers without duplicate unregister")
  func sameChordFastPath() throws {
    let harness = try GlobalHotKeyHarness(settings: HostSettings(shortcut: nil))
    defer { harness.cleanup() }
    #expect(harness.controller.applyShortcut(harness.newChord) == nil)
    harness.registrar.resetEvents()
    #expect(harness.controller.applyShortcut(harness.newChord) == nil)
    #expect(harness.registrar.events.isEmpty)
    harness.controller.pauseForRecording()
    #expect(!harness.controller.isRegistered)
    #expect(harness.controller.applyShortcut(harness.newChord) == nil)
    #expect(harness.controller.isRegistered)
    #expect(harness.registrar.registeredChords == [harness.newChord])
  }

  @Test("clear persists nil and teardown never touches clipboard")
  func clearAndTeardown() throws {
    let harness = try GlobalHotKeyHarness(settings: HostSettings(shortcut: nil))
    defer { harness.cleanup() }
    #expect(harness.controller.applyShortcut(harness.oldChord) == nil)
    #expect(harness.controller.clearShortcut() == nil)
    #expect(harness.controller.savedShortcut == nil)
    #expect(!harness.controller.isRegistered)
    #expect(harness.store.load().settings.shortcut == nil)

    #expect(harness.controller.applyShortcut(harness.oldChord) == nil)
    try harness.corruptSettingsFile()
    let corruptData = try Data(contentsOf: harness.store.paths.settingsFileURL)
    #expect(harness.controller.clearShortcut() == .saveFailed)
    #expect(harness.controller.savedShortcut == harness.oldChord)
    #expect(harness.registrar.registeredChords == [harness.oldChord])
    #expect(try Data(contentsOf: harness.store.paths.settingsFileURL) == corruptData)

    harness.controller.teardown()
    #expect(harness.registrar.teardownCount == 1)
    #expect(harness.clipboard.writeCalls == 0)
  }

  @Test("terminated controller rejects mutating APIs without registering or saving")
  func terminatedGuards() throws {
    let optionCommand = ShortcutModifiers(
      control: false, option: true, shift: false, command: true)
    let saved = ShortcutChord(keyCode: UInt32(kVK_ANSI_V), modifiers: optionCommand)
    let harness = try GlobalHotKeyHarness(settings: HostSettings(shortcut: saved))
    defer { harness.cleanup() }
    #expect(harness.controller.isRegistered)
    harness.controller.teardown()
    harness.registrar.resetEvents()

    harness.controller.restoreSavedShortcut()
    #expect(harness.controller.applyShortcut(harness.newChord) == .terminated)
    #expect(harness.controller.clearShortcut() == .terminated)
    #expect(harness.registrar.events.isEmpty)
    #expect(harness.controller.savedShortcut == saved)
    #expect(harness.store.load().settings.shortcut == saved)
  }

  @Test("clear resolves startup conflict and removes persisted chord")
  func clearStartupConflict() throws {
    let optionCommand = ShortcutModifiers(
      control: false, option: true, shift: false, command: true)
    let saved = ShortcutChord(keyCode: UInt32(kVK_ANSI_V), modifiers: optionCommand)
    let harness = try GlobalHotKeyHarness(
      settings: HostSettings(shortcut: saved), restore: false)
    defer { harness.cleanup() }
    harness.registrar.failureProvider = { _ in .conflict }
    harness.controller.restoreSavedShortcut()
    #expect(harness.controller.startupConflict == .conflict)
    #expect(harness.controller.clearShortcut() == nil)
    #expect(harness.controller.savedShortcut == nil)
    #expect(harness.controller.startupConflict == nil)
    #expect(harness.store.load().settings.shortcut == nil)
  }
}
