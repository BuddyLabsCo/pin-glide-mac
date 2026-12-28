import AppKit
import Foundation
import SwiftUI
import Testing

@testable import PinGlide

@MainActor
private final class HookRecorder {
  var labels: [String] = []
  func record(_ label: String) {
    labels.append(label)
  }
}

@MainActor
private final class TabBuildCounter {
  var tabs: [SettingsTab] = []

  func record(_ tab: SettingsTab) {
    tabs.append(tab)
  }
}

@MainActor
private func makeLocalization() -> LocalizationController {
  LocalizationController(
    preference: .english,
    bundle: .main,
    notificationCenter: NotificationCenter(),
    preferredLanguages: { ["en-US"] }
  )
}

@MainActor
private func makeSettingsController(
  scheduler: ManualWindowTransitionScheduler,
  reduceMotion: ReduceMotionObserver,
  localization: LocalizationController = makeLocalization(),
  initialHeight: CGFloat? = 300,
  maximumHeight: @escaping @MainActor () -> CGFloat = { 900 },
  contentBuilder: @escaping @MainActor (SettingsTab) -> AnyView = { _ in
    AnyView(Color.clear.frame(width: 484, height: 300))
  }
) -> SettingsWindowController {
  SettingsWindowController(
    tab: .general,
    localization: localization,
    reduceMotion: reduceMotion,
    scheduler: scheduler,
    contentWidth: 484,
    initialContentHeight: initialHeight,
    maximumWindowHeightProvider: maximumHeight,
    contentBuilder: contentBuilder
  )
}

@Suite("SettingsWindowController shell")
@MainActor
struct SettingsWindowControllerTests {
  @Test("window is fixed-width non-resizable with Zoom disabled and two toolbar tabs")
  func windowShellAndToolbar() throws {
    let scheduler = ManualWindowTransitionScheduler()
    let reduceMotion = ControllableReduceMotion(false)
    let localization = makeLocalization()
    let controller = makeSettingsController(
      scheduler: scheduler, reduceMotion: reduceMotion.makeObserver(), localization: localization)
    let window = try #require(controller.window)

    #expect(!window.styleMask.contains(.resizable))
    #expect(window.standardWindowButton(.zoomButton)?.isEnabled == false)
    #expect(!controller.windowShouldZoom(window, toFrame: window.frame))
    #expect(controller.contentWidth == 484)
    #expect(abs(window.contentRect(forFrameRect: window.frame).width - 484) < 0.5)

    let toolbar = try #require(window.toolbar)
    #expect(toolbar.selectedItemIdentifier == SettingsTab.general.toolbarIdentifier)
    #expect(controller.toolbarSelectableItemIdentifiers(toolbar).count == 2)

    if toolbar.items.isEmpty {
      toolbar.insertItem(withItemIdentifier: SettingsTab.general.toolbarIdentifier, at: 0)
      toolbar.insertItem(withItemIdentifier: SettingsTab.aiExtraction.toolbarIdentifier, at: 1)
    }
    let generalItem = try #require(
      toolbar.items.first { $0.itemIdentifier == SettingsTab.general.toolbarIdentifier })
    let aiItem = try #require(
      toolbar.items.first { $0.itemIdentifier == SettingsTab.aiExtraction.toolbarIdentifier })
    #expect(generalItem.label == "General")
    #expect(aiItem.label == "AI Extraction")
    #expect(generalItem.image != nil)
    #expect(generalItem.action != nil)
    #expect(window.title == "Settings")

    localization.setPreference(.chinese)
    #expect(aiItem.label == "AI 提取")
    #expect(aiItem.toolTip == "AI 提取")
    #expect(generalItem.label == "通用")
    #expect(window.title == "设置")
  }

  @Test("Settings window uses the 260 ms resize duration override")
  func resizeAnimationDuration() throws {
    let scheduler = ManualWindowTransitionScheduler()
    let reduceMotion = ControllableReduceMotion(false)
    let controller = makeSettingsController(
      scheduler: scheduler, reduceMotion: reduceMotion.makeObserver())
    let window = try #require(controller.window as? SettingsWindow)
    #expect(window.resizeAnimationDuration == 0.26)
    #expect(window.animationResizeTime(NSRect(x: 0, y: 0, width: 484, height: 320)) == 0.26)
  }

  @Test("height transition uses the scheduler's configured duration")
  func customTransitionDuration() {
    let scheduler = ManualWindowTransitionScheduler(transitionDuration: 0.4)
    let reduceMotion = ControllableReduceMotion(false)
    let controller = makeSettingsController(
      scheduler: scheduler, reduceMotion: reduceMotion.makeObserver())
    controller.setContentHeight(500, animated: true)
    #expect(scheduler.pending.count == 1)
    #expect(abs((scheduler.pending.first?.delay ?? 0) - 0.4) < 0.001)
    scheduler.completePending()
  }

  @Test("tab switches build each tab content exactly once")
  func contentBuiltOncePerTab() {
    let scheduler = ManualWindowTransitionScheduler()
    let reduceMotion = ControllableReduceMotion(false)
    let counter = TabBuildCounter()
    let controller = SettingsWindowController(
      tab: .general,
      localization: makeLocalization(),
      reduceMotion: reduceMotion.makeObserver(),
      scheduler: scheduler,
      contentWidth: 484,
      initialContentHeight: 300,
      maximumWindowHeightProvider: { 900 },
      contentBuilder: { tab in
        counter.record(tab)
        return AnyView(Color.clear.frame(width: 484, height: 300))
      }
    )
    #expect(counter.tabs == [.general])
    controller.selectTab(.aiExtraction)
    #expect(counter.tabs == [.general, .aiExtraction])
    scheduler.completePending()
  }

  @Test("animated height change suppresses scrollbars until settled")
  func animatedTransitionSuppressesScrollbars() throws {
    let scheduler = ManualWindowTransitionScheduler()
    let reduceMotion = ControllableReduceMotion(false)
    let controller = makeSettingsController(
      scheduler: scheduler, reduceMotion: reduceMotion.makeObserver())
    let window = try #require(controller.window)
    let initialHeight = window.frame.height

    controller.setContentHeight(500, animated: true)
    #expect(controller.desiredContentHeight == 500)
    #expect(controller.isSuppressingScrollbars)
    #expect(!controller.isScrollingEnabled)
    #expect(!controller.requiresScrolling)
    #expect(!controller.scrollView.hasVerticalScroller)
    #expect(!controller.scrollView.allowsScrolling)
    #expect(scheduler.pending.count == 1)
    #expect(abs((scheduler.pending.first?.delay ?? 0) - 0.26) < 0.001)
    #expect(scheduler.frameCalls.last?.animate == true)
    #expect(scheduler.frameCalls.last?.display == true)
    #expect(window.frame.height > initialHeight)

    scheduler.completePending()
    #expect(!controller.isSuppressingScrollbars)
    #expect(!controller.scrollView.hasVerticalScroller)
    #expect(!controller.scrollView.allowsScrolling)
    #expect(!controller.isScrollingEnabled)
    #expect(abs(window.contentRect(forFrameRect: window.frame).height - 500) < 1)
  }

  @Test("height caps to desktop visible frame and enables scrolling only after settle")
  func cappedHeightEnablesScrollingAfterSettle() throws {
    let scheduler = ManualWindowTransitionScheduler()
    let reduceMotion = ControllableReduceMotion(false)
    let controller = makeSettingsController(
      scheduler: scheduler,
      reduceMotion: reduceMotion.makeObserver(),
      maximumHeight: { 500 }
    )
    let window = try #require(controller.window)

    controller.setContentHeight(700, animated: true)
    #expect(controller.requiresScrolling)
    #expect(controller.isSuppressingScrollbars)
    #expect(!controller.scrollView.hasVerticalScroller)
    #expect(!controller.isScrollingEnabled)
    #expect(window.frame.height <= 500.5)
    #expect(scheduler.pending.count == 1)

    scheduler.completePending()
    #expect(!controller.isSuppressingScrollbars)
    #expect(controller.scrollView.hasVerticalScroller)
    #expect(controller.scrollView.allowsScrolling)
    #expect(controller.isScrollingEnabled)

    controller.setContentHeight(200, animated: true)
    #expect(controller.isSuppressingScrollbars)
    #expect(!controller.scrollView.hasVerticalScroller)
    #expect(!controller.scrollView.allowsScrolling)
    scheduler.completePending()
    #expect(!controller.requiresScrolling)
    #expect(!controller.scrollView.hasVerticalScroller)
    #expect(!controller.scrollView.allowsScrolling)
    #expect(!controller.isScrollingEnabled)
  }

  @Test("Reduce Motion applies height changes instantly without animation")
  func reduceMotionIsInstant() throws {
    let scheduler = ManualWindowTransitionScheduler()
    let reduceMotion = ControllableReduceMotion(true)
    let controller = makeSettingsController(
      scheduler: scheduler, reduceMotion: reduceMotion.makeObserver())
    #expect(controller.reduceMotion.reduceMotion)

    controller.setContentHeight(450, animated: true)
    #expect(scheduler.pending.isEmpty)
    #expect(scheduler.frameCalls.last?.animate == false)
    #expect(scheduler.frameCalls.last?.display == true)
    #expect(!controller.isSuppressingScrollbars)
    #expect(!controller.scrollView.allowsScrolling)
  }

  @Test("stale height transitions do not settle newer transitions early")
  func staleTransitionGeneration() {
    let scheduler = ManualWindowTransitionScheduler()
    let reduceMotion = ControllableReduceMotion(false)
    let controller = makeSettingsController(
      scheduler: scheduler, reduceMotion: reduceMotion.makeObserver())

    controller.setContentHeight(400, animated: true)
    controller.setContentHeight(520, animated: true)
    #expect(scheduler.pending.count == 2)
    scheduler.completeNext()
    #expect(controller.isSuppressingScrollbars)
    #expect(!controller.scrollView.hasVerticalScroller)
    scheduler.completeNext()
    #expect(!controller.isSuppressingScrollbars)
  }

  @Test("tab changes and window close broadcast transient cleanup hooks")
  func transientCleanupHooks() throws {
    let scheduler = ManualWindowTransitionScheduler()
    let reduceMotion = ControllableReduceMotion(false)
    let controller = makeSettingsController(
      scheduler: scheduler, reduceMotion: reduceMotion.makeObserver())
    let recorder = HookRecorder()
    let removed = controller.addTransientCleanupHook {
      recorder.record("removed")
    }
    controller.addTransientCleanupHook {
      recorder.record("kept")
    }
    controller.removeTransientCleanupHook(removed)

    controller.selectTab(.aiExtraction)
    #expect(controller.selectedTab == .aiExtraction)
    #expect(recorder.labels == ["kept"])
    #expect(
      controller.window?.toolbar?.selectedItemIdentifier
        == SettingsTab.aiExtraction.toolbarIdentifier)
    scheduler.completePending()

    controller.selectTab(.aiExtraction)
    #expect(recorder.labels == ["kept"])

    recorder.labels.removeAll()
    controller.close()
    #expect(recorder.labels == ["kept"])
  }
}
