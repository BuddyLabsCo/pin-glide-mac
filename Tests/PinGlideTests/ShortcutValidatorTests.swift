import AppKit
import Carbon
import Foundation
import Testing

@testable import PinGlide

@MainActor
private func makeKeyResolver() -> @MainActor (UInt32) -> String? {
  let map: [Int: String] = [
    kVK_ANSI_A: "a", kVK_ANSI_B: "b", kVK_ANSI_C: "c", kVK_ANSI_D: "d",
    kVK_ANSI_E: "e", kVK_ANSI_F: "f", kVK_ANSI_G: "g", kVK_ANSI_H: "h",
    kVK_ANSI_I: "i", kVK_ANSI_J: "j", kVK_ANSI_K: "k", kVK_ANSI_L: "l",
    kVK_ANSI_M: "m", kVK_ANSI_N: "n", kVK_ANSI_O: "o", kVK_ANSI_P: "p",
    kVK_ANSI_Q: "q", kVK_ANSI_R: "r", kVK_ANSI_S: "s", kVK_ANSI_T: "t",
    kVK_ANSI_U: "u", kVK_ANSI_V: "v", kVK_ANSI_W: "w", kVK_ANSI_X: "x",
    kVK_ANSI_Y: "y", kVK_ANSI_Z: "z", kVK_ANSI_0: "0", kVK_ANSI_1: "1",
    kVK_ANSI_2: "2", kVK_ANSI_3: "3", kVK_ANSI_4: "4", kVK_ANSI_5: "5",
    kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9",
    kVK_ANSI_Comma: ",", kVK_ANSI_Period: ".", kVK_ANSI_Grave: "`",
    kVK_Space: " ", kVK_Tab: "\t", kVK_Return: "\r", kVK_Escape: "\u{1b}",
  ]
  return { keyCode in map[Int(keyCode)] }
}

@MainActor
private struct ValidatorHarness {
  let symbolic = FakeSymbolicHotKeyProvider()
  let menu = FakeMainMenuShortcutProvider()
  let validator: ShortcutValidator

  init() {
    validator = ShortcutValidator(
      symbolicHotKeyProvider: symbolic,
      mainMenuShortcutProvider: menu,
      keyEquivalentResolver: makeKeyResolver()
    )
  }

  func validate(
    _ keyCode: Int, _ modifiers: ShortcutModifiers, hasFunctionFlag: Bool = false
  ) -> ShortcutValidationOutcome {
    validator.validate(
      keyCode: UInt32(keyCode), modifiers: modifiers, hasFunctionFlag: hasFunctionFlag)
  }
}

@MainActor
private let command = ShortcutModifiers(control: false, option: false, shift: false, command: true)
@MainActor
private let option = ShortcutModifiers(control: false, option: true, shift: false, command: false)
@MainActor
private let shift = ShortcutModifiers(control: false, option: false, shift: true, command: false)

@Suite("ShortcutValidator")
@MainActor
struct ShortcutValidatorTests {
  @Test("step 1 rejects missing modifiers, modifier keys, Esc, CapsLock, media, and Fn")
  func chordRulesRejected() {
    let harness = ValidatorHarness()
    #expect(harness.validate(kVK_ANSI_A, .none) == .rejected(.invalidChord))
    #expect(harness.validate(kVK_Command, command) == .rejected(.invalidChord))
    #expect(harness.validate(kVK_RightShift, command) == .rejected(.invalidChord))
    #expect(harness.validate(kVK_Escape, command) == .rejected(.invalidChord))
    #expect(harness.validate(kVK_Escape, optionCommand()) == .rejected(.invalidChord))
    #expect(harness.validate(kVK_CapsLock, command) == .rejected(.invalidChord))
    #expect(harness.validate(kVK_Function, command) == .rejected(.invalidChord))
    #expect(harness.validate(kVK_VolumeUp, command) == .rejected(.invalidChord))
    #expect(harness.validate(kVK_VolumeDown, command) == .rejected(.invalidChord))
    #expect(harness.validate(kVK_Mute, command) == .rejected(.invalidChord))
    #expect(harness.validate(0x7F, command) == .rejected(.invalidChord))
    #expect(
      harness.validate(kVK_ANSI_A, command, hasFunctionFlag: true) == .rejected(.invalidChord))
  }

  @Test("step 1 allows Fn flag on inherent function keys and option modifiers")
  func chordRulesAllowed() {
    let harness = ValidatorHarness()
    #expect(
      harness.validate(kVK_F1, shift, hasFunctionFlag: true)
        == .valid(ShortcutChord(keyCode: UInt32(kVK_F1), modifiers: shift)))
    #expect(
      harness.validate(kVK_F20, shift, hasFunctionFlag: true)
        == .valid(ShortcutChord(keyCode: UInt32(kVK_F20), modifiers: shift)))
    #expect(
      harness.validate(kVK_Home, shift, hasFunctionFlag: true)
        == .valid(ShortcutChord(keyCode: UInt32(kVK_Home), modifiers: shift)))
    #expect(
      harness.validate(kVK_PageDown, shift, hasFunctionFlag: true)
        == .valid(ShortcutChord(keyCode: UInt32(kVK_PageDown), modifiers: shift)))
    #expect(
      harness.validate(kVK_ANSI_V, option)
        == .valid(ShortcutChord(keyCode: UInt32(kVK_ANSI_V), modifiers: option)))
    let optionShift = ShortcutModifiers(control: false, option: true, shift: true, command: false)
    #expect(
      harness.validate(kVK_ANSI_V, optionShift)
        == .valid(ShortcutChord(keyCode: UInt32(kVK_ANSI_V), modifiers: optionShift)))
  }

  @Test("shift-only rejects printable, Space, Return, Backspace, Tab, and arrows")
  func shiftOnlyRestrictions() {
    let harness = ValidatorHarness()
    for key in [kVK_ANSI_A, kVK_ANSI_1, kVK_Space, kVK_Return, kVK_Delete, kVK_Tab] {
      #expect(harness.validate(key, shift) == .rejected(.invalidChord))
    }
    for key in [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow] {
      #expect(harness.validate(key, shift) == .rejected(.invalidChord))
    }
    #expect(harness.validate(kVK_F1, shift) != .rejected(.invalidChord))
    #expect(harness.validate(kVK_F12, shift) != .rejected(.invalidChord))
    for key in [kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown] {
      #expect(harness.validate(key, shift) != .rejected(.invalidChord))
    }
  }

  @Test("validation order prefers chord rules, then menu, then symbolic hotkeys, then common")
  func strictValidationOrder() {
    let harness = ValidatorHarness()
    harness.menu.bindings = [
      MenuShortcutBinding(keyEquivalent: "c", modifiers: command),
      MenuShortcutBinding(keyEquivalent: "e", modifiers: option),
      MenuShortcutBinding(keyEquivalent: "Z", modifiers: command),
    ]
    harness.symbolic.hotKeys = [
      ShortcutChord(keyCode: UInt32(kVK_ANSI_C), modifiers: command),
      ShortcutChord(keyCode: UInt32(kVK_ANSI_E), modifiers: option),
      ShortcutChord(keyCode: UInt32(kVK_Space), modifiers: command),
    ]
    // Step 1 beats all later steps.
    #expect(harness.validate(kVK_Escape, optionCommand()) == .rejected(.invalidChord))
    // Step 2 beats step 3.
    #expect(harness.validate(kVK_ANSI_C, command) == .rejected(.menuConflict))
    #expect(harness.validate(kVK_ANSI_E, option) == .rejected(.menuConflict))
    // Uppercase menu equivalent normalizes to shift + lowercase.
    let shiftCommand = ShortcutModifiers(control: false, option: false, shift: true, command: true)
    #expect(harness.validate(kVK_ANSI_Z, shiftCommand) == .rejected(.menuConflict))
    // Step 3 beats step 4 (⌘Space is also curated common).
    #expect(harness.validate(kVK_Space, command) == .rejected(.systemConflict))
  }

  @Test("all 39 reachable curated common shortcuts require explicit confirmation")
  func curatedCommonShortcutList() {
    let harness = ValidatorHarness()
    let shiftCommand = ShortcutModifiers(control: false, option: false, shift: true, command: true)
    let optionCommand = ShortcutModifiers(control: false, option: true, shift: false, command: true)
    let controlCommand = ShortcutModifiers(
      control: true, option: false, shift: false, command: true)
    let control = ShortcutModifiers(control: true, option: false, shift: false, command: false)
    let controlOption = ShortcutModifiers(control: true, option: true, shift: false, command: false)

    let commandKeys = [
      kVK_ANSI_A, kVK_ANSI_C, kVK_ANSI_F, kVK_ANSI_H, kVK_ANSI_M, kVK_ANSI_N, kVK_ANSI_O,
      kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R, kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_V, kVK_ANSI_W,
      kVK_ANSI_X, kVK_ANSI_Z, kVK_ANSI_Comma, kVK_ANSI_Period, kVK_Space, kVK_Tab,
      kVK_ANSI_Grave,
    ]
    let shiftCommandKeys = [
      kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_N, kVK_ANSI_P, kVK_ANSI_S, kVK_ANSI_T,
      kVK_ANSI_W, kVK_ANSI_Z,
    ]
    let optionCommandKeys = [kVK_ANSI_D, kVK_ANSI_H, kVK_ANSI_M, kVK_ANSI_W]
    let controlCommandKeys = [kVK_ANSI_F, kVK_ANSI_Q, kVK_Space]

    var checked = 0
    for key in commandKeys {
      let chord = ShortcutChord(keyCode: UInt32(key), modifiers: command)
      #expect(harness.validate(key, command) == .requiresCommonConfirmation(chord))
      checked += 1
    }
    for key in shiftCommandKeys {
      let chord = ShortcutChord(keyCode: UInt32(key), modifiers: shiftCommand)
      #expect(harness.validate(key, shiftCommand) == .requiresCommonConfirmation(chord))
      checked += 1
    }
    for key in optionCommandKeys {
      let chord = ShortcutChord(keyCode: UInt32(key), modifiers: optionCommand)
      #expect(harness.validate(key, optionCommand) == .requiresCommonConfirmation(chord))
      checked += 1
    }
    for key in controlCommandKeys {
      let chord = ShortcutChord(keyCode: UInt32(key), modifiers: controlCommand)
      #expect(harness.validate(key, controlCommand) == .requiresCommonConfirmation(chord))
      checked += 1
    }
    #expect(
      harness.validate(kVK_Space, control)
        == .requiresCommonConfirmation(
          ShortcutChord(keyCode: UInt32(kVK_Space), modifiers: control)))
    checked += 1
    #expect(
      harness.validate(kVK_Space, controlOption)
        == .requiresCommonConfirmation(
          ShortcutChord(keyCode: UInt32(kVK_Space), modifiers: controlOption)))
    checked += 1
    #expect(checked == 39)

    let optionCommandV = ShortcutChord(keyCode: UInt32(kVK_ANSI_V), modifiers: optionCommand)
    #expect(harness.validate(kVK_ANSI_V, optionCommand) == .valid(optionCommandV))
  }

  @Test("system menu provider includes all app items and excludes standard text actions")
  func systemMenuProvider() {
    let main = NSMenu()
    main.autoenablesItems = false
    let rootItem = NSMenuItem()
    let submenu = NSMenu()
    submenu.autoenablesItems = false
    let custom = NSMenuItem(
      title: "Quit", action: Selector(("customQuit:")), keyEquivalent: "q")
    custom.keyEquivalentModifierMask = [.command]
    custom.isEnabled = false
    let copy = NSMenuItem(
      title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    copy.keyEquivalentModifierMask = [.command]
    copy.isEnabled = true
    let selectAll = NSMenuItem(
      title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    selectAll.keyEquivalentModifierMask = [.command]
    selectAll.isEnabled = true
    let uppercase = NSMenuItem(
      title: "Redo", action: Selector(("customRedo:")), keyEquivalent: "Z")
    uppercase.keyEquivalentModifierMask = [.command]
    uppercase.isEnabled = true
    let hidden = NSMenuItem(
      title: "Hidden", action: Selector(("customHidden:")), keyEquivalent: "h")
    hidden.keyEquivalentModifierMask = [.command]
    hidden.isHidden = true
    let separator = NSMenuItem.separator()
    submenu.addItem(custom)
    submenu.addItem(copy)
    submenu.addItem(selectAll)
    submenu.addItem(uppercase)
    submenu.addItem(hidden)
    submenu.addItem(separator)
    rootItem.submenu = submenu
    main.addItem(rootItem)

    let bindings = SystemMainMenuShortcutProvider.bindings(in: main)
    let shiftCommand = ShortcutModifiers(
      control: false, option: false, shift: true, command: true)
    #expect(bindings.contains(MenuShortcutBinding(keyEquivalent: "q", modifiers: command)))
    #expect(bindings.contains(MenuShortcutBinding(keyEquivalent: "z", modifiers: shiftCommand)))
    #expect(!bindings.contains(MenuShortcutBinding(keyEquivalent: "c", modifiers: command)))
    #expect(!bindings.contains(MenuShortcutBinding(keyEquivalent: "a", modifiers: command)))
    #expect(!bindings.contains(MenuShortcutBinding(keyEquivalent: "h", modifiers: command)))
    #expect(bindings.count == 2)
  }

  @Test("symbolic hotkey parser filters disabled entries, sentinel codes, and Fn bits")
  func symbolicHotKeyParser() throws {
    let entries: [[String: Any]] = [
      [
        "kHISymbolicHotKeyEnabled": true,
        "kHISymbolicHotKeyCode": kVK_ANSI_V,
        "kHISymbolicHotKeyModifiers": Int(cmdKey | optionKey),
      ],
      [
        "kHISymbolicHotKeyEnabled": false,
        "kHISymbolicHotKeyCode": kVK_ANSI_C,
        "kHISymbolicHotKeyModifiers": Int(cmdKey),
      ],
      [
        "kHISymbolicHotKeyEnabled": true,
        "kHISymbolicHotKeyCode": kVK_F1,
        "kHISymbolicHotKeyModifiers": Int(cmdKey) | 0x20000,
      ],
      [
        "kHISymbolicHotKeyEnabled": true,
        "kHISymbolicHotKeyCode": kVK_ANSI_F,
        "kHISymbolicHotKeyModifiers": Int(cmdKey | controlKey) | 0x20000,
      ],
      [
        "kHISymbolicHotKeyEnabled": true,
        "kHISymbolicHotKeyCode": kVK_ANSI_Backslash,
        "kHISymbolicHotKeyModifiers": Int(cmdKey) | 0x20000,
      ],
      [
        "kHISymbolicHotKeyEnabled": true,
        "kHISymbolicHotKeyCode": 0xFFFF,
        "kHISymbolicHotKeyModifiers": Int(cmdKey),
      ],
      ["kHISymbolicHotKeyEnabled": true],
    ]
    let parsed = SymbolicHotKeyParser.parse(entries)
    let optionCommand = ShortcutModifiers(control: false, option: true, shift: false, command: true)
    #expect(
      parsed.contains(
        ShortcutChord(keyCode: UInt32(kVK_ANSI_V), modifiers: optionCommand)))
    #expect(
      parsed.contains(ShortcutChord(keyCode: UInt32(kVK_F1), modifiers: command)))
    #expect(parsed.count == 2)
  }

}

@Suite("Shortcut system sources")
@MainActor
struct ShortcutSystemSourcesTests {
  @Test("formatter maps AppKit menu equivalents for special, arrow, and navigation keys")
  func formatterMenuKeyEquivalents() {
    #expect(ShortcutFormatter.keyEquivalent(forKeyCode: UInt32(kVK_Space)) == " ")
    #expect(ShortcutFormatter.keyEquivalent(forKeyCode: UInt32(kVK_Tab)) == "\t")
    #expect(ShortcutFormatter.keyEquivalent(forKeyCode: UInt32(kVK_Return)) == "\r")
    #expect(ShortcutFormatter.keyEquivalent(forKeyCode: UInt32(kVK_Delete)) == "\u{8}")
    #expect(ShortcutFormatter.keyEquivalent(forKeyCode: UInt32(kVK_ForwardDelete)) == "\u{F728}")
    #expect(ShortcutFormatter.keyEquivalent(forKeyCode: UInt32(kVK_Escape)) == "\u{1b}")
    #expect(ShortcutFormatter.keyEquivalent(forKeyCode: UInt32(kVK_LeftArrow)) == "\u{F702}")
    #expect(ShortcutFormatter.keyEquivalent(forKeyCode: UInt32(kVK_UpArrow)) == "\u{F700}")
    #expect(ShortcutFormatter.keyEquivalent(forKeyCode: UInt32(kVK_Home)) == "\u{F729}")
    #expect(ShortcutFormatter.keyEquivalent(forKeyCode: UInt32(kVK_End)) == "\u{F72B}")
    #expect(ShortcutFormatter.keyEquivalent(forKeyCode: UInt32(kVK_PageUp)) == "\u{F72C}")
    #expect(ShortcutFormatter.keyEquivalent(forKeyCode: UInt32(kVK_PageDown)) == "\u{F72D}")
    #expect(ShortcutFormatter.keyEquivalent(forKeyCode: UInt32(kVK_ANSI_V)) == "v")
    #expect(ShortcutFormatter.keyEquivalent(forKeyCode: UInt32(kVK_F1)) == "\u{F704}")
    #expect(ShortcutFormatter.keyEquivalent(forKeyCode: UInt32(kVK_F20)) == "\u{F717}")
  }

  @Test("local key monitor translates keys and filters system-defined events")
  func localKeyMonitorTranslation() throws {
    let commandFlags: NSEvent.ModifierFlags = [.command]
    let downEvent = try #require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: commandFlags, timestamp: 0,
        windowNumber: 0, context: nil, characters: "v", charactersIgnoringModifiers: "v",
        isARepeat: false, keyCode: UInt16(kVK_ANSI_V)))
    let down = AppKitLocalKeyEventMonitor.recordedEvent(from: downEvent)
    #expect(
      down
        == .keyDown(
          keyCode: UInt32(kVK_ANSI_V), modifiers: command, hasFunctionFlag: false,
          isRepeat: false))
    let repeatEvent = try #require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: commandFlags, timestamp: 0,
        windowNumber: 0, context: nil, characters: "v", charactersIgnoringModifiers: "v",
        isARepeat: true, keyCode: UInt16(kVK_ANSI_V)))
    let repeatDown = AppKitLocalKeyEventMonitor.recordedEvent(from: repeatEvent)
    #expect(
      repeatDown
        == .keyDown(
          keyCode: UInt32(kVK_ANSI_V), modifiers: command, hasFunctionFlag: false,
          isRepeat: true))
    let upEvent = try #require(
      NSEvent.keyEvent(
        with: .keyUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
        context: nil, characters: "v", charactersIgnoringModifiers: "v", isARepeat: false,
        keyCode: UInt16(kVK_ANSI_V)))
    #expect(
      AppKitLocalKeyEventMonitor.recordedEvent(from: upEvent)
        == .keyUp(keyCode: UInt32(kVK_ANSI_V), modifiers: .none))
    let flagsEvent = try #require(
      NSEvent.keyEvent(
        with: .flagsChanged, location: .zero, modifierFlags: [.shift, .function], timestamp: 0,
        windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
        isARepeat: false, keyCode: UInt16(kVK_Shift)))
    #expect(
      AppKitLocalKeyEventMonitor.recordedEvent(from: flagsEvent)
        == .flagsChanged(
          modifiers: ShortcutModifiers(control: false, option: false, shift: true, command: false),
          hasFunctionFlag: true))
    let mediaDownEvent = try #require(
      NSEvent.otherEvent(
        with: .systemDefined, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: 0, context: nil, subtype: 8, data1: 0x0A00, data2: -1))
    #expect(AppKitLocalKeyEventMonitor.recordedEvent(from: mediaDownEvent) == .systemMediaKey)
    let mediaUpEvent = try #require(
      NSEvent.otherEvent(
        with: .systemDefined, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: 0, context: nil, subtype: 8, data1: 0x0B00, data2: -1))
    #expect(AppKitLocalKeyEventMonitor.recordedEvent(from: mediaUpEvent) == nil)
    let unrelatedEvent = try #require(
      NSEvent.otherEvent(
        with: .systemDefined, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: 0, context: nil, subtype: 7, data1: 0x0A00, data2: -1))
    #expect(AppKitLocalKeyEventMonitor.recordedEvent(from: unrelatedEvent) == nil)
  }
}

@MainActor
private func optionCommand() -> ShortcutModifiers {
  ShortcutModifiers(control: false, option: true, shift: false, command: true)
}
