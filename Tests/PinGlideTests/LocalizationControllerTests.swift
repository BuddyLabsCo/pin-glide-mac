import Foundation
import Testing
import os

@testable import PinGlide

private final class LanguagePreferenceBox {
  var languages: [String]
  init(_ languages: [String]) {
    self.languages = languages
  }
}

private final class ChangeCounter: Sendable {
  private let storage = OSAllocatedUnfairLock(initialState: 0)

  var value: Int {
    storage.withLock { $0 }
  }

  func increment() {
    storage.withLock { $0 += 1 }
  }
}

@Suite("LocalizationController")
@MainActor
struct LocalizationControllerTests {
  @Test("compiled catalog contains the complete en and zh-Hans copy inventory")
  func completeCatalogInventory() {
    #expect(localizationCatalogEntries.count >= 90)
    let english = LocalizationController(
      preference: .english, bundle: .main, notificationCenter: NotificationCenter(),
      preferredLanguages: { ["en-US"] })
    let chinese = LocalizationController(
      preference: .chinese, bundle: .main, notificationCenter: NotificationCenter(),
      preferredLanguages: { ["zh-Hans-CN"] })

    for entry in localizationCatalogEntries {
      #expect(
        english.localized(entry.key) == entry.en,
        "en mismatch for \(entry.key)")
      #expect(
        chinese.localized(entry.key) == entry.zhHans,
        "zh-Hans mismatch for \(entry.key)")
      #expect(english.localized(entry.key) != entry.key)
      #expect(chinese.localized(entry.key) != entry.key)
    }
  }

  @Test("Follow system resolves from preferred languages and refreshes on locale notification")
  func followSystemAndNotificationRefresh() {
    let box = LanguagePreferenceBox(["zh-Hans-CN", "en-US"])
    let center = NotificationCenter()
    let controller = LocalizationController(
      preference: .system,
      bundle: .main,
      notificationCenter: center,
      preferredLanguages: { box.languages }
    )
    #expect(controller.resolvedLanguage == .chinese)
    #expect(controller.localized("welcome.get_started") == "开始使用")
    #expect(controller.locale.identifier == "zh-Hans")

    box.languages = ["en-US"]
    let revisionBefore = controller.revision
    center.post(name: NSLocale.currentLocaleDidChangeNotification, object: nil)
    #expect(controller.resolvedLanguage == .english)
    #expect(controller.localized("welcome.get_started") == "Get started")
    #expect(controller.locale.identifier == "en")
    #expect(controller.revision == revisionBefore + 1)

    box.languages = []
    controller.refresh()
    #expect(controller.resolvedLanguage == .english)
  }

  @Test("explicit language preference overrides system and never mutates AppleLanguages")
  func explicitPreferenceAndDefaultsIsolation() {
    let defaultsBefore = UserDefaults.standard.object(forKey: "AppleLanguages") as? [String]
    let controller = LocalizationController(
      preference: .english,
      bundle: .main,
      notificationCenter: NotificationCenter(),
      preferredLanguages: { ["zh-Hans-CN"] }
    )
    #expect(controller.resolvedLanguage == .english)
    controller.setPreference(.chinese)
    #expect(controller.resolvedLanguage == .chinese)
    controller.setPreference(.english)
    #expect(controller.resolvedLanguage == .english)
    controller.setPreference(.system)
    #expect(controller.resolvedLanguage == .chinese)

    let defaultsAfter = UserDefaults.standard.object(forKey: "AppleLanguages") as? [String]
    #expect(defaultsBefore == defaultsAfter)
  }

  @Test("didChangeNotification posts on the injected center only when language changes")
  func changeNotification() {
    let center = NotificationCenter()
    let controller = LocalizationController(
      preference: .english,
      bundle: .main,
      notificationCenter: center,
      preferredLanguages: { ["en-US"] }
    )
    let counter = ChangeCounter()
    let token = center.addObserver(
      forName: LocalizationController.didChangeNotification,
      object: controller,
      queue: nil
    ) { _ in
      counter.increment()
    }
    defer { center.removeObserver(token) }

    controller.setPreference(.english)
    #expect(counter.value == 0)
    controller.setPreference(.chinese)
    #expect(counter.value == 1)
    controller.setPreference(.system)
    #expect(counter.value == 2)
  }

  @Test("formatted strings interpolate localized copy with placeholders")
  func localizedFormatting() {
    let controller = LocalizationController(
      preference: .english,
      bundle: .main,
      notificationCenter: NotificationCenter(),
      preferredLanguages: { ["en-US"] }
    )
    #expect(
      controller.localizedFormat("pairing.stage.waiting", "04:59") == "Waiting for scan · 04:59")
    #expect(controller.localizedFormat("settings.popup_display.number", 3) == "Display 3")
  }
}
