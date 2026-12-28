import AppKit
import Foundation
import Testing

@testable import PinGlide

@Suite("Menu Bar, main menu, and activation policy")
@MainActor
struct MenuBarAndActivationTests {
  @Test("Activation policy follows visible Main and Settings windows")
  func activationPolicyFollowsWindows() async throws {
    let harness = try RuntimeHarness(
      launchMode: .explicit, sessionUnlocked: true, status: .registered)
    defer { harness.cleanup() }
    let pairing = FakePairingOperationHandle()
    harness.client.pairingOperationHandle = pairing
    let runtime = harness.start()

    #expect(harness.environment.policyHistory.first == .accessory)
    #expect(harness.environment.activationPolicy == .regular)
    #expect(runtime.coordinator.isMainVisible)
    #expect(harness.environment.activateCount >= 1)

    runtime.openSettings(tab: .general)
    #expect(runtime.coordinator.isSettingsVisible)
    #expect(harness.environment.activationPolicy == .regular)

    runtime.coordinator.closeMain()
    #expect(!runtime.coordinator.isMainVisible)
    #expect(runtime.coordinator.isSettingsVisible)
    #expect(harness.environment.activationPolicy == .regular)
    #expect(harness.client.stopCount == 0)
    #expect(harness.client.commands.contains(.cancelPairing) == false)
    #expect(pairing.cancelCount == 0)

    var cleanupFired = false
    _ = runtime.coordinator.settingsWindowController.addTransientCleanupHook {
      cleanupFired = true
    }
    runtime.coordinator.closeSettings()
    #expect(cleanupFired)
    #expect(!runtime.coordinator.isSettingsVisible)
    #expect(harness.environment.activationPolicy == .accessory)
    #expect(harness.client.stopCount == 0)
  }

  @Test("Silent login stays accessory in Menu Bar until reopen")
  func silentLoginStaysAccessory() async throws {
    let harness = try RuntimeHarness(
      launchMode: .silentLogin, sessionUnlocked: true, status: .registered)
    defer { harness.cleanup() }
    let runtime = harness.start()

    #expect(harness.environment.activationPolicy == .accessory)
    #expect(harness.environment.policyHistory.allSatisfy { $0 == .accessory })
    #expect(!runtime.coordinator.isMainVisible)
    #expect(!runtime.coordinator.isSettingsVisible)
    #expect(harness.statusHost.configureCount > 0)
    #expect(harness.environment.mainMenu != nil)
    #expect(harness.statusHost.menu === runtime.statusBarController?.menu)

    runtime.handleReopen()
    #expect(harness.environment.activationPolicy == .regular)
    #expect(runtime.coordinator.isMainVisible)
  }

  @Test("Menu Bar template icon, localized tooltip, and Settings gating")
  func statusBarMenuAndGating() async throws {
    let harness = try RuntimeHarness(
      launchMode: .silentLogin, sessionUnlocked: true, status: .unregistered)
    defer { harness.cleanup() }
    let runtime = harness.start()
    let controller = try #require(runtime.statusBarController)
    let host = harness.statusHost

    #expect(NSImage(named: "MenuBarIcon") != nil)
    #expect(host.image?.isTemplate == true)
    #expect(host.toolTip == "Pin Glide")
    #expect(host.accessibilityTitle == "Pin Glide")

    let items = controller.menu.items
    #expect(items.count == 4)
    #expect(items[0].title == "Open Pin Glide")
    #expect(items[0].keyEquivalent.isEmpty)
    #expect(items[0].isEnabled)
    #expect(items[1].title == "Settings…")
    #expect(items[1].keyEquivalent == ",")
    #expect(items[1].keyEquivalentModifierMask == .command)
    #expect(!items[1].isEnabled)
    #expect(items[2].isSeparatorItem)
    #expect(items[3].title == "Quit Pin Glide")
    #expect(items[3].keyEquivalent == "q")
    #expect(items[3].keyEquivalentModifierMask == .command)
    #expect(items[3].isEnabled)

    invokeMenuItem(items[1])
    #expect(!runtime.coordinator.isSettingsVisible)

    let enabledStatuses: [RegistrationStatus] = [
      .registered, .revoked, .missingCredential, .malformed, .unavailable,
    ]
    for status in enabledStatuses {
      harness.client.registration.snapshotValue = RegistrationSnapshot(
        status: status, pairings: [])
      controller.refresh()
      #expect(controller.settingsItem.isEnabled, "Settings should be enabled for \(status)")
    }
    harness.client.registration.snapshotValue = RegistrationSnapshot(
      status: .unregistered, pairings: [])
    controller.refresh()
    #expect(!controller.settingsItem.isEnabled)

    harness.client.registration.snapshotValue = RegistrationSnapshot(
      status: .registered, pairings: [])
    controller.menuWillOpen(controller.menu)
    #expect(controller.settingsItem.isEnabled)

    harness.client.registration.snapshotValue = RegistrationSnapshot(
      status: .unregistered, pairings: [])
    harness.client.emit(.refresh)
    #expect(!controller.settingsItem.isEnabled)

    harness.client.registration.snapshotValue = RegistrationSnapshot(
      status: .registered, pairings: [])
    harness.client.emit(.refresh)
    #expect(controller.settingsItem.isEnabled)

    harness.localization.setPreference(.chinese)
    #expect(host.toolTip == "鹊信")
    #expect(host.accessibilityTitle == "鹊信")
    #expect(controller.openMainItem.title == "打开鹊信")
    #expect(controller.settingsItem.title == "设置…")
    #expect(controller.quitItem.title == "退出鹊信")

    harness.localization.setPreference(.english)
    controller.refresh()
    invokeMenuItem(controller.openMainItem)
    #expect(runtime.coordinator.isMainVisible)
    #expect(harness.environment.activationPolicy == .regular)

    harness.client.registration.snapshotValue = RegistrationSnapshot(
      status: .registered, pairings: [])
    controller.refresh()
    invokeMenuItem(controller.settingsItem)
    #expect(runtime.coordinator.isSettingsVisible)

    invokeMenuItem(controller.quitItem)
    #expect(harness.environment.terminateCount == 1)
  }

  @Test("Top App, Edit, and Window menus expose responder-chain items")
  func mainMenuStructureAndResponderChain() async throws {
    let harness = try RuntimeHarness(
      launchMode: .silentLogin, sessionUnlocked: true, status: .unregistered)
    defer { harness.cleanup() }
    let runtime = harness.start()
    let menu = try #require(harness.environment.mainMenu)
    let controller = try #require(runtime.mainMenuController)

    #expect(menu === controller.menu)
    #expect(harness.environment.windowsMenu === controller.windowsMenu)
    #expect(menu.items.map(\.title) == ["Pin Glide", "Edit", "Window"])

    let appItems = try #require(menu.items[0].submenu?.items)
    #expect(appItems.count == 7)
    #expect(appItems[0].title == "Settings…")
    #expect(appItems[0].keyEquivalent == ",")
    #expect(appItems[0].keyEquivalentModifierMask == .command)
    #expect(appItems[0].target === controller)
    #expect(!appItems[0].isEnabled)
    #expect(!controller.validateMenuItem(appItems[0]))
    #expect(appItems[1].isSeparatorItem)
    #expect(appItems[2].title == "Hide Pin Glide")
    #expect(appItems[2].action == #selector(NSApplication.hide(_:)))
    #expect(appItems[2].keyEquivalent == "h")
    #expect(appItems[2].keyEquivalentModifierMask == .command)
    #expect(appItems[2].target == nil)
    #expect(appItems[3].title == "Hide Others")
    #expect(appItems[3].action == #selector(NSApplication.hideOtherApplications(_:)))
    #expect(appItems[3].keyEquivalent == "h")
    #expect(appItems[3].keyEquivalentModifierMask == [.command, .option])
    #expect(appItems[3].target == nil)
    #expect(appItems[4].title == "Show All")
    #expect(appItems[4].action == #selector(NSApplication.unhideAllApplications(_:)))
    #expect(appItems[4].keyEquivalent.isEmpty)
    #expect(appItems[4].target == nil)
    #expect(appItems[5].isSeparatorItem)
    #expect(appItems[6].title == "Quit Pin Glide")
    #expect(appItems[6].action == #selector(NSApplication.terminate(_:)))
    #expect(appItems[6].keyEquivalent == "q")
    #expect(appItems[6].keyEquivalentModifierMask == .command)
    #expect(appItems[6].target == nil)

    let editItems = try #require(menu.items[1].submenu?.items)
    #expect(editItems.map(\.title) == ["Undo", "Redo", "", "Cut", "Copy", "Paste", "Select All"])
    #expect(editItems[2].isSeparatorItem)
    #expect(editItems[0].action == Selector(("undo:")))
    #expect(editItems[0].keyEquivalent == "z")
    #expect(editItems[0].keyEquivalentModifierMask == .command)
    #expect(editItems[1].action == Selector(("redo:")))
    #expect(editItems[1].keyEquivalent == "z")
    #expect(editItems[1].keyEquivalentModifierMask == [.command, .shift])
    #expect(editItems[3].action == #selector(NSText.cut(_:)))
    #expect(editItems[3].keyEquivalent == "x")
    #expect(editItems[4].action == #selector(NSText.copy(_:)))
    #expect(editItems[4].keyEquivalent == "c")
    #expect(editItems[5].action == #selector(NSText.paste(_:)))
    #expect(editItems[5].keyEquivalent == "v")
    #expect(editItems[6].action == #selector(NSText.selectAll(_:)))
    #expect(editItems[6].keyEquivalent == "a")
    for item in editItems where !item.isSeparatorItem {
      #expect(item.target == nil)
      #expect(item.keyEquivalentModifierMask.contains(.command))
    }

    let windowItems = controller.windowsMenu.items
    #expect(windowItems.map(\.title) == ["Minimize", "Close Window"])
    #expect(windowItems[0].action == #selector(NSWindow.performMiniaturize(_:)))
    #expect(windowItems[0].keyEquivalent == "m")
    #expect(windowItems[0].keyEquivalentModifierMask == .command)
    #expect(windowItems[0].target == nil)
    #expect(windowItems[1].action == #selector(NSWindow.performClose(_:)))
    #expect(windowItems[1].keyEquivalent == "w")
    #expect(windowItems[1].keyEquivalentModifierMask == .command)
    #expect(windowItems[1].target == nil)
  }

  @Test("Main menu localizes in place and gates Settings on registration status")
  func mainMenuLocalizationAndSettingsGating() async throws {
    let harness = try RuntimeHarness(
      launchMode: .silentLogin, sessionUnlocked: true, status: .unregistered)
    defer { harness.cleanup() }
    let runtime = harness.start()
    let menu = try #require(harness.environment.mainMenu)
    let controller = try #require(runtime.mainMenuController)
    let appItems = try #require(menu.items[0].submenu?.items)
    let editItems = try #require(menu.items[1].submenu?.items)
    let windowItems = controller.windowsMenu.items

    harness.localization.setPreference(.chinese)
    #expect(menu.items.map(\.title) == ["鹊信", "编辑", "窗口"])
    #expect(appItems[0].title == "设置…")
    #expect(appItems[2].title == "隐藏鹊信")
    #expect(appItems[3].title == "隐藏其他")
    #expect(appItems[4].title == "全部显示")
    #expect(appItems[6].title == "退出鹊信")
    #expect(editItems.map(\.title) == ["撤销", "重做", "", "剪切", "复制", "粘贴", "全选"])
    #expect(windowItems.map(\.title) == ["最小化", "关闭窗口"])

    harness.client.registration.snapshotValue = RegistrationSnapshot(
      status: .registered, pairings: [])
    harness.client.emit(.refresh)
    #expect(appItems[0].isEnabled)
    #expect(controller.validateMenuItem(appItems[0]))
    harness.client.registration.snapshotValue = RegistrationSnapshot(
      status: .unregistered, pairings: [])
    harness.client.emit(.state(Snapshot(delivery: .unregistered, pairing: nil)))
    #expect(!appItems[0].isEnabled)
    harness.client.registration.snapshotValue = RegistrationSnapshot(
      status: .registered, pairings: [])
    harness.client.emit(.state(Snapshot(delivery: .ready, pairing: nil)))
    #expect(appItems[0].isEnabled)
    invokeMenuItem(appItems[0])
    #expect(runtime.coordinator.isSettingsVisible)
    #expect(harness.environment.activationPolicy == .regular)
  }
}
