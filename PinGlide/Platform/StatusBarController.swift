import AppKit
import Foundation

@MainActor
protocol StatusItemHosting: AnyObject {
  var menu: NSMenu? { get set }
  func configure(image: NSImage, toolTip: String, accessibilityTitle: String)
  func remove()
}

@MainActor
final class SystemStatusItemHost: StatusItemHosting {
  private let statusItem: NSStatusItem

  init() {
    statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
  }

  var menu: NSMenu? {
    get { statusItem.menu }
    set { statusItem.menu = newValue }
  }

  func configure(image: NSImage, toolTip: String, accessibilityTitle: String) {
    image.isTemplate = true
    statusItem.button?.image = image
    statusItem.button?.imagePosition = .imageOnly
    statusItem.button?.toolTip = toolTip
    statusItem.button?.setAccessibilityTitle(accessibilityTitle)
  }

  func remove() {
    NSStatusBar.system.removeStatusItem(statusItem)
  }
}

@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
  let menu: NSMenu
  let openMainItem: NSMenuItem
  let settingsItem: NSMenuItem
  let quitItem: NSMenuItem

  private let host: any StatusItemHosting
  private let localization: LocalizationController
  private let notificationCenter: NotificationCenter
  private let registrationStatusProvider: @MainActor () -> RegistrationStatus
  private let onOpenMain: @MainActor () -> Void
  private let onOpenSettings: @MainActor () -> Void
  private let onQuit: @MainActor () -> Void
  nonisolated(unsafe) private var localizationObserver: NSObjectProtocol?
  private var isActive = true

  init(
    host: any StatusItemHosting,
    localization: LocalizationController,
    registrationStatusProvider: @escaping @MainActor () -> RegistrationStatus,
    onOpenMain: @escaping @MainActor () -> Void,
    onOpenSettings: @escaping @MainActor () -> Void,
    onQuit: @escaping @MainActor () -> Void
  ) {
    self.host = host
    self.localization = localization
    self.notificationCenter = localization.notificationCenter
    self.registrationStatusProvider = registrationStatusProvider
    self.onOpenMain = onOpenMain
    self.onOpenSettings = onOpenSettings
    self.onQuit = onQuit

    let menu = NSMenu()
    menu.autoenablesItems = false
    let openMainItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let settingsItem = NSMenuItem(title: "", action: nil, keyEquivalent: ",")
    settingsItem.keyEquivalentModifierMask = [.command]
    let quitItem = NSMenuItem(title: "", action: nil, keyEquivalent: "q")
    quitItem.keyEquivalentModifierMask = [.command]
    self.menu = menu
    self.openMainItem = openMainItem
    self.settingsItem = settingsItem
    self.quitItem = quitItem
    super.init()

    openMainItem.target = self
    openMainItem.action = #selector(openMainAction(_:))
    settingsItem.target = self
    settingsItem.action = #selector(openSettingsAction(_:))
    quitItem.target = self
    quitItem.action = #selector(quitAction(_:))
    menu.addItem(openMainItem)
    menu.addItem(settingsItem)
    menu.addItem(.separator())
    menu.addItem(quitItem)
    menu.delegate = self
    host.menu = menu

    localizationObserver = MainActorNotificationObserver.observe(
      center: localization.notificationCenter,
      name: LocalizationController.didChangeNotification,
      object: localization
    ) { [weak self] in
      self?.refresh()
    }
    refresh()
  }

  deinit {
    if let localizationObserver {
      notificationCenter.removeObserver(localizationObserver)
    }
  }

  func refresh() {
    guard isActive else { return }
    let appName = localization.localized("product.name")
    let image = Self.templateIcon()
    host.configure(image: image, toolTip: appName, accessibilityTitle: appName)
    openMainItem.title = localization.localized("menu.open")
    settingsItem.title = localization.localized("menu.settings")
    quitItem.title = localization.localized("menu.quit")
    let settingsEnabled = isActive && registrationStatusProvider() != .unregistered
    openMainItem.isEnabled = isActive
    settingsItem.isEnabled = settingsEnabled
    quitItem.isEnabled = isActive
  }

  func teardown() {
    guard isActive else { return }
    isActive = false
    openMainItem.isEnabled = false
    settingsItem.isEnabled = false
    quitItem.isEnabled = false
    if let localizationObserver {
      notificationCenter.removeObserver(localizationObserver)
      self.localizationObserver = nil
    }
    host.menu = nil
    host.remove()
  }

  func menuWillOpen(_ menu: NSMenu) {
    refresh()
  }

  @objc private func openMainAction(_ sender: Any?) {
    guard isActive else { return }
    onOpenMain()
  }

  @objc private func openSettingsAction(_ sender: Any?) {
    guard isActive, settingsItem.isEnabled else { return }
    onOpenSettings()
  }

  @objc private func quitAction(_ sender: Any?) {
    guard isActive else { return }
    onQuit()
  }

  private static func templateIcon() -> NSImage {
    let image =
      NSImage(named: "MenuBarIcon")
      ?? NSImage(systemSymbolName: "envelope", accessibilityDescription: nil)
      ?? NSImage()
    image.isTemplate = true
    return image
  }
}
