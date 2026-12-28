import AppKit
import Foundation

@MainActor
final class MainMenuController: NSObject, NSMenuItemValidation {
  let menu: NSMenu
  let windowsMenu: NSMenu
  let settingsItem: NSMenuItem

  private let appMenuItem: NSMenuItem
  private let editMenuItem: NSMenuItem
  private let windowMenuItem: NSMenuItem
  private let appSubmenu: NSMenu
  private let editSubmenu: NSMenu
  private let localization: LocalizationController
  private let notificationCenter: NotificationCenter
  private let registrationStatusProvider: @MainActor () -> RegistrationStatus
  private let onOpenSettings: @MainActor () -> Void
  private var titleBindings: [(item: NSMenuItem, key: String)] = []
  nonisolated(unsafe) private var localizationObserver: NSObjectProtocol?
  private var isAcceptingCommands = true

  init(
    localization: LocalizationController,
    registrationStatusProvider: @escaping @MainActor () -> RegistrationStatus,
    onOpenSettings: @escaping @MainActor () -> Void
  ) {
    let mainMenu = NSMenu()
    let settingsItem = NSMenuItem(title: "", action: nil, keyEquivalent: ",")
    settingsItem.keyEquivalentModifierMask = [.command]
    var bindings: [(item: NSMenuItem, key: String)] = [(settingsItem, "menu.settings")]

    let appSubmenu = Self.makeAppSubmenu(settingsItem: settingsItem, bindings: &bindings)
    let editSubmenu = Self.makeEditSubmenu(bindings: &bindings)
    let windowSubmenu = Self.makeWindowSubmenu(bindings: &bindings)

    let appMenuItem = NSMenuItem()
    let editMenuItem = NSMenuItem()
    let windowMenuItem = NSMenuItem()
    appMenuItem.submenu = appSubmenu
    editMenuItem.submenu = editSubmenu
    windowMenuItem.submenu = windowSubmenu
    mainMenu.addItem(appMenuItem)
    mainMenu.addItem(editMenuItem)
    mainMenu.addItem(windowMenuItem)

    self.menu = mainMenu
    self.windowsMenu = windowSubmenu
    self.settingsItem = settingsItem
    self.appMenuItem = appMenuItem
    self.editMenuItem = editMenuItem
    self.windowMenuItem = windowMenuItem
    self.appSubmenu = appSubmenu
    self.editSubmenu = editSubmenu
    self.localization = localization
    self.notificationCenter = localization.notificationCenter
    self.registrationStatusProvider = registrationStatusProvider
    self.onOpenSettings = onOpenSettings
    self.titleBindings = bindings
    super.init()

    settingsItem.target = self
    settingsItem.action = #selector(openSettingsAction(_:))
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
    for binding in titleBindings {
      binding.item.title = localization.localized(binding.key)
    }
    for pair in [
      (appMenuItem, appSubmenu, "menu.app"),
      (editMenuItem, editSubmenu, "menu.edit"),
      (windowMenuItem, windowsMenu, "menu.window"),
    ] {
      let title = localization.localized(pair.2)
      pair.0.title = title
      pair.1.title = title
    }
    let settingsEnabled = isAcceptingCommands && registrationStatusProvider() != .unregistered
    settingsItem.isEnabled = settingsEnabled
  }

  func teardown() {
    guard isAcceptingCommands else { return }
    isAcceptingCommands = false
    settingsItem.isEnabled = false
    if let localizationObserver {
      notificationCenter.removeObserver(localizationObserver)
      self.localizationObserver = nil
    }
  }

  func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
    if menuItem === settingsItem {
      return isAcceptingCommands && registrationStatusProvider() != .unregistered
    }
    return isAcceptingCommands
  }

  @objc private func openSettingsAction(_ sender: Any?) {
    guard isAcceptingCommands, registrationStatusProvider() != .unregistered else { return }
    onOpenSettings()
  }

  private static func makeAppSubmenu(
    settingsItem: NSMenuItem, bindings: inout [(item: NSMenuItem, key: String)]
  ) -> NSMenu {
    let menu = NSMenu()
    menu.addItem(settingsItem)
    menu.addItem(.separator())
    menu.addItem(
      localizedItem(
        "menu.hide", keyEquivalent: "h", modifiers: [.command],
        action: #selector(NSApplication.hide(_:)), bindings: &bindings))
    menu.addItem(
      localizedItem(
        "menu.hide_others", keyEquivalent: "h", modifiers: [.command, .option],
        action: #selector(NSApplication.hideOtherApplications(_:)), bindings: &bindings))
    menu.addItem(
      localizedItem(
        "menu.show_all", keyEquivalent: "", modifiers: [],
        action: #selector(NSApplication.unhideAllApplications(_:)), bindings: &bindings))
    menu.addItem(.separator())
    menu.addItem(
      localizedItem(
        "menu.quit", keyEquivalent: "q", modifiers: [.command],
        action: #selector(NSApplication.terminate(_:)), bindings: &bindings))
    return menu
  }

  private static func makeEditSubmenu(
    bindings: inout [(item: NSMenuItem, key: String)]
  ) -> NSMenu {
    let menu = NSMenu()
    menu.addItem(
      localizedItem(
        "menu.edit.undo", keyEquivalent: "z", modifiers: [.command],
        action: Selector(("undo:")), bindings: &bindings))
    menu.addItem(
      localizedItem(
        "menu.edit.redo", keyEquivalent: "z", modifiers: [.command, .shift],
        action: Selector(("redo:")), bindings: &bindings))
    menu.addItem(.separator())
    menu.addItem(
      localizedItem(
        "menu.edit.cut", keyEquivalent: "x", modifiers: [.command],
        action: #selector(NSText.cut(_:)), bindings: &bindings))
    menu.addItem(
      localizedItem(
        "menu.edit.copy", keyEquivalent: "c", modifiers: [.command],
        action: #selector(NSText.copy(_:)), bindings: &bindings))
    menu.addItem(
      localizedItem(
        "menu.edit.paste", keyEquivalent: "v", modifiers: [.command],
        action: #selector(NSText.paste(_:)), bindings: &bindings))
    menu.addItem(
      localizedItem(
        "menu.edit.select_all", keyEquivalent: "a", modifiers: [.command],
        action: #selector(NSText.selectAll(_:)), bindings: &bindings))
    return menu
  }

  private static func makeWindowSubmenu(
    bindings: inout [(item: NSMenuItem, key: String)]
  ) -> NSMenu {
    let menu = NSMenu()
    menu.addItem(
      localizedItem(
        "menu.window.minimize", keyEquivalent: "m", modifiers: [.command],
        action: #selector(NSWindow.performMiniaturize(_:)), bindings: &bindings))
    menu.addItem(
      localizedItem(
        "menu.window.close", keyEquivalent: "w", modifiers: [.command],
        action: #selector(NSWindow.performClose(_:)), bindings: &bindings))
    return menu
  }

  private static func localizedItem(
    _ key: String,
    keyEquivalent: String,
    modifiers: NSEvent.ModifierFlags,
    action: Selector,
    bindings: inout [(item: NSMenuItem, key: String)]
  ) -> NSMenuItem {
    let item = NSMenuItem(title: "", action: action, keyEquivalent: keyEquivalent)
    item.keyEquivalentModifierMask = modifiers
    bindings.append((item, key))
    return item
  }
}
