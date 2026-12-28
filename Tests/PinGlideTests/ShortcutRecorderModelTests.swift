import AppKit
import Carbon
import Foundation
import Testing

@testable import PinGlide

@MainActor
private final class RecorderHarness {
  let directory: URL
  let store: HostSettingsStore
  let registrar = FakeHotKeyRegistrar()
  let symbolic = FakeSymbolicHotKeyProvider()
  let menu = FakeMainMenuShortcutProvider()
  let monitor = FakeLocalKeyEventMonitor()
  let scheduler = ManualRetryScheduler()
  let session = SessionStateProvider()
  let clipboard = RecordingClipboardPasteboard()
  let secureInput = FakeSecureEventInputChecker()
  let controller: GlobalHotKeyController
  let model: ShortcutRecorderModel
  let oldChord: ShortcutChord
  let newChord: ShortcutChord
  let command = ShortcutModifiers(control: false, option: false, shift: false, command: true)
  let optionCommand = ShortcutModifiers(
    control: false, option: true, shift: false, command: true)

  init(
    savedShortcut: ShortcutChord? = nil,
    failureProvider: ((ShortcutChord) -> HotKeyRegistrationError?)? = nil,
    symbolicHotKeys: Set<ShortcutChord> = [],
    menuBindings: Set<MenuShortcutBinding> = [],
    restore: Bool = true
  ) throws {
    directory = try makeTemporaryDirectory(prefix: "pinglide-recorder")
    store = HostSettingsStore(directory: directory)
    if let savedShortcut {
      try store.save(HostSettings(shortcut: savedShortcut))
    }
    oldChord = ShortcutChord(keyCode: UInt32(kVK_ANSI_B), modifiers: optionCommand)
    newChord = ShortcutChord(keyCode: UInt32(kVK_ANSI_K), modifiers: optionCommand)
    controller = GlobalHotKeyController(
      settingsStore: store,
      registrar: registrar,
      sessionState: session,
      latestOtpProvider: { nil },
      clipboardWriter: OtpClipboardWriter(sessionState: session, pasteboard: clipboard),
      secureEventInputChecker: secureInput
    )
    registrar.failureProvider = failureProvider
    symbolic.hotKeys = symbolicHotKeys
    menu.bindings = menuBindings
    if restore {
      controller.restoreSavedShortcut()
    }
    let keyMap: [Int: String] = [
      kVK_ANSI_C: "c", kVK_ANSI_V: "v", kVK_ANSI_K: "k", kVK_Space: " ",
    ]
    model = ShortcutRecorderModel(
      services: ShortcutServices(
        hotKeyController: controller,
        eventMonitor: monitor,
        symbolicHotKeyProvider: symbolic,
        mainMenuShortcutProvider: menu,
        keyEquivalentResolver: { keyCode in keyMap[Int(keyCode)] },
        timerScheduler: scheduler
      )
    )
  }

  func cleanup() {
    model.cancelInteraction()
    controller.teardown()
    removeTemporaryDirectory(directory)
  }

  func arm() {
    model.toggleRecording()
  }

  func press(
    _ keyCode: Int, _ modifiers: ShortcutModifiers, hasFunctionFlag: Bool = false,
    isRepeat: Bool = false
  ) -> Bool {
    monitor.emit(
      .keyDown(
        keyCode: UInt32(keyCode), modifiers: modifiers, hasFunctionFlag: hasFunctionFlag,
        isRepeat: isRepeat))
  }

  func release(_ keyCode: Int, _ modifiers: ShortcutModifiers) -> Bool {
    monitor.emit(.keyUp(keyCode: UInt32(keyCode), modifiers: modifiers))
  }

  func flags(_ modifiers: ShortcutModifiers) -> Bool {
    monitor.emit(.flagsChanged(modifiers: modifiers, hasFunctionFlag: false))
  }

  func corruptSettingsFile() throws {
    try store.paths.ensureDirectory()
    try Data("{\"version\": 1, \"language\":".utf8).write(to: store.paths.settingsFileURL)
  }
}

@Suite("ShortcutRecorderModel")
@MainActor
struct ShortcutRecorderModelTests {
  @Test("arming pauses active hotkey, previews held modifiers, and cancel resumes it")
  func armingPreviewAndCancel() throws {
    let harness = try RecorderHarness(savedShortcut: nil)
    defer { harness.cleanup() }
    #expect(harness.controller.applyShortcut(harness.oldChord) == nil)
    #expect(harness.registrar.registeredChords == [harness.oldChord])

    harness.arm()
    #expect(harness.model.isRecording)
    #expect(harness.monitor.isRunning)
    #expect(harness.registrar.registeredChords.isEmpty)
    #expect(harness.model.heldModifiers == .none)

    let shiftCommand = ShortcutModifiers(
      control: false, option: false, shift: true, command: true)
    #expect(!harness.flags(shiftCommand))
    #expect(harness.model.heldModifiers == shiftCommand)
    #expect(ShortcutFormatter.modifierSymbols(harness.model.heldModifiers) == "⇧⌘")

    harness.model.cancelRecording()
    #expect(!harness.model.isRecording)
    #expect(!harness.monitor.isRunning)
    #expect(harness.model.heldModifiers == .none)
    #expect(harness.registrar.registeredChords == [harness.oldChord])
  }

  @Test("tier 1 orphaned keyUp warns after 500 ms unless a valid chord arrives")
  func tier1OrphanedKeyUp() throws {
    let harness = try RecorderHarness(savedShortcut: nil)
    defer { harness.cleanup() }
    #expect(harness.controller.applyShortcut(harness.oldChord) == nil)
    harness.arm()
    #expect(!harness.flags(harness.optionCommand))
    #expect(harness.release(kVK_ANSI_V, harness.optionCommand))
    #expect(harness.scheduler.entries.count == 1)
    #expect(harness.scheduler.scheduledDelays == [0.5])
    #expect(!harness.flags(.none))
    #expect(harness.scheduler.entries.count == 1)
    #expect(harness.model.feedback == nil)
    harness.scheduler.runNext()
    #expect(harness.model.feedback == .error("shortcut.hint.orphaned_keyup"))
    #expect(harness.model.isRecording)

    harness.model.cancelInteraction()
    harness.model.refreshExternalState()
    harness.arm()
    #expect(!harness.flags(harness.optionCommand))
    #expect(harness.release(kVK_ANSI_V, harness.optionCommand))
    #expect(harness.scheduler.entries.count == 1)
    #expect(harness.press(kVK_ANSI_V, harness.optionCommand))
    #expect(harness.model.feedback == nil)
    #expect(!harness.model.isRecording)
    #expect(harness.controller.savedShortcut?.keyCode == UInt32(kVK_ANSI_V))
    #expect(harness.controller.savedShortcut?.modifiers == harness.optionCommand)
    #expect(harness.scheduler.entries.isEmpty)
  }

  @Test("trailing Space or Return keyUp never misfires and tier 2 guides on release")
  func tier1GuardAndTier2() throws {
    let harness = try RecorderHarness(savedShortcut: nil)
    defer { harness.cleanup() }
    harness.arm()
    #expect(harness.release(kVK_Space, .none))
    #expect(harness.release(kVK_Return, .none))
    #expect(harness.scheduler.entries.isEmpty)
    #expect(harness.model.feedback == nil)
    #expect(harness.model.isRecording)

    #expect(!harness.flags(harness.command))
    #expect(!harness.flags(.none))
    #expect(harness.scheduler.scheduledDelays == [0.5])
    harness.scheduler.runNext()
    #expect(harness.model.feedback == .info("shortcut.hint.modifiers_only"))
    #expect(harness.model.isRecording)

    #expect(!harness.flags(harness.command))
    #expect(!harness.flags(.none))
    let pending = harness.scheduler.entries.count
    #expect(pending == 1)
    #expect(!harness.flags(harness.optionCommand))
    #expect(harness.scheduler.entries.isEmpty)
    #expect(!harness.scheduler.cancelledTokens.isEmpty)
  }

  @Test("menu and system conflicts block while preserving previous shortcut")
  func conflictRejections() throws {
    let command = ShortcutModifiers(control: false, option: false, shift: false, command: true)
    let optionCommand = ShortcutModifiers(
      control: false, option: true, shift: false, command: true)
    let menuHarness = try RecorderHarness(
      savedShortcut: nil,
      menuBindings: [MenuShortcutBinding(keyEquivalent: "c", modifiers: command)]
    )
    defer { menuHarness.cleanup() }
    #expect(menuHarness.controller.applyShortcut(menuHarness.oldChord) == nil)
    menuHarness.arm()
    #expect(!menuHarness.flags(menuHarness.command))
    #expect(menuHarness.press(kVK_ANSI_C, menuHarness.command))
    #expect(menuHarness.model.feedback == .error("shortcut.error.menu_conflict"))
    #expect(!menuHarness.model.isRecording)
    #expect(menuHarness.controller.savedShortcut == menuHarness.oldChord)
    #expect(menuHarness.registrar.registeredChords == [menuHarness.oldChord])
    #expect(menuHarness.store.load().settings.shortcut == menuHarness.oldChord)

    let symbolicChord = ShortcutChord(keyCode: UInt32(kVK_ANSI_V), modifiers: optionCommand)
    let systemHarness = try RecorderHarness(
      savedShortcut: nil, symbolicHotKeys: [symbolicChord])
    defer { systemHarness.cleanup() }
    #expect(systemHarness.controller.applyShortcut(systemHarness.oldChord) == nil)
    systemHarness.arm()
    #expect(!systemHarness.flags(optionCommand))
    #expect(systemHarness.press(kVK_ANSI_V, optionCommand))
    #expect(systemHarness.model.feedback == .error("shortcut.error.system_conflict"))
    #expect(systemHarness.controller.savedShortcut == systemHarness.oldChord)
    #expect(systemHarness.registrar.registeredChords == [systemHarness.oldChord])
  }

  @Test("common shortcut requires confirmation and commits atomically after Use anyway")
  func commonConfirmationFlow() throws {
    let harness = try RecorderHarness(savedShortcut: nil)
    defer { harness.cleanup() }
    #expect(harness.controller.applyShortcut(harness.oldChord) == nil)
    harness.model.refreshExternalState()
    harness.arm()
    #expect(!harness.flags(harness.command))
    #expect(harness.press(kVK_ANSI_C, harness.command))
    #expect(!harness.model.isRecording)
    #expect(harness.model.pendingCommonChord?.keyCode == UInt32(kVK_ANSI_C))
    #expect(harness.model.feedback == nil)
    #expect(harness.registrar.registeredChords == [harness.oldChord])

    harness.model.cancelCommon()
    #expect(harness.model.pendingCommonChord == nil)
    #expect(harness.model.savedShortcut == harness.oldChord)
    #expect(harness.registrar.registeredChords == [harness.oldChord])

    harness.arm()
    #expect(harness.press(kVK_ANSI_C, harness.command))
    harness.model.confirmCommon()
    #expect(harness.model.pendingCommonChord == nil)
    #expect(harness.model.savedShortcut?.keyCode == UInt32(kVK_ANSI_C))
    #expect(harness.model.savedShortcut?.modifiers == harness.command)
    #expect(harness.model.feedback == nil)
    #expect(harness.registrar.registeredChords.map(\.keyCode) == [UInt32(kVK_ANSI_C)])
    #expect(harness.store.load().settings.shortcut?.keyCode == UInt32(kVK_ANSI_C))
  }

  @Test("valid chord, Esc, and registration or save errors keep state consistent")
  func commitAndFailurePaths() throws {
    let harness = try RecorderHarness(savedShortcut: nil)
    defer { harness.cleanup() }
    #expect(harness.controller.applyShortcut(harness.oldChord) == nil)
    harness.arm()
    #expect(harness.press(kVK_Escape, .none))
    #expect(!harness.model.isRecording)
    #expect(harness.registrar.registeredChords == [harness.oldChord])

    harness.arm()
    #expect(!harness.flags(harness.optionCommand))
    #expect(harness.press(kVK_ANSI_K, harness.optionCommand))
    #expect(harness.model.savedShortcut == harness.newChord)
    #expect(harness.model.feedback == nil)
    #expect(harness.registrar.registeredChords == [harness.newChord])
    #expect(harness.store.load().settings.shortcut == harness.newChord)

    harness.registrar.failureProvider = { chord in
      chord == harness.oldChord ? .macosDeclined : nil
    }
    harness.arm()
    #expect(!harness.flags(harness.optionCommand))
    #expect(harness.press(kVK_ANSI_B, harness.optionCommand))
    #expect(harness.model.feedback == .error("shortcut.error.macos_declined"))
    #expect(harness.model.savedShortcut == harness.newChord)
    #expect(harness.registrar.registeredChords == [harness.newChord])
    harness.registrar.failureProvider = nil

    try harness.corruptSettingsFile()
    harness.arm()
    #expect(harness.press(kVK_ANSI_C, harness.optionCommand))
    #expect(harness.model.feedback == .error("settings.error.save_failed"))
    #expect(harness.model.savedShortcut == harness.newChord)
    #expect(harness.registrar.registeredChords == [harness.newChord])
  }

  @Test("startup conflict surfaces on refresh and clears only after commit or clear")
  func startupConflictAndClear() throws {
    let optionCommand = ShortcutModifiers(
      control: false, option: true, shift: false, command: true)
    let saved = ShortcutChord(keyCode: UInt32(kVK_ANSI_V), modifiers: optionCommand)
    let harness = try RecorderHarness(
      savedShortcut: saved,
      failureProvider: { chord in chord == saved ? .conflict : nil }
    )
    defer { harness.cleanup() }
    #expect(harness.controller.startupConflict == .conflict)
    harness.model.refreshExternalState()
    #expect(harness.model.feedback == .error("shortcut.error.system_conflict"))
    #expect(harness.model.savedShortcut == saved)
    #expect(harness.store.load().settings.shortcut == saved)

    harness.model.clear()
    #expect(harness.model.savedShortcut == nil)
    #expect(harness.model.feedback == nil)
    #expect(harness.store.load().settings.shortcut == nil)

    harness.registrar.failureProvider = nil
    #expect(harness.controller.applyShortcut(saved) == nil)
    harness.model.refreshExternalState()
    #expect(harness.model.feedback == nil)
  }

  @Test("tier 1 survives sequential multi-modifier release and still warns")
  func tier1MultiModifierRelease() throws {
    let harness = try RecorderHarness(savedShortcut: nil)
    defer { harness.cleanup() }
    harness.arm()
    #expect(!harness.flags(harness.optionCommand))
    #expect(harness.release(kVK_ANSI_V, harness.optionCommand))
    #expect(harness.scheduler.entries.count == 1)
    #expect(!harness.flags(harness.command))
    #expect(harness.scheduler.entries.count == 1)
    #expect(harness.scheduler.cancelledTokens.isEmpty)
    #expect(!harness.flags(.none))
    #expect(harness.scheduler.entries.count == 1)
    harness.scheduler.runNext()
    #expect(harness.model.feedback == .error("shortcut.hint.orphaned_keyup"))
    #expect(harness.model.isRecording)
  }

  @Test("tier 2 timer cancels when a valid chord keyDown arrives within 500 ms")
  func tier2CancelledByValidChord() throws {
    let harness = try RecorderHarness(savedShortcut: nil)
    defer { harness.cleanup() }
    harness.arm()
    #expect(!harness.flags(harness.command))
    #expect(!harness.flags(.none))
    #expect(harness.scheduler.entries.count == 1)
    #expect(harness.press(kVK_ANSI_K, harness.optionCommand))
    #expect(harness.scheduler.entries.isEmpty)
    #expect(!harness.scheduler.cancelledTokens.isEmpty)
    #expect(harness.model.feedback == nil)
    #expect(!harness.model.isRecording)
    #expect(harness.model.savedShortcut == harness.newChord)
    #expect(harness.registrar.registeredChords == [harness.newChord])
  }
}

@Suite("Shortcut recorder cancellation and clear")
@MainActor
struct ShortcutRecorderCancellationTests {
  @Test("cancel recording clears recording hints and restores startup conflict")
  func cancelRestoresIdleFeedback() throws {
    let harness = try RecorderHarness(savedShortcut: nil)
    defer { harness.cleanup() }
    #expect(harness.controller.applyShortcut(harness.oldChord) == nil)
    harness.model.refreshExternalState()
    harness.arm()
    #expect(harness.press(kVK_ANSI_A, .none))
    #expect(harness.model.feedback == .info("shortcut.hint.modifiers_only"))
    #expect(harness.press(kVK_Escape, .none))
    #expect(!harness.model.isRecording)
    #expect(harness.model.feedback == nil)
    #expect(harness.registrar.registeredChords == [harness.oldChord])

    let optionCommand = ShortcutModifiers(
      control: false, option: true, shift: false, command: true)
    let saved = ShortcutChord(keyCode: UInt32(kVK_ANSI_V), modifiers: optionCommand)
    let conflict = try RecorderHarness(
      savedShortcut: saved,
      failureProvider: { chord in chord == saved ? .conflict : nil }
    )
    defer { conflict.cleanup() }
    conflict.model.refreshExternalState()
    #expect(conflict.model.feedback == .error("shortcut.error.system_conflict"))
    conflict.arm()
    #expect(conflict.model.feedback == nil)
    conflict.model.toggleRecording()
    #expect(conflict.model.feedback == .error("shortcut.error.system_conflict"))
    #expect(!conflict.model.isRecording)
  }

  @Test("resume failure on cancel surfaces registration conflict")
  func resumeFailureSurfacesConflict() throws {
    let harness = try RecorderHarness(savedShortcut: nil)
    defer { harness.cleanup() }
    #expect(harness.controller.applyShortcut(harness.oldChord) == nil)
    harness.arm()
    harness.registrar.failureProvider = { chord in
      chord == harness.oldChord ? .conflict : nil
    }
    harness.model.cancelRecording()
    #expect(!harness.model.isRecording)
    #expect(harness.model.feedback == .error("shortcut.error.system_conflict"))
    #expect(harness.controller.startupConflict == .conflict)
    #expect(!harness.controller.isRegistered)
    #expect(harness.store.load().settings.shortcut == harness.oldChord)
  }

  @Test("repeat keys, system media key, and clear while recording behave consistently")
  func repeatMediaKeyAndClearWhileRecording() throws {
    let harness = try RecorderHarness(savedShortcut: nil)
    defer { harness.cleanup() }
    #expect(harness.controller.applyShortcut(harness.oldChord) == nil)
    harness.model.refreshExternalState()
    harness.arm()
    #expect(!harness.flags(harness.optionCommand))
    #expect(harness.press(kVK_ANSI_K, harness.optionCommand, isRepeat: true))
    #expect(harness.model.isRecording)
    #expect(harness.model.savedShortcut == harness.oldChord)
    #expect(harness.scheduler.entries.isEmpty)
    #expect(harness.monitor.emit(.systemMediaKey))
    #expect(harness.model.feedback == .info("shortcut.hint.modifiers_only"))
    #expect(harness.model.isRecording)

    harness.model.clear()
    #expect(!harness.model.isRecording)
    #expect(!harness.monitor.isRunning)
    #expect(harness.model.savedShortcut == nil)
    #expect(harness.model.feedback == nil)
    #expect(harness.store.load().settings.shortcut == nil)
    #expect(!harness.controller.isRegistered)
  }

  @Test("clear reflects save failure without dropping the active shortcut")
  func clearFailure() throws {
    let harness = try RecorderHarness(savedShortcut: nil)
    defer { harness.cleanup() }
    #expect(harness.controller.applyShortcut(harness.oldChord) == nil)
    try harness.corruptSettingsFile()
    harness.model.clear()
    #expect(harness.model.feedback == .error("settings.error.save_failed"))
    #expect(harness.model.savedShortcut == harness.oldChord)
    #expect(harness.registrar.registeredChords == [harness.oldChord])
  }
}
