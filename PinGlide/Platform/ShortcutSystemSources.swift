import AppKit
import Carbon
import Foundation

@MainActor
protocol SymbolicHotKeyProviding: AnyObject {
  func enabledHotKeys() -> Set<ShortcutChord>
}

enum SymbolicHotKeyParser {
  static func parse(_ entries: [[String: Any]]) -> Set<ShortcutChord> {
    var chords: Set<ShortcutChord> = []
    for entry in entries {
      if let chord = chord(from: entry) {
        chords.insert(chord)
      }
    }
    return chords
  }

  static func chord(from entry: [String: Any]) -> ShortcutChord? {
    let enabled =
      (entry["kHISymbolicHotKeyEnabled"] as? Bool)
      ?? (entry["kHISymbolicHotKeyEnabled"] as? NSNumber)?.boolValue
      ?? false
    guard enabled else { return nil }
    guard let rawCode = integerValue(entry["kHISymbolicHotKeyCode"]),
      let rawModifiers = integerValue(entry["kHISymbolicHotKeyModifiers"])
    else {
      return nil
    }
    guard rawCode >= 0, rawCode <= Int(UInt16.max), rawCode != 0xFFFF else { return nil }
    let modifiers = ShortcutModifiers(carbonFlags: UInt32(rawModifiers & 0xFFFF))
    guard !modifiers.isEmpty else { return nil }
    return ShortcutChord(keyCode: UInt32(rawCode), modifiers: modifiers)
  }

  private static func integerValue(_ value: Any?) -> Int? {
    if let number = value as? NSNumber { return number.intValue }
    if let int = value as? Int { return int }
    return nil
  }
}

@MainActor
final class SystemSymbolicHotKeyProvider: SymbolicHotKeyProviding {
  func enabledHotKeys() -> Set<ShortcutChord> {
    var unmanagedArray: Unmanaged<CFArray>?
    guard CopySymbolicHotKeys(&unmanagedArray) == noErr, let unmanagedArray else {
      return []
    }
    guard let entries = unmanagedArray.takeRetainedValue() as? [[String: Any]] else {
      return []
    }
    return SymbolicHotKeyParser.parse(entries)
  }
}

struct MenuShortcutBinding: Equatable, Hashable, Sendable {
  let keyEquivalent: String
  let modifiers: ShortcutModifiers

  init(keyEquivalent: String, modifiers: ShortcutModifiers) {
    var normalizedModifiers = modifiers
    if let first = keyEquivalent.first, first.isUppercase {
      normalizedModifiers.shift = true
    }
    self.keyEquivalent = keyEquivalent.lowercased()
    self.modifiers = normalizedModifiers
  }
}

@MainActor
protocol MainMenuShortcutProviding: AnyObject {
  func menuBindings() -> Set<MenuShortcutBinding>
}

@MainActor
final class SystemMainMenuShortcutProvider: MainMenuShortcutProviding {
  private let menuProvider: @MainActor () -> NSMenu?

  init(menuProvider: @escaping @MainActor () -> NSMenu?) {
    self.menuProvider = menuProvider
  }

  func menuBindings() -> Set<MenuShortcutBinding> {
    Self.bindings(in: menuProvider())
  }

  static func bindings(in menu: NSMenu?) -> Set<MenuShortcutBinding> {
    guard let menu else { return [] }
    menu.update()
    var result: Set<MenuShortcutBinding> = []
    for item in menu.items {
      if !item.isSeparatorItem, item.isEnabled, !item.isHidden, !item.keyEquivalent.isEmpty {
        result.insert(
          MenuShortcutBinding(
            keyEquivalent: item.keyEquivalent,
            modifiers: ShortcutModifiers(nsFlags: item.keyEquivalentModifierMask)
          )
        )
      }
      if let submenu = item.submenu {
        result.formUnion(bindings(in: submenu))
      }
    }
    return result
  }
}

enum RecordedKeyEvent: Equatable, Sendable {
  case keyDown(
    keyCode: UInt32, modifiers: ShortcutModifiers, hasFunctionFlag: Bool, isRepeat: Bool)
  case keyUp(keyCode: UInt32, modifiers: ShortcutModifiers)
  case flagsChanged(modifiers: ShortcutModifiers, hasFunctionFlag: Bool)
  case systemMediaKey
}

@MainActor
protocol LocalKeyEventMonitoring: AnyObject {
  func start(handler: @escaping @MainActor (RecordedKeyEvent) -> Bool)
  func stop()
}

@MainActor
final class AppKitLocalKeyEventMonitor: LocalKeyEventMonitoring {
  nonisolated(unsafe) private var monitor: Any?
  private var handler: (@MainActor (RecordedKeyEvent) -> Bool)?

  func start(handler: @escaping @MainActor (RecordedKeyEvent) -> Bool) {
    stop()
    self.handler = handler
    let mask: NSEvent.EventTypeMask = [.keyDown, .keyUp, .flagsChanged, .systemDefined]
    monitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
      guard let self, let recorded = Self.recordedEvent(from: event) else {
        return event
      }
      return self.dispatch(recorded) ? nil : event
    }
  }

  func stop() {
    if let monitor {
      NSEvent.removeMonitor(monitor)
    }
    monitor = nil
    handler = nil
  }

  private func dispatch(_ event: RecordedKeyEvent) -> Bool {
    handler?(event) ?? false
  }

  private static func recordedEvent(from event: NSEvent) -> RecordedKeyEvent? {
    switch event.type {
    case .keyDown:
      return .keyDown(
        keyCode: UInt32(event.keyCode),
        modifiers: ShortcutModifiers(nsFlags: event.modifierFlags),
        hasFunctionFlag: event.modifierFlags.contains(.function),
        isRepeat: event.isARepeat
      )
    case .keyUp:
      return .keyUp(
        keyCode: UInt32(event.keyCode),
        modifiers: ShortcutModifiers(nsFlags: event.modifierFlags)
      )
    case .flagsChanged:
      return .flagsChanged(
        modifiers: ShortcutModifiers(nsFlags: event.modifierFlags),
        hasFunctionFlag: event.modifierFlags.contains(.function)
      )
    case .systemDefined:
      return .systemMediaKey
    default:
      return nil
    }
  }
}
