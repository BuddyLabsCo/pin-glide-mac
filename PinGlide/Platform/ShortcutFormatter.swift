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
  public var canonicalLabel: String {
    ShortcutFormatter.label(for: self)
  }
}

/// Layout-stable formatter mapping macOS virtual key codes to US-layout glyphs.
public enum ShortcutFormatter {
  private static let controlGlyph = "⌃"
  private static let optionGlyph = "⌥"
  private static let shiftGlyph = "⇧"
  private static let commandGlyph = "⌘"

  private static let ansiKeys: [UInt32: String] = [
    0x00: "A", 0x01: "S", 0x02: "D", 0x03: "F", 0x04: "H", 0x05: "G",
    0x06: "Z", 0x07: "X", 0x08: "C", 0x09: "V", 0x0B: "B", 0x0C: "Q",
    0x0D: "W", 0x0E: "E", 0x0F: "R", 0x10: "Y", 0x11: "T", 0x12: "1",
    0x13: "2", 0x14: "3", 0x15: "4", 0x16: "6", 0x17: "5", 0x18: "=",
    0x19: "9", 0x1A: "7", 0x1B: "-", 0x1C: "8", 0x1D: "0", 0x1E: "]",
    0x1F: "O", 0x20: "U", 0x21: "[", 0x22: "I", 0x23: "P", 0x24: "↩",
    0x25: "L", 0x26: "J", 0x27: "'", 0x28: "K", 0x29: ";", 0x2A: "\\",
    0x2B: ",", 0x2C: "/", 0x2D: "N", 0x2E: "M", 0x2F: ".", 0x30: "⇥",
    0x31: "␣", 0x32: "`", 0x33: "⌫", 0x35: "⎋",
    0x36: "⌘", 0x37: "⌘", 0x38: "⇧", 0x39: "⇪", 0x3A: "⌥", 0x3B: "⌃",
    0x3C: "⇧", 0x3D: "⌥", 0x3E: "⌃", 0x3F: "fn",
    0x7B: "←", 0x7C: "→", 0x7D: "↓", 0x7E: "↑",
    0x73: "↖", 0x74: "↘", 0x75: "⌦", 0x76: "⌤", 0x77: "⌅",
    0x78: "F1", 0x79: "F2", 0x7A: "F3", 0x63: "F4", 0x64: "F5",
    0x60: "F6", 0x61: "F7", 0x62: "F8", 0x65: "F9", 0x6D: "F10",
    0x67: "F11", 0x6F: "F12", 0x69: "F13", 0x6B: "F14", 0x71: "F15",
    0x6A: "F16", 0x40: "F17", 0x4F: "F18", 0x50: "F19", 0x5A: "F20",
  ]

  public static func modifierSymbols(_ modifiers: ShortcutModifiers) -> String {
    var symbols = ""
    if modifiers.control { symbols += controlGlyph }
    if modifiers.option { symbols += optionGlyph }
    if modifiers.shift { symbols += shiftGlyph }
    if modifiers.command { symbols += commandGlyph }
    return symbols
  }

  public static func keyGlyph(forKeyCode keyCode: UInt32) -> String {
    ansiKeys[keyCode] ?? "Key\(keyCode)"
  }

  public static func label(for chord: ShortcutChord) -> String {
    modifierSymbols(chord.modifiers) + keyGlyph(forKeyCode: chord.keyCode)
  }
}
