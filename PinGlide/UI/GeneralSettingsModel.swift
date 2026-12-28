import AppKit
import Observation

/// State and persistence orchestration for the Settings General tab.
@MainActor
@Observable
public final class GeneralSettingsModel {
  public var languageErrorKey: String?
  public private(set) var languageControlRevision = 0
  public private(set) var confirmedLanguage: HostLanguage

  public private(set) var loginItemStatus: LoginItemStatus = .notRegistered
  public var loginItemErrorKey: String?

  public private(set) var topology: DisplayTopology
  public private(set) var confirmedPopupDisplay: Int32
  public var displayErrorKey: String?
  public private(set) var isDisplayPickerOpen = false

  public private(set) var confirmedPopupDuration: String
  public var popupDurationDraft: String
  public var popupDurationErrorKey: String?

  @ObservationIgnored let shortcutRecorder: ShortcutRecorderModel

  @ObservationIgnored private let settingsStore: HostSettingsStore
  @ObservationIgnored private let localization: LocalizationController
  @ObservationIgnored private let loginItemService: any LoginItemService
  @ObservationIgnored private let displayTopologyProvider: @MainActor () -> DisplayTopology
  @ObservationIgnored private let overlayPresenter: any DisplayOverlayPresenting
  @ObservationIgnored private let pickerPresenter: any DisplayPickerPresenting
  @ObservationIgnored private let notificationCenter: NotificationCenter
  @ObservationIgnored nonisolated(unsafe) private var screenObserver: NSObjectProtocol?
  @ObservationIgnored nonisolated(unsafe) private var resignActiveObserver: NSObjectProtocol?

  init(
    settingsStore: HostSettingsStore,
    localization: LocalizationController,
    loginItemService: any LoginItemService = SystemLoginItemService(),
    displayTopologyProvider: @escaping @MainActor () -> DisplayTopology = {
      DisplayTopology.current()
    },
    overlayPresenter: any DisplayOverlayPresenting = DisplayOverlayController(),
    pickerPresenter: any DisplayPickerPresenting = DisplayPickerPanelController(),
    shortcuts: ShortcutServices,
    notificationCenter: NotificationCenter = .default
  ) {
    self.settingsStore = settingsStore
    self.localization = localization
    self.loginItemService = loginItemService
    self.displayTopologyProvider = displayTopologyProvider
    self.overlayPresenter = overlayPresenter
    self.pickerPresenter = pickerPresenter
    self.notificationCenter = notificationCenter

    let loaded = settingsStore.load().settings
    confirmedLanguage = loaded.language
    loginItemStatus = loginItemService.status
    topology = displayTopologyProvider()
    confirmedPopupDisplay = loaded.effectivePopupDisplay
    confirmedPopupDuration = loaded.popupDurationSeconds
    popupDurationDraft = loaded.popupDurationSeconds
    shortcutRecorder = ShortcutRecorderModel(services: shortcuts)

    screenObserver = MainActorNotificationObserver.observe(
      center: notificationCenter,
      name: NSApplication.didChangeScreenParametersNotification,
      object: nil
    ) { [weak self] in
      self?.handleScreenParametersChanged()
    }
    resignActiveObserver = MainActorNotificationObserver.observe(
      center: notificationCenter,
      name: NSApplication.didResignActiveNotification,
      object: nil
    ) { [weak self] in
      self?.handleTransientCleanup()
    }
  }

  deinit {
    if let screenObserver {
      notificationCenter.removeObserver(screenObserver)
    }
    if let resignActiveObserver {
      notificationCenter.removeObserver(resignActiveObserver)
    }
  }

  public var shortcut: ShortcutChord? {
    shortcutRecorder.savedShortcut
  }

  public var isLaunchAtLoginOn: Bool {
    loginItemStatus == .enabled
  }

  public var showsLoginApprovalGuidance: Bool {
    loginItemStatus == .requiresApproval
  }

  /// Refreshes live OS login-item status, display topology, and stale errors on open/key.
  public func refreshExternalState() {
    loginItemStatus = loginItemService.status
    loginItemErrorKey = nil
    languageErrorKey = nil
    displayErrorKey = nil
    popupDurationErrorKey = nil
    popupDurationDraft = confirmedPopupDuration
    topology = displayTopologyProvider()
    dismissDisplayPicker()
    shortcutRecorder.refreshExternalState()
  }

  public func selectLanguage(_ newLanguage: HostLanguage) {
    guard newLanguage != confirmedLanguage else {
      languageErrorKey = nil
      return
    }
    do {
      try settingsStore.update { $0.language = newLanguage }
    } catch {
      languageControlRevision += 1
      languageErrorKey = "settings.error.save_failed"
      return
    }
    confirmedLanguage = newLanguage
    languageErrorKey = nil
    localization.setPreference(newLanguage)
  }

  public func setLaunchAtLogin(_ enabled: Bool) {
    if enabled {
      enableLaunchAtLogin()
    } else {
      disableLaunchAtLogin()
    }
  }

  public func openLoginItemsSettings() {
    loginItemService.openSystemSettingsLoginItems()
  }

  public func displayLabel(for number: Int) -> String {
    if !topology.isAvailable(number) {
      return localization.localizedFormat("settings.popup_display.unavailable", Int32(number))
    }
    if number == 1 {
      return localization.localized("settings.popup_display.primary")
    }
    return localization.localizedFormat("settings.popup_display.number", Int32(number))
  }

  public var currentDisplayLabel: String {
    displayLabel(for: Int(confirmedPopupDisplay))
  }

  public func toggleDisplayPicker(anchorRect: CGRect, screenVisibleFrame: CGRect? = nil) {
    if isDisplayPickerOpen {
      dismissDisplayPicker()
      return
    }
    shortcutRecorder.cancelRecording()
    topology = displayTopologyProvider()
    guard topology.activeCount > 0 else { return }
    let options = topology.displays.map { entry in
      DisplayPickerOption(number: Int32(entry.number), label: displayLabel(for: entry.number))
    }
    overlayPresenter.show(displays: topology.displays)
    isDisplayPickerOpen = true
    pickerPresenter.present(
      DisplayPickerRequest(
        anchorRect: anchorRect,
        screenVisibleFrame: screenVisibleFrame,
        options: options,
        selectedDisplay: confirmedPopupDisplay
      ),
      onSelect: { [weak self] number in
        self?.selectPopupDisplay(number)
      },
      onDismiss: { [weak self] in
        self?.handlePickerDismissed()
      }
    )
  }

  public func dismissDisplayPicker() {
    guard
      isDisplayPickerOpen || pickerPresenter.isPresented
        || overlayPresenter.activeOverlayCount > 0
    else { return }
    isDisplayPickerOpen = false
    pickerPresenter.dismiss()
    dismissOverlaysIfNeeded()
  }

  public func selectPopupDisplay(_ number: Int32) {
    dismissDisplayPicker()
    guard number > 0 else { return }
    if number == confirmedPopupDisplay {
      displayErrorKey = nil
      return
    }
    do {
      try settingsStore.update { $0.popupDisplay = number }
    } catch {
      displayErrorKey = "settings.error.save_failed"
      return
    }
    confirmedPopupDisplay =
      HostSettings.normalizedPopupDisplay(number) ?? HostSettings.defaultPopupDisplay
    displayErrorKey = nil
  }

  public func handleTransientCleanup() {
    dismissDisplayPicker()
    shortcutRecorder.cancelInteraction()
    commitPopupDuration()
  }

  public func handleScreenParametersChanged() {
    dismissDisplayPicker()
    topology = displayTopologyProvider()
  }

  public func commitPopupDuration() {
    let trimmed = popupDurationDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard HostSettings.isValidPopupDuration(trimmed) else {
      popupDurationErrorKey = "settings.popup_duration.error.invalid"
      return
    }
    if trimmed == confirmedPopupDuration {
      popupDurationDraft = trimmed
      popupDurationErrorKey = nil
      return
    }
    do {
      try settingsStore.update { $0.popupDurationSeconds = trimmed }
    } catch {
      popupDurationErrorKey = "settings.error.save_failed"
      return
    }
    confirmedPopupDuration = trimmed
    popupDurationDraft = trimmed
    popupDurationErrorKey = nil
  }
}

extension GeneralSettingsModel {
  private func enableLaunchAtLogin() {
    let postStatus = loginItemService.registerAndInspectStatus()
    loginItemStatus = postStatus
    switch postStatus {
    case .enabled, .requiresApproval:
      loginItemErrorKey = nil
      persistLaunchAtLoginInitialized()
    case .notRegistered, .notFound:
      loginItemErrorKey = "login_items.error.update_failed"
    }
  }

  private func disableLaunchAtLogin() {
    let unregisterFailed: Bool
    do {
      try loginItemService.unregister()
      unregisterFailed = false
    } catch {
      unregisterFailed = true
    }
    let postStatus = loginItemService.status
    loginItemStatus = postStatus
    if postStatus == .notRegistered || (!unregisterFailed && postStatus != .enabled) {
      loginItemErrorKey = nil
    } else {
      loginItemErrorKey = "login_items.error.update_failed"
    }
  }

  private func persistLaunchAtLoginInitialized() {
    do {
      try settingsStore.update { $0.launchAtLoginInitialized = true }
    } catch {
      loginItemErrorKey = "settings.error.save_failed"
    }
  }

  private func handlePickerDismissed() {
    isDisplayPickerOpen = false
    dismissOverlaysIfNeeded()
  }

  private func dismissOverlaysIfNeeded() {
    if overlayPresenter.activeOverlayCount > 0 {
      overlayPresenter.dismissAll()
    }
  }
}
