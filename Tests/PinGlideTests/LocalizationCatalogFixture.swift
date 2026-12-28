import Foundation

struct LocalizedCopyEntry {
  let key: String
  let en: String
  let zhHans: String
}

let localizationCatalogEntries: [LocalizedCopyEntry] = [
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
  LocalizedCopyEntry(
    key: "pairing.action.refresh_qr",
    en: "Refresh QR code",
    zhHans: "刷新二维码",
  ),
  LocalizedCopyEntry(
    key: "pairing.action.try_again",
    en: "Try again",
    zhHans: "重试",
  ),
  LocalizedCopyEntry(
    key: "pairing.add_device_title",
    en: "Add a device",
    zhHans: "添加设备",
  ),
  LocalizedCopyEntry(
    key: "pairing.problem.canceled",
    en: "Pairing was canceled.",
    zhHans: "配对已取消。",
  ),
  LocalizedCopyEntry(
    key: "pairing.problem.create_failed",
    en: "Could not prepare the pairing QR code.",
    zhHans: "无法准备配对二维码。",
  ),
  LocalizedCopyEntry(
    key: "pairing.problem.enrollment_unavailable",
    en: "Could not verify the local registration state.",
    zhHans: "无法核实本地注册状态。",
  ),
  LocalizedCopyEntry(
    key: "pairing.problem.expired",
    en: "The QR code has expired.",
    zhHans: "二维码已过期。",
  ),
  LocalizedCopyEntry(
    key: "pairing.problem.failed",
    en: "Pairing failed. Please try again.",
    zhHans: "配对失败，请重试。",
  ),
  LocalizedCopyEntry(
    key: "pairing.problem.recovery_unavailable",
    en: "This Receiver cannot be recovered.",
    zhHans: "无法恢复此接收端。",
  ),
  LocalizedCopyEntry(
    key: "pairing.recover_title",
    en: "Recover Receiver",
    zhHans: "恢复接收端",
  ),
  LocalizedCopyEntry(
    key: "pairing.register_new_receiver",
    en: "Register a new Receiver",
    zhHans: "注册新接收端",
  ),
  LocalizedCopyEntry(
    key: "pairing.resume_banner",
    en: "Pairing still in progress",
    zhHans: "配对仍在进行中",
  ),
  LocalizedCopyEntry(
    key: "pairing.resume_view",
    en: "Resume view",
    zhHans: "返回查看",
  ),
  LocalizedCopyEntry(
    key: "pairing.stage.checking_registration",
    en: "Checking the registration result…",
    zhHans: "正在核实注册结果…",
  ),
  LocalizedCopyEntry(
    key: "pairing.stage.complete",
    en: "Pairing complete",
    zhHans: "配对完成",
  ),
  LocalizedCopyEntry(
    key: "pairing.stage.connecting",
    en: "Connecting to the delivery service…",
    zhHans: "正在连接接收服务…",
  ),
  LocalizedCopyEntry(
    key: "pairing.stage.pairing",
    en: "Pairing…",
    zhHans: "正在配对…",
  ),
  LocalizedCopyEntry(
    key: "pairing.stage.preparing_qr",
    en: "Preparing QR code…",
    zhHans: "正在准备二维码…",
  ),
  LocalizedCopyEntry(
    key: "pairing.stage.preparing_receiver",
    en: "Preparing the Receiver…",
    zhHans: "正在准备接收端…",
  ),
  LocalizedCopyEntry(
    key: "pairing.stage.waiting",
    en: "Waiting for scan · %@",
    zhHans: "等待扫码，剩余 %@",
  ),
  LocalizedCopyEntry(
    key: "pairing.title",
    en: "Pairing",
    zhHans: "配对",
  ),
  LocalizedCopyEntry(
    key: "popup.copy_code",
    en: "Copy code",
    zhHans: "复制验证码",
  ),
  LocalizedCopyEntry(
    key: "popup.extracting",
    en: "Extracting code",
    zhHans: "正在提取验证码",
  ),
  LocalizedCopyEntry(
    key: "product.name",
    en: "Pin Glide",
    zhHans: "鹊信",
  ),
  LocalizedCopyEntry(
    key: "receiver.empty",
    en: "No devices paired yet.",
    zhHans: "还没有已配对的设备。",
  ),
  LocalizedCopyEntry(
    key: "receiver.malformed",
    en: "Could not read the local Receiver registration.",
    zhHans: "无法读取本地接收端注册信息。",
  ),
  LocalizedCopyEntry(
    key: "receiver.missing_credential",
    en: "Could not read the local Receiver credential.",
    zhHans: "无法读取本地接收凭据。",
  ),
  LocalizedCopyEntry(
    key: "receiver.revoked",
    en: "This Receiver has been removed.",
    zhHans: "此接收端已被移除。",
  ),
  LocalizedCopyEntry(
    key: "sender.device_name",
    en: "Device name",
    zhHans: "设备名称",
  ),
  LocalizedCopyEntry(
    key: "sender.done",
    en: "Done",
    zhHans: "完成",
  ),
  LocalizedCopyEntry(
    key: "sender.enter_name",
    en: "Enter device name",
    zhHans: "输入设备名称",
  ),
  LocalizedCopyEntry(
    key: "sender.error.duplicate",
    en: "A device with this name already exists.",
    zhHans: "已存在同名的设备。",
  ),
  LocalizedCopyEntry(
    key: "sender.error.empty",
    en: "Enter a device name.",
    zhHans: "请输入设备名称。",
  ),
  LocalizedCopyEntry(
    key: "sender.error.too_long",
    en: "Device name must be 40 characters or fewer.",
    zhHans: "设备名称不能超过 40 个字符。",
  ),
  LocalizedCopyEntry(
    key: "settings.language.chinese",
    en: "简体中文",
    zhHans: "简体中文",
  ),
  LocalizedCopyEntry(
    key: "settings.language.english",
    en: "English",
    zhHans: "English",
  ),
  LocalizedCopyEntry(
    key: "settings.language.follow_system",
    en: "Follow system",
    zhHans: "跟随系统",
  ),
  LocalizedCopyEntry(
    key: "settings.language.label",
    en: "Interface language",
    zhHans: "界面语言",
  ),
  LocalizedCopyEntry(
    key: "settings.launch_at_login",
    en: "Launch at login",
    zhHans: "登录时启动",
  ),
  LocalizedCopyEntry(
    key: "settings.popup_display.label",
    en: "Popup display",
    zhHans: "弹窗显示显示器",
  ),
  LocalizedCopyEntry(
    key: "settings.popup_display.number",
    en: "Display %d",
    zhHans: "显示器 %d",
  ),
  LocalizedCopyEntry(
    key: "settings.popup_display.primary",
    en: "Display 1 (Primary)",
    zhHans: "显示器 1（主显示器）",
  ),
  LocalizedCopyEntry(
    key: "settings.popup_display.unavailable",
    en: "Display %d (Unavailable)",
    zhHans: "显示器 %d（不可用）",
  ),
  LocalizedCopyEntry(
    key: "settings.popup_duration.label",
    en: "Popup duration",
    zhHans: "弹窗显示时长",
  ),
  LocalizedCopyEntry(
    key: "settings.popup_duration.unit",
    en: "s",
    zhHans: "秒",
  ),
  LocalizedCopyEntry(
    key: "settings.shortcut.clear",
    en: "Clear",
    zhHans: "清除",
  ),
  LocalizedCopyEntry(
    key: "settings.shortcut.label",
    en: "Copy code shortcut",
    zhHans: "复制验证码快捷键",
  ),
  LocalizedCopyEntry(
    key: "settings.shortcut.unassigned",
    en: "Unassigned",
    zhHans: "未设置",
  ),
  LocalizedCopyEntry(
    key: "settings.tab.ai_extraction",
    en: "AI Extraction",
    zhHans: "AI 提取",
  ),
  LocalizedCopyEntry(
    key: "settings.tab.general",
    en: "General",
    zhHans: "通用",
  ),
  LocalizedCopyEntry(
    key: "settings.title",
    en: "Settings",
    zhHans: "设置",
  ),
  LocalizedCopyEntry(
    key: "shortcut.action.use_anyway",
    en: "Use anyway",
    zhHans: "仍然使用",
  ),
  LocalizedCopyEntry(
    key: "shortcut.error.menu_conflict",
    en: "Conflicts with a Pin Glide menu shortcut. Previous shortcut unchanged.",
    zhHans: "此快捷键与鹊信菜单项冲突，原有快捷键保持不变。",
  ),
  LocalizedCopyEntry(
    key: "shortcut.error.system_conflict",
    en: "Already used by macOS. Previous shortcut unchanged.",
    zhHans: "此快捷键已被 macOS 系统占用，原有快捷键保持不变。",
  ),
  LocalizedCopyEntry(
    key: "shortcut.hint.modifiers_only",
    en: "Press a modifier with a key. No response may mean it is already used by macOS "
      + "or another app.",
    zhHans: "请同时按下修饰键和一个普通键；若按键无响应，该组合可能已被系统或其他应用占用。",
  ),
  LocalizedCopyEntry(
    key: "shortcut.hint.orphaned_keyup",
    en: "Could not capture the shortcut—it may already be in use by macOS or another "
      + "app.",
    zhHans: "未能捕获按键，此快捷键可能已被 macOS 或其他应用占用，请尝试其他组合。",
  ),
  LocalizedCopyEntry(
    key: "shortcut.prompt.escape_cancel",
    en: "Esc to cancel",
    zhHans: "按 Esc 取消",
  ),
  LocalizedCopyEntry(
    key: "shortcut.prompt.press",
    en: "Press shortcut…",
    zhHans: "请按下快捷键组合…",
  ),
  LocalizedCopyEntry(
    key: "shortcut.warning.common",
    en: "This is a common macOS shortcut. Use it anyway?",
    zhHans: "这是 macOS 常用快捷键，是否确认使用？",
  ),
  LocalizedCopyEntry(
    key: "welcome.get_started",
    en: "Get started",
    zhHans: "开始使用",
  ),
  LocalizedCopyEntry(
    key: "welcome.headline",
    en: "Receive SMS on your Mac",
    zhHans: "在 Mac 上接收短信",
  ),
  LocalizedCopyEntry(
    key: "welcome.subhead",
    en: "New messages pop up. Copy verification codes in one click.",
    zhHans: "新短信自动弹出，验证码一键复制。",
  ),
]
