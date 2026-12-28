import Carbon
import Foundation

enum ShortcutValidationFailure: Equatable, Sendable {
  case invalidChord
  case menuConflict
  case systemConflict
}

enum ShortcutValidationOutcome: Equatable, Sendable {
  case valid(ShortcutChord)
  case requiresCommonConfirmation(ShortcutChord)
  case rejected(ShortcutValidationFailure)
}

/// Strict 4-step validation: chord rules, Pin Glide menu, macOS symbolic hotkeys, curated common.
@MainActor
struct ShortcutValidator {
  let symbolicHotKeyProvider: any SymbolicHotKeyProviding
  let mainMenuShortcutProvider: any MainMenuShortcutProviding
  let keyEquivalentResolver: @MainActor (UInt32) -> String?

  init(
    symbolicHotKeyProvider: any SymbolicHotKeyProviding,
    mainMenuShortcutProvider: any MainMenuShortcutProviding,
    keyEquivalentResolver: @escaping @MainActor (UInt32) -> String? = {
      ShortcutFormatter.keyEquivalent(forKeyCode: $0)
    }
  ) {
    self.symbolicHotKeyProvider = symbolicHotKeyProvider
    self.mainMenuShortcutProvider = mainMenuShortcutProvider
    self.keyEquivalentResolver = keyEquivalentResolver
  }

  func validate(
    keyCode: UInt32, modifiers: ShortcutModifiers, hasFunctionFlag: Bool
  ) -> ShortcutValidationOutcome {
    guard
      Self.isValidChord(
        keyCode: keyCode, modifiers: modifiers, hasFunctionFlag: hasFunctionFlag)
    else {
      return .rejected(.invalidChord)
    }
    let chord = ShortcutChord(keyCode: keyCode, modifiers: modifiers)
    let menuBinding = keyEquivalentResolver(keyCode).map {
      MenuShortcutBinding(keyEquivalent: $0, modifiers: modifiers)
    }
    if let menuBinding, mainMenuShortcutProvider.menuBindings().contains(menuBinding) {
      return .rejected(.menuConflict)
    }
    if symbolicHotKeyProvider.enabledHotKeys().contains(chord) {
      return .rejected(.systemConflict)
    }
    if Self.curatedCommonShortcuts.contains(chord) {
      return .requiresCommonConfirmation(chord)
    }
    return .valid(chord)
  }
}

extension ShortcutValidator {
  static func isModifierKeyCode(_ keyCode: UInt32) -> Bool {
    modifierKeyCodes.contains(keyCode)
  }

  static func isValidChord(
    keyCode: UInt32, modifiers: ShortcutModifiers, hasFunctionFlag: Bool
  ) -> Bool {
    guard keyCode <= maximumStandardKeyCode else { return false }
    guard !modifierKeyCodes.contains(keyCode), !rejectedKeyCodes.contains(keyCode) else {
      return false
    }
    guard !modifiers.isEmpty else { return false }
    if hasFunctionFlag, !inherentFunctionKeyCodes.contains(keyCode) {
      return false
    }
    if modifiers.isShiftOnly, !shiftOnlyAllowedKeyCodes.contains(keyCode) {
      return false
    }
    return true
  }

  static let curatedCommonShortcuts: Set<ShortcutChord> = {
    let command = ShortcutModifiers(control: false, option: false, shift: false, command: true)
    let shiftCommand = ShortcutModifiers(control: false, option: false, shift: true, command: true)
    let optionCommand = ShortcutModifiers(control: false, option: true, shift: false, command: true)
    let controlCommand = ShortcutModifiers(
      control: true, option: false, shift: false, command: true)
    let control = ShortcutModifiers(control: true, option: false, shift: false, command: false)
    let controlOption = ShortcutModifiers(control: true, option: true, shift: false, command: false)

    let commandKeys: [Int] = [
      kVK_ANSI_A, kVK_ANSI_C, kVK_ANSI_F, kVK_ANSI_H, kVK_ANSI_M, kVK_ANSI_N, kVK_ANSI_O,
      kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R, kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_V, kVK_ANSI_W,
      kVK_ANSI_X, kVK_ANSI_Z, kVK_ANSI_Comma, kVK_ANSI_Period, kVK_Space, kVK_Tab,
      kVK_ANSI_Grave,
    ]
    let shiftCommandKeys: [Int] = [
      kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_N, kVK_ANSI_P, kVK_ANSI_S, kVK_ANSI_T,
      kVK_ANSI_W, kVK_ANSI_Z,
    ]
    let optionCommandKeys: [Int] = [kVK_ANSI_D, kVK_ANSI_H, kVK_ANSI_M, kVK_ANSI_W]
    let controlCommandKeys: [Int] = [kVK_ANSI_F, kVK_ANSI_Q, kVK_Space]

    var chords: Set<ShortcutChord> = []
    for key in commandKeys {
      chords.insert(ShortcutChord(keyCode: UInt32(key), modifiers: command))
    }
    for key in shiftCommandKeys {
      chords.insert(ShortcutChord(keyCode: UInt32(key), modifiers: shiftCommand))
    }
    for key in optionCommandKeys {
      chords.insert(ShortcutChord(keyCode: UInt32(key), modifiers: optionCommand))
    }
    for key in controlCommandKeys {
      chords.insert(ShortcutChord(keyCode: UInt32(key), modifiers: controlCommand))
    }
    chords.insert(ShortcutChord(keyCode: UInt32(kVK_Space), modifiers: control))
    chords.insert(ShortcutChord(keyCode: UInt32(kVK_Space), modifiers: controlOption))
    return chords
  }()

  private static let maximumStandardKeyCode: UInt32 = 0x7E

  private static let modifierKeyCodes: Set<UInt32> = [
    UInt32(kVK_Command), UInt32(kVK_RightCommand), UInt32(kVK_Shift), UInt32(kVK_RightShift),
    UInt32(kVK_Option), UInt32(kVK_RightOption), UInt32(kVK_Control), UInt32(kVK_RightControl),
  ]

  private static let rejectedKeyCodes: Set<UInt32> = [
    UInt32(kVK_Escape), UInt32(kVK_CapsLock), UInt32(kVK_Function), UInt32(kVK_VolumeUp),
    UInt32(kVK_VolumeDown), UInt32(kVK_Mute),
  ]

  nonisolated private static let functionKeyCodes: Set<UInt32> = [
    UInt32(kVK_F1), UInt32(kVK_F2), UInt32(kVK_F3), UInt32(kVK_F4), UInt32(kVK_F5),
    UInt32(kVK_F6), UInt32(kVK_F7), UInt32(kVK_F8), UInt32(kVK_F9), UInt32(kVK_F10),
    UInt32(kVK_F11), UInt32(kVK_F12), UInt32(kVK_F13), UInt32(kVK_F14), UInt32(kVK_F15),
    UInt32(kVK_F16), UInt32(kVK_F17), UInt32(kVK_F18), UInt32(kVK_F19), UInt32(kVK_F20),
  ]

  nonisolated private static let shiftOnlyAllowedKeyCodes: Set<UInt32> = functionKeyCodes.union([
    UInt32(kVK_Home), UInt32(kVK_End), UInt32(kVK_PageUp), UInt32(kVK_PageDown),
  ])

  nonisolated static let inherentFunctionKeyCodes: Set<UInt32> = shiftOnlyAllowedKeyCodes.union([
    UInt32(kVK_LeftArrow), UInt32(kVK_RightArrow), UInt32(kVK_UpArrow), UInt32(kVK_DownArrow),
    UInt32(kVK_ForwardDelete), UInt32(kVK_Help),
  ])
}
