import Foundation

struct LocalizedCopyEntry {
  let key: String
  let en: String
  let zhHans: String
}

let localizationCatalogEntries: [LocalizedCopyEntry] =
  [
    LocalizedCopyEntry(
      key: "ai.action.hide",
      en: "Hide",
      zhHans: "隐藏",
    ),
    LocalizedCopyEntry(
      key: "ai.action.show",
      en: "Show",
      zhHans: "显示",
    ),
    LocalizedCopyEntry(
      key: "ai.api_key",
      en: "API Key",
      zhHans: "API Key",
    ),
    LocalizedCopyEntry(
      key: "ai.base_url",
      en: "Base URL",
      zhHans: "Base URL",
    ),
    LocalizedCopyEntry(
      key: "ai.disclosure",
      en: "When enabled, this Mac screens SMS from all paired Senders locally and sends "
        + "the full text of matching messages directly to the selected model provider.",
      zhHans: "开启后，本机会筛选所有已配对设备的短信，将匹配的短信全文直接发给所选模型提供商。",
    ),
    LocalizedCopyEntry(
      key: "ai.error.details_required",
      en: "Enter OpenAI-compatible API details.",
      zhHans: "请填写兼容 OpenAI 的接口信息。",
    ),
    LocalizedCopyEntry(
      key: "ai.error.https_required",
      en: "Use HTTPS. HTTP is allowed for loopback addresses.",
      zhHans: "请用 HTTPS 地址，本机回环地址可用 HTTP。",
    ),
    LocalizedCopyEntry(
      key: "ai.error.key_read_failed",
      en: "Could not read the key. Enter it again.",
      zhHans: "无法读取密钥，请重新输入。",
    ),
    LocalizedCopyEntry(
      key: "ai.error.key_required",
      en: "Enter an API Key.",
      zhHans: "请输入 API Key。",
    ),
    LocalizedCopyEntry(
      key: "ai.error.model_required",
      en: "Enter a model name.",
      zhHans: "请输入模型名称。",
    ),
    LocalizedCopyEntry(
      key: "ai.error.save_failed",
      en: "Save failed. Retry.",
      zhHans: "保存失败，请重试。",
    ),
    LocalizedCopyEntry(
      key: "ai.model_name",
      en: "Model name",
      zhHans: "Model name",
    ),
    LocalizedCopyEntry(
      key: "ai.model_source.builtin",
      en: "Built-in · Bailian",
      zhHans: "内置 · 百炼",
    ),
    LocalizedCopyEntry(
      key: "ai.model_source.custom",
      en: "Custom",
      zhHans: "自定义",
    ),
    LocalizedCopyEntry(
      key: "ai.model_source.label",
      en: "Model source",
      zhHans: "模型来源",
    ),
    LocalizedCopyEntry(
      key: "ai.reasoning_effort",
      en: "Reasoning Effort",
      zhHans: "Reasoning Effort",
    ),
    LocalizedCopyEntry(
      key: "ai.reasoning_effort.placeholder",
      en: "Optional; blank to omit",
      zhHans: "选填，留空则省略",
    ),
    LocalizedCopyEntry(
      key: "ai.toggle",
      en: "Use AI to extract codes",
      zhHans: "用 AI 提取验证码",
    ),
    LocalizedCopyEntry(
      key: "common.cancel",
      en: "Cancel",
      zhHans: "取消",
    ),
    LocalizedCopyEntry(
      key: "common.delete",
      en: "Delete",
      zhHans: "删除",
    ),
    LocalizedCopyEntry(
      key: "common.save",
      en: "Save",
      zhHans: "保存",
    ),
    LocalizedCopyEntry(
      key: "login_items.guidance",
      en: "Allow Pin Glide in System Settings › General › Login Items & Extensions.",
      zhHans: "请在“系统设置 › 通用 › 登录项与扩展”中允许鹊信在后台运行。",
    ),
    LocalizedCopyEntry(
      key: "login_items.open_settings",
      en: "Open Login Items Settings",
      zhHans: "打开登录项设置",
    ),
    LocalizedCopyEntry(
      key: "main.needs_pairing_again",
      en: "Needs pairing again",
      zhHans: "需要重新配对",
    ),
    LocalizedCopyEntry(
      key: "main.pair_new_device",
      en: "Pair a new device",
      zhHans: "配对新设备",
    ),
    LocalizedCopyEntry(
      key: "main.paired_devices",
      en: "Paired devices",
      zhHans: "已配对设备",
    ),
    LocalizedCopyEntry(
      key: "main.retry",
      en: "Retry",
      zhHans: "重试",
    ),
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
      key: "menu.window",
      en: "Window",
      zhHans: "窗口",
    ),
  ] + localizationCatalogEntriesPart2
