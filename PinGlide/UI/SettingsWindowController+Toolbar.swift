import AppKit

extension SettingsWindowController: NSToolbarDelegate {
  public func refreshLocalizedChrome() {
    window?.title = localization.localized("settings.title")
    for item in window?.toolbar?.items ?? [] {
      guard let tab = SettingsTab(toolbarIdentifier: item.itemIdentifier) else { continue }
      configure(item, for: tab)
    }
  }

  public func toolbar(
    _ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
    willBeInsertedIntoToolbar flag: Bool
  ) -> NSToolbarItem? {
    guard let tab = SettingsTab(toolbarIdentifier: itemIdentifier) else { return nil }
    let item = NSToolbarItem(itemIdentifier: itemIdentifier)
    configure(item, for: tab)
    item.target = self
    item.action = #selector(toolbarTabClicked(_:))
    return item
  }

  private func configure(_ item: NSToolbarItem, for tab: SettingsTab) {
    let label = localization.localized(tab.localizedKey)
    item.label = label
    item.paletteLabel = label
    item.toolTip = label
    item.image = NSImage(systemSymbolName: tab.symbolName, accessibilityDescription: label)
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
