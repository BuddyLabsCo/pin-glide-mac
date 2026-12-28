import Carbon
import Foundation

public struct ShortcutModifiers: Equatable, Hashable, Sendable {
  public var control: Bool
  public var option: Bool
  public var shift: Bool
  public var command: Bool

  public init(control: Bool, option: Bool, shift: Bool, command: Bool) {
    self.control = control
    self.option = option
    self.shift = shift
    self.command = command
  }
}

public struct ShortcutChord: Equatable, Hashable, Sendable {
  public let keyCode: UInt32
  public let modifiers: ShortcutModifiers

  public init(keyCode: UInt32, modifiers: ShortcutModifiers) {
    self.keyCode = keyCode
    self.modifiers = modifiers
  }

  /// Canonical `⌃⌥⇧⌘` symbol prefix in Apple order with no spaces or `+`.
  @MainActor
  public var canonicalLabel: String {
    ShortcutFormatter.label(for: self)
  }
}

/// Layout-stable formatter mapping macOS virtual key codes to display glyphs.
public enum ShortcutFormatter {
  private static let controlGlyph = "⌃"
  private static let optionGlyph = "⌥"
  private static let shiftGlyph = "⇧"
  private static let commandGlyph = "⌘"

  private static let specialKeyGlyphs: [UInt32: String] = [
    UInt32(kVK_Return): "↩",
    UInt32(kVK_Tab): "⇥",
    UInt32(kVK_Space): "␣",
    UInt32(kVK_Delete): "⌫",
    UInt32(kVK_Escape): "⎋",
    UInt32(kVK_ForwardDelete): "⌦",
    UInt32(kVK_LeftArrow): "←",
    UInt32(kVK_RightArrow): "→",
    UInt32(kVK_DownArrow): "↓",
    UInt32(kVK_UpArrow): "↑",
    UInt32(kVK_PageUp): "⇞",
    UInt32(kVK_PageDown): "⇟",
    UInt32(kVK_Home): "↖",
    UInt32(kVK_End): "↘",
    UInt32(kVK_Help): "?⃝",
    UInt32(kVK_ANSI_KeypadClear): "⌧",
    UInt32(kVK_ANSI_KeypadDecimal): ".",
    UInt32(kVK_ANSI_KeypadMultiply): "*",
    UInt32(kVK_ANSI_KeypadPlus): "+",
    UInt32(kVK_ANSI_KeypadDivide): "/",
    UInt32(kVK_ANSI_KeypadEnter): "⌤",
    UInt32(kVK_ANSI_KeypadMinus): "-",
    UInt32(kVK_ANSI_KeypadEquals): "=",
    UInt32(kVK_ANSI_Keypad0): "0",
    UInt32(kVK_ANSI_Keypad1): "1",
    UInt32(kVK_ANSI_Keypad2): "2",
    UInt32(kVK_ANSI_Keypad3): "3",
    UInt32(kVK_ANSI_Keypad4): "4",
    UInt32(kVK_ANSI_Keypad5): "5",
    UInt32(kVK_ANSI_Keypad6): "6",
    UInt32(kVK_ANSI_Keypad7): "7",
    UInt32(kVK_ANSI_Keypad8): "8",
    UInt32(kVK_ANSI_Keypad9): "9",
    UInt32(kVK_Command): commandGlyph,
    UInt32(kVK_RightCommand): commandGlyph,
    UInt32(kVK_Shift): shiftGlyph,
    UInt32(kVK_RightShift): shiftGlyph,
    UInt32(kVK_Option): optionGlyph,
    UInt32(kVK_RightOption): optionGlyph,
    UInt32(kVK_Control): controlGlyph,
    UInt32(kVK_RightControl): controlGlyph,
    UInt32(kVK_CapsLock): "⇪",
    UInt32(kVK_Function): "fn",
    UInt32(kVK_F1): "F1",
    UInt32(kVK_F2): "F2",
    UInt32(kVK_F3): "F3",
    UInt32(kVK_F4): "F4",
    UInt32(kVK_F5): "F5",
    UInt32(kVK_F6): "F6",
    UInt32(kVK_F7): "F7",
    UInt32(kVK_F8): "F8",
    UInt32(kVK_F9): "F9",
    UInt32(kVK_F10): "F10",
    UInt32(kVK_F11): "F11",
    UInt32(kVK_F12): "F12",
    UInt32(kVK_F13): "F13",
    UInt32(kVK_F14): "F14",
    UInt32(kVK_F15): "F15",
    UInt32(kVK_F16): "F16",
    UInt32(kVK_F17): "F17",
    UInt32(kVK_F18): "F18",
    UInt32(kVK_F19): "F19",
    UInt32(kVK_F20): "F20",
  ]

  public static func modifierSymbols(_ modifiers: ShortcutModifiers) -> String {
    var symbols = ""
    if modifiers.control { symbols += controlGlyph }
    if modifiers.option { symbols += optionGlyph }
    if modifiers.shift { symbols += shiftGlyph }
    if modifiers.command { symbols += commandGlyph }
    return symbols
  }

  @MainActor
  public static func keyGlyph(forKeyCode keyCode: UInt32) -> String {
    if let special = specialKeyGlyphs[keyCode] {
      return special
    }
    if let translated = translateWithCurrentLayout(keyCode: keyCode) {
      return translated.uppercased()
    }
    return "Key\(keyCode)"
  }

  @MainActor
  public static func label(for chord: ShortcutChord) -> String {
    modifierSymbols(chord.modifiers) + keyGlyph(forKeyCode: chord.keyCode)
  }

  /// Lowercased menu key equivalent for a hardware key code under the ASCII layout.
  @MainActor
  public static func keyEquivalent(forKeyCode keyCode: UInt32) -> String? {
    if let special = menuKeyEquivalents[keyCode] {
      return special
    }
    return translateWithCurrentLayout(keyCode: keyCode)?.lowercased()
  }

  private static let menuKeyEquivalents: [UInt32: String] = [
    UInt32(kVK_Return): "\r",
    UInt32(kVK_Tab): "\t",
    UInt32(kVK_Space): " ",
    UInt32(kVK_Delete): "\u{8}",
    UInt32(kVK_Escape): "\u{1b}",
    UInt32(kVK_ForwardDelete): "\u{F728}",
    UInt32(kVK_LeftArrow): "\u{F702}",
    UInt32(kVK_RightArrow): "\u{F703}",
    UInt32(kVK_DownArrow): "\u{F701}",
    UInt32(kVK_UpArrow): "\u{F700}",
    UInt32(kVK_Home): "\u{F729}",
    UInt32(kVK_End): "\u{F72B}",
    UInt32(kVK_PageUp): "\u{F72C}",
    UInt32(kVK_PageDown): "\u{F72D}",
    UInt32(kVK_Help): "\u{F746}",
    UInt32(kVK_F1): "\u{F704}",
    UInt32(kVK_F2): "\u{F705}",
    UInt32(kVK_F3): "\u{F706}",
    UInt32(kVK_F4): "\u{F707}",
    UInt32(kVK_F5): "\u{F708}",
    UInt32(kVK_F6): "\u{F709}",
    UInt32(kVK_F7): "\u{F70A}",
    UInt32(kVK_F8): "\u{F70B}",
    UInt32(kVK_F9): "\u{F70C}",
    UInt32(kVK_F10): "\u{F70D}",
    UInt32(kVK_F11): "\u{F70E}",
    UInt32(kVK_F12): "\u{F70F}",
    UInt32(kVK_F13): "\u{F710}",
    UInt32(kVK_F14): "\u{F711}",
    UInt32(kVK_F15): "\u{F712}",
    UInt32(kVK_F16): "\u{F713}",
    UInt32(kVK_F17): "\u{F714}",
    UInt32(kVK_F18): "\u{F715}",
    UInt32(kVK_F19): "\u{F716}",
    UInt32(kVK_F20): "\u{F717}",
  ]

  @MainActor
  private static func translateWithCurrentLayout(keyCode: UInt32) -> String? {
    guard let virtualKeyCode = UInt16(exactly: keyCode) else { return nil }
    guard let sourceReference = TISCopyCurrentASCIICapableKeyboardLayoutInputSource() else {
      return nil
    }
    let source = sourceReference.takeRetainedValue()
    return withExtendedLifetime(source) { () -> String? in
      guard
        let layoutPointer = TISGetInputSourceProperty(
          source, kTISPropertyUnicodeKeyLayoutData)
      else {
        return nil
      }
      let layoutData = Unmanaged<CFData>.fromOpaque(layoutPointer).takeUnretainedValue() as Data
      return layoutData.withUnsafeBytes { raw -> String? in
        guard let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else {
          return nil
        }
        var deadKeyState: UInt32 = 0
        var characters = [UniChar](repeating: 0, count: 4)
        var length = 0
        let status = UCKeyTranslate(
          layout,
          virtualKeyCode,
          UInt16(kUCKeyActionDisplay),
          0,
          UInt32(LMGetKbdType()),
          OptionBits(kUCKeyTranslateNoDeadKeysBit),
          &deadKeyState,
          characters.count,
          &length,
          &characters
        )
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: characters, count: length)
      }
    }
  }
}
