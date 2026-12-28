import AppKit

extension SettingsWindowController: NSToolbarDelegate {
  public func refreshLocalizedChrome() {
    let title = localization.localized(selectedTab.localizedKey)
    window?.title = title
    for item in window?.toolbar?.items ?? [] {
      guard let tab = SettingsTab(toolbarIdentifier: item.itemIdentifier) else { continue }
      let label = localization.localized(tab.localizedKey)
      item.label = label
      item.paletteLabel = label
      item.toolTip = label
      item.image = NSImage(systemSymbolName: tab.symbolName, accessibilityDescription: label)
    }
  }

  public func toolbar(
    _ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
    willBeInsertedIntoToolbar flag: Bool
  ) -> NSToolbarItem? {
    guard let tab = SettingsTab(toolbarIdentifier: itemIdentifier) else { return nil }
    let item = NSToolbarItem(itemIdentifier: itemIdentifier)
    let label = localization.localized(tab.localizedKey)
    item.label = label
    item.paletteLabel = label
    item.toolTip = label
    item.image = NSImage(systemSymbolName: tab.symbolName, accessibilityDescription: label)
    item.target = self
    item.action = #selector(toolbarTabClicked(_:))
    return item
  }

  public func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    [
      .flexibleSpace, SettingsTab.general.toolbarIdentifier,
      SettingsTab.aiExtraction.toolbarIdentifier, .flexibleSpace,
    ]
  }

  public func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    toolbarDefaultItemIdentifiers(toolbar)
  }

  public func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    SettingsTab.allCases.map(\.toolbarIdentifier)
  }

  @objc private func toolbarTabClicked(_ sender: NSToolbarItem) {
    guard let tab = SettingsTab(toolbarIdentifier: sender.itemIdentifier) else { return }
    selectTab(tab)
  }
}
