import Foundation

enum HostSettingsFileError: Error, Equatable {
  case corrupt(String)
  case unsupportedVersion(Int)
}

enum HostSettingsJSON {
  static func decode(_ data: Data) throws -> HostSettings {
    let root: RawJSONValue
    do {
      root = try RawJSONParser.parse(data)
    } catch {
      throw HostSettingsFileError.corrupt("malformed JSON")
    }
    guard case .object(let object) = root else {
      throw HostSettingsFileError.corrupt("root is not an object")
    }
    let version = try decodeVersion(object["version"])
    guard version <= HostSettings.currentVersion else {
      throw HostSettingsFileError.unsupportedVersion(version)
    }
    guard version == HostSettings.currentVersion else {
      throw HostSettingsFileError.corrupt("unsupported version \(version)")
    }
    let language = try decodeLanguage(object["language"])
    let launchAtLogin = try decodeBool(
      object["launch_at_login_initialized"], key: "launch_at_login_initialized", default: false)
    let duration = try decodeDuration(object["popup_duration_seconds"])
    let display = try decodeDisplay(object["popup_display"])
    let shortcut = try decodeShortcut(object["shortcut"])
    return HostSettings(
      language: language,
      launchAtLoginInitialized: launchAtLogin,
      popupDurationSeconds: duration,
      popupDisplay: display,
      shortcut: shortcut
    )
  }

  static func encode(_ settings: HostSettings) -> Data {
    var fields = [
      "  \"version\": \(HostSettings.currentVersion)",
      "  \"language\": \"\(settings.language.rawValue)\"",
      "  \"launch_at_login_initialized\": \(settings.launchAtLoginInitialized ? "true" : "false")",
      "  \"popup_duration_seconds\": \(settings.popupDurationSeconds)",
    ]
    if let display = HostSettings.normalizedPopupDisplay(settings.popupDisplay) {
      fields.append("  \"popup_display\": \(display)")
    }
    if let shortcut = settings.shortcut {
      fields.append("  \"shortcut\": \(encodeShortcut(shortcut))")
    }
    return Data(("{\n" + fields.joined(separator: ",\n") + "\n}\n").utf8)
  }

  private static func decodeVersion(_ value: RawJSONValue?) throws -> Int {
    guard case .number(let raw) = value, let version = Int(raw), version >= 1 else {
      throw HostSettingsFileError.corrupt("invalid version")
    }
    return version
  }

  private static func decodeLanguage(_ value: RawJSONValue?) throws -> HostLanguage {
    guard let value else { return .system }
    guard case .string(let raw) = value, let language = HostLanguage(rawValue: raw) else {
      throw HostSettingsFileError.corrupt("invalid language")
    }
    return language
  }

  private static func decodeBool(
    _ value: RawJSONValue?, key: String, default fallback: Bool
  ) throws -> Bool {
    guard let value else { return fallback }
    guard case .bool(let bool) = value else {
      throw HostSettingsFileError.corrupt("invalid \(key)")
    }
    return bool
  }

  private static func decodeDuration(_ value: RawJSONValue?) throws -> String {
    guard let value else { return HostSettings.defaultPopupDurationSeconds }
    guard case .number(let raw) = value, HostSettings.isValidPopupDuration(raw) else {
      throw HostSettingsFileError.corrupt("invalid popup_duration_seconds")
    }
    return raw
  }

  private static func decodeDisplay(_ value: RawJSONValue?) throws -> Int32? {
    guard let value, value != .null else { return nil }
    guard case .number(let raw) = value, let parsed = Int32(raw), parsed > 0 else {
      throw HostSettingsFileError.corrupt("invalid popup_display")
    }
    return HostSettings.normalizedPopupDisplay(parsed)
  }

  private static func decodeShortcut(_ value: RawJSONValue?) throws -> ShortcutChord? {
    guard let value, value != .null else { return nil }
    guard case .object(let object) = value else {
      throw HostSettingsFileError.corrupt("invalid shortcut")
    }
    guard case .number(let rawKeyCode) = object["key_code"],
      let keyCode = UInt32(rawKeyCode)
    else {
      throw HostSettingsFileError.corrupt("invalid shortcut key_code")
    }
    guard case .object(let modifiersObject) = object["modifiers"] else {
      throw HostSettingsFileError.corrupt("invalid shortcut modifiers")
    }
    let modifiers = ShortcutModifiers(
      control: try decodeBool(modifiersObject["control"], key: "control", default: false),
      option: try decodeBool(modifiersObject["option"], key: "option", default: false),
      shift: try decodeBool(modifiersObject["shift"], key: "shift", default: false),
      command: try decodeBool(modifiersObject["command"], key: "command", default: false)
    )
    return ShortcutChord(keyCode: keyCode, modifiers: modifiers)
  }

  private static func encodeShortcut(_ shortcut: ShortcutChord) -> String {
    let modifiers = shortcut.modifiers
    let flags = [
      "\"control\": \(modifiers.control ? "true" : "false")",
      "\"option\": \(modifiers.option ? "true" : "false")",
      "\"shift\": \(modifiers.shift ? "true" : "false")",
      "\"command\": \(modifiers.command ? "true" : "false")",
    ].joined(separator: ", ")
    return "{\"key_code\": \(shortcut.keyCode), \"modifiers\": {\(flags)}}"
  }
}
