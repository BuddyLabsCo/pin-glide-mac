import Foundation

@testable import PinGlide

let localizationCatalogMenuEntries: [LocalizedCopyEntry] = [
  LocalizedCopyEntry(
    key: "menu.app",
    en: "Pin Glide",
    zhHans: "鹊信",
  ),

  LocalizedCopyEntry(
    key: "menu.edit",
    en: "Edit",
    zhHans: "编辑",
  ),

  LocalizedCopyEntry(
    key: "menu.edit.copy",
    en: "Copy",
    zhHans: "复制",
  ),

  LocalizedCopyEntry(
    key: "menu.edit.cut",
    en: "Cut",
    zhHans: "剪切",
  ),

  LocalizedCopyEntry(
    key: "menu.edit.paste",
    en: "Paste",
    zhHans: "粘贴",
  ),

  LocalizedCopyEntry(
    key: "menu.edit.redo",
    en: "Redo",
    zhHans: "重做",
  ),

  LocalizedCopyEntry(
    key: "menu.edit.select_all",
    en: "Select All",
    zhHans: "全选",
  ),

  LocalizedCopyEntry(
    key: "menu.edit.undo",
    en: "Undo",
    zhHans: "撤销",
  ),

  LocalizedCopyEntry(
    key: "menu.hide",
    en: "Hide Pin Glide",
    zhHans: "隐藏鹊信",
  ),

  LocalizedCopyEntry(
    key: "menu.hide_others",
    en: "Hide Others",
    zhHans: "隐藏其他",
  ),

  LocalizedCopyEntry(
    key: "menu.open",
    en: "Open Pin Glide",
    zhHans: "打开鹊信",
  ),

  LocalizedCopyEntry(
    key: "menu.quit",
    en: "Quit Pin Glide",
    zhHans: "退出鹊信",
  ),

  LocalizedCopyEntry(
    key: "menu.settings",
    en: "Settings…",
    zhHans: "设置…",
  ),

  LocalizedCopyEntry(
    key: "menu.show_all",
    en: "Show All",
    zhHans: "全部显示",
  ),

  LocalizedCopyEntry(
    key: "menu.window",
    en: "Window",
    zhHans: "窗口",
  ),

  LocalizedCopyEntry(
    key: "menu.window.close",
    en: "Close",
    zhHans: "关闭",
  ),

  LocalizedCopyEntry(
    key: "menu.window.minimize",
    en: "Minimize",
    zhHans: "最小化",
  ),
]

let localizationCatalogEntries =
  localizationCatalogBaseEntries + localizationCatalogMenuEntries
