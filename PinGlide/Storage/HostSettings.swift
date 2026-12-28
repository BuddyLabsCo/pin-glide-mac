import Foundation

public enum HostLanguage: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
  case system
  case chinese
  case english
}

public struct HostSettings: Equatable, Hashable, Sendable {
  public static let currentVersion = 1
  public static let defaultPopupDurationSeconds = "30"
  public static let defaultPopupDisplay: Int32 = 1

  public var language: HostLanguage
  public var launchAtLoginInitialized: Bool
  public var popupDurationSeconds: String
  public var popupDisplay: Int32?
  public var shortcut: ShortcutChord?

  public init(
    language: HostLanguage = .system,
    launchAtLoginInitialized: Bool = false,
    popupDurationSeconds: String = HostSettings.defaultPopupDurationSeconds,
    popupDisplay: Int32? = nil,
    shortcut: ShortcutChord? = nil
  ) {
    self.language = language
    self.launchAtLoginInitialized = launchAtLoginInitialized
    self.popupDurationSeconds = popupDurationSeconds
    self.popupDisplay = HostSettings.normalizedPopupDisplay(popupDisplay)
    self.shortcut = shortcut
  }

  /// Effective target display number; `nil`/`1` both target Display 1 (the primary display).
  public var effectivePopupDisplay: Int32 {
    popupDisplay ?? HostSettings.defaultPopupDisplay
  }

  public static func normalizedPopupDisplay(_ value: Int32?) -> Int32? {
    guard let value, value != defaultPopupDisplay else { return nil }
    return value
  }

  /// Positive whole decimal integer with no leading zeroes, preserving arbitrary precision.
  public static func isValidPopupDuration(_ value: String) -> Bool {
    guard let first = value.utf8.first, first >= UInt8(ascii: "1"), first <= UInt8(ascii: "9")
    else {
      return false
    }
    return value.utf8.allSatisfy { byte in
      byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9")
    }
  }
}
