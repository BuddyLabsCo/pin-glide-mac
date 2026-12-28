import Foundation
import Observation

/// Restart-free localization that resolves `Follow system` from `Locale.preferredLanguages`
/// without mutating `UserDefaults` `AppleLanguages`.
@MainActor
@Observable
public final class LocalizationController {
  public enum ResolvedLanguage: String, Equatable, Sendable {
    case english = "en"
    case chinese = "zh-Hans"

    public var localeIdentifier: String {
      rawValue
    }
  }

  public static let didChangeNotification = Notification.Name("PinGlideLocalizationDidChange")

  public private(set) var preference: HostLanguage
  public private(set) var resolvedLanguage: ResolvedLanguage
  public private(set) var revision: Int = 0

  @ObservationIgnored private let bundle: Bundle
  @ObservationIgnored private let preferredLanguages: () -> [String]
  @ObservationIgnored private let notificationCenter: NotificationCenter
  @ObservationIgnored nonisolated(unsafe) private var observer: NSObjectProtocol?
  @ObservationIgnored private var cachedBundles: [ResolvedLanguage: Bundle] = [:]

  public init(
    preference: HostLanguage = .system,
    bundle: Bundle = .main,
    notificationCenter: NotificationCenter = .default,
    preferredLanguages: @escaping () -> [String] = { Locale.preferredLanguages }
  ) {
    self.preference = preference
    self.bundle = bundle
    self.preferredLanguages = preferredLanguages
    self.notificationCenter = notificationCenter
    self.resolvedLanguage = Self.resolve(
      preference: preference, preferredLanguages: preferredLanguages())
    observer = notificationCenter.addObserver(
      forName: NSLocale.currentLocaleDidChangeNotification,
      object: nil,
      queue: nil
    ) { [weak self] _ in
      if Thread.isMainThread {
        MainActor.assumeIsolated {
          self?.refresh()
        }
      } else {
        Task { @MainActor [weak self] in
          self?.refresh()
        }
      }
    }
  }

  public var locale: Locale {
    Locale(identifier: resolvedLanguage.localeIdentifier)
  }

  public var languageBundle: Bundle {
    if let cached = cachedBundles[resolvedLanguage] {
      return cached
    }
    guard
      let path = bundle.path(forResource: resolvedLanguage.rawValue, ofType: "lproj"),
      let localized = Bundle(path: path)
    else {
      return bundle
    }
    cachedBundles[resolvedLanguage] = localized
    return localized
  }

  public func setPreference(_ newPreference: HostLanguage) {
    let previousLanguage = resolvedLanguage
    preference = newPreference
    resolvedLanguage = Self.resolve(
      preference: newPreference, preferredLanguages: preferredLanguages())
    revision += 1
    if resolvedLanguage != previousLanguage {
      NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }
  }

  public func refresh() {
    let previousLanguage = resolvedLanguage
    resolvedLanguage = Self.resolve(
      preference: preference, preferredLanguages: preferredLanguages())
    revision += 1
    if resolvedLanguage != previousLanguage {
      NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }
  }

  public func localized(_ key: String, table: String = "Localizable") -> String {
    languageBundle.localizedString(forKey: key, value: nil, table: table)
  }

  public func localizedFormat(_ key: String, arguments: [CVarArg]) -> String {
    String(format: localized(key), locale: locale, arguments: arguments)
  }

  public func localizedFormat(_ key: String, _ arguments: CVarArg...) -> String {
    localizedFormat(key, arguments: arguments)
  }

  public static func resolve(
    preference: HostLanguage, preferredLanguages: [String]
  ) -> ResolvedLanguage {
    switch preference {
    case .chinese:
      return .chinese
    case .english:
      return .english
    case .system:
      guard let first = preferredLanguages.first else { return .english }
      return first.lowercased().hasPrefix("zh") ? .chinese : .english
    }
  }

  deinit {
    if let observer {
      notificationCenter.removeObserver(observer)
    }
  }
}
