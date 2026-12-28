import Foundation
import Testing

@testable import PinGlide

@Suite("General settings language and launch at login")
@MainActor
struct GeneralSettingsLanguageLoginTests {
  @Test("Selecting a language persists and updates localization live")
  func selectLanguagePersistsAndUpdatesLive() throws {
    let fixture = try GeneralSettingsFixture(preferredLanguages: ["en-US"])
    defer { fixture.cleanup() }
    let defaultsBefore = UserDefaults.standard.object(forKey: "AppleLanguages") as? [String]
    let changeCount = CounterBox()
    let token = fixture.localizationCenter.addObserver(
      forName: LocalizationController.didChangeNotification,
      object: fixture.localization,
      queue: nil
    ) { _ in
      changeCount.increment()
    }
    defer { fixture.localizationCenter.removeObserver(token) }

    #expect(fixture.model.confirmedLanguage == .system)
    #expect(fixture.localization.resolvedLanguage == .english)

    fixture.model.selectLanguage(.chinese)

    #expect(fixture.model.confirmedLanguage == .chinese)
    #expect(fixture.model.languageErrorKey == nil)
    #expect(fixture.localization.resolvedLanguage == .chinese)
    #expect(fixture.localization.localized("settings.tab.general") == "通用")
    let loaded = fixture.store.load()
    #expect(loaded.state == .valid)
    #expect(loaded.settings.language == .chinese)
    #expect(changeCount.count == 1)
    #expect(UserDefaults.standard.object(forKey: "AppleLanguages") as? [String] == defaultsBefore)
  }

  @Test("Language write failure reverts to confirmed language with inline error")
  func selectLanguageWriteFailureReverts() throws {
    let corrupt = Data("{broken".utf8)
    let fixture = try GeneralSettingsFixture(rawSettingsData: corrupt)
    defer { fixture.cleanup() }

    fixture.model.selectLanguage(.chinese)

    #expect(fixture.model.confirmedLanguage == .system)
    #expect(fixture.model.languageControlRevision == 1)
    #expect(fixture.model.languageErrorKey == "settings.error.save_failed")
    #expect(fixture.localization.resolvedLanguage == .english)
    #expect(try fixture.rawSettingsFileData() == corrupt)
  }

  @Test("Refresh mirrors live launch at login status")
  func refreshMirrorsLiveLoginStatus() throws {
    let fixture = try GeneralSettingsFixture(loginStatus: .notRegistered)
    defer { fixture.cleanup() }

    #expect(!fixture.model.isLaunchAtLoginOn)
    #expect(!fixture.model.showsLoginApprovalGuidance)

    fixture.loginService.setStatus(.enabled)
    fixture.model.refreshExternalState()
    #expect(fixture.model.isLaunchAtLoginOn)
    #expect(!fixture.model.showsLoginApprovalGuidance)

    fixture.loginService.setStatus(.requiresApproval)
    fixture.model.refreshExternalState()
    #expect(!fixture.model.isLaunchAtLoginOn)
    #expect(fixture.model.showsLoginApprovalGuidance)

    fixture.loginService.setStatus(.notFound)
    fixture.model.refreshExternalState()
    #expect(!fixture.model.isLaunchAtLoginOn)
    #expect(!fixture.model.showsLoginApprovalGuidance)
  }

  @Test("Enabling launch at login registers and persists initialized")
  func enableLaunchAtLogin() throws {
    let fixture = try GeneralSettingsFixture(loginStatus: .notRegistered)
    defer { fixture.cleanup() }
    fixture.loginService.setPostRegisterStatus(.enabled)

    fixture.model.setLaunchAtLogin(true)

    #expect(fixture.loginService.registerCount == 1)
    #expect(fixture.model.isLaunchAtLoginOn)
    #expect(fixture.model.loginItemErrorKey == nil)
    #expect(fixture.store.load().settings.launchAtLoginInitialized)
  }

  @Test("Requires approval keeps switch off and reveals guidance and settings link")
  func requiresApprovalGuidance() throws {
    let fixture = try GeneralSettingsFixture(loginStatus: .notRegistered)
    defer { fixture.cleanup() }
    fixture.loginService.setShouldThrow(true)
    fixture.loginService.setPostRegisterStatus(.requiresApproval)

    fixture.model.setLaunchAtLogin(true)

    #expect(fixture.loginService.registerCount == 1)
    #expect(!fixture.model.isLaunchAtLoginOn)
    #expect(fixture.model.showsLoginApprovalGuidance)
    #expect(fixture.model.loginItemErrorKey == nil)
    #expect(fixture.store.load().settings.launchAtLoginInitialized)

    fixture.model.openLoginItemsSettings()
    #expect(fixture.loginService.openSettingsCount == 1)
  }

  @Test("Enable failure keeps switch off and reports inline error")
  func enableLaunchAtLoginFailure() throws {
    let fixture = try GeneralSettingsFixture(loginStatus: .notRegistered)
    defer { fixture.cleanup() }
    fixture.loginService.setShouldThrow(true)
    fixture.loginService.setPostRegisterStatus(.notRegistered)

    fixture.model.setLaunchAtLogin(true)

    #expect(fixture.loginService.registerCount == 1)
    #expect(!fixture.model.isLaunchAtLoginOn)
    #expect(fixture.model.loginItemErrorKey == "login_items.error.update_failed")
    #expect(!fixture.store.load().settings.launchAtLoginInitialized)
  }

  @Test("Enable keeps authoritative OS status when persisting initialized fails")
  func enableLaunchAtLoginPersistFailure() throws {
    let corrupt = Data("{broken".utf8)
    let fixture = try GeneralSettingsFixture(
      rawSettingsData: corrupt, loginStatus: .notRegistered)
    defer { fixture.cleanup() }
    fixture.loginService.setPostRegisterStatus(.enabled)

    fixture.model.setLaunchAtLogin(true)

    #expect(fixture.loginService.registerCount == 1)
    #expect(fixture.model.isLaunchAtLoginOn)
    #expect(fixture.model.loginItemErrorKey == "settings.error.save_failed")
    #expect(try fixture.rawSettingsFileData() == corrupt)
  }

  @Test("Disabling unregisters and treats notRegistered as idempotent success")
  func disableLaunchAtLogin() throws {
    let fixture = try GeneralSettingsFixture(loginStatus: .enabled)
    defer { fixture.cleanup() }
    fixture.loginService.setPostUnregisterStatus(.notRegistered)

    fixture.model.setLaunchAtLogin(false)

    #expect(fixture.loginService.unregisterCount == 1)
    #expect(!fixture.model.isLaunchAtLoginOn)
    #expect(fixture.model.loginItemErrorKey == nil)

    let idempotent = try GeneralSettingsFixture(loginStatus: .enabled)
    defer { idempotent.cleanup() }
    idempotent.loginService.setShouldThrowOnUnregister(true)
    idempotent.loginService.setPostUnregisterStatus(.notRegistered)

    idempotent.model.setLaunchAtLogin(false)

    #expect(idempotent.loginService.unregisterCount == 1)
    #expect(!idempotent.model.isLaunchAtLoginOn)
    #expect(idempotent.model.loginItemErrorKey == nil)
  }

  @Test("Disable failure preserves prior switch state and reports inline error")
  func disableLaunchAtLoginFailure() throws {
    let fixture = try GeneralSettingsFixture(loginStatus: .enabled)
    defer { fixture.cleanup() }
    fixture.loginService.setShouldThrowOnUnregister(true)
    fixture.loginService.setPostUnregisterStatus(.enabled)

    fixture.model.setLaunchAtLogin(false)

    #expect(fixture.loginService.unregisterCount == 1)
    #expect(fixture.model.isLaunchAtLoginOn)
    #expect(fixture.model.loginItemErrorKey == "login_items.error.update_failed")

    fixture.model.refreshExternalState()
    #expect(fixture.model.loginItemErrorKey == nil)
    #expect(fixture.model.isLaunchAtLoginOn)
  }

  @Test("Successful unregister call keeps error when authoritative status stays enabled")
  func disableLaunchAtLoginStatusDrift() throws {
    let fixture = try GeneralSettingsFixture(loginStatus: .enabled)
    defer { fixture.cleanup() }
    fixture.loginService.setPostUnregisterStatus(.enabled)

    fixture.model.setLaunchAtLogin(false)

    #expect(fixture.loginService.unregisterCount == 1)
    #expect(fixture.model.isLaunchAtLoginOn)
    #expect(fixture.model.loginItemErrorKey == "login_items.error.update_failed")
  }

  @Test("Refresh clears stale language and display errors and reconnect status")
  func refreshClearsStaleErrors() throws {
    let corrupt = Data("{broken".utf8)
    let fixture = try GeneralSettingsFixture(rawSettingsData: corrupt)
    defer { fixture.cleanup() }

    fixture.model.selectLanguage(.chinese)
    fixture.model.toggleDisplayPicker(
      anchorRect: CGRect(x: 0, y: 0, width: 176, height: 28), screenVisibleFrame: nil)
    fixture.picker.simulateSelect(2)
    #expect(fixture.model.languageErrorKey == "settings.error.save_failed")
    #expect(fixture.model.displayErrorKey == "settings.error.save_failed")

    fixture.model.refreshExternalState()

    #expect(fixture.model.languageErrorKey == nil)
    #expect(fixture.model.displayErrorKey == nil)
    #expect(fixture.model.loginItemErrorKey == nil)
    #expect(fixture.model.confirmedLanguage == .system)
    #expect(fixture.model.confirmedPopupDisplay == 1)
  }
}
