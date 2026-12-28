import AppKit
import Foundation
import Testing

@testable import PinGlide

private let windowSavedModel = CustomModel(
  baseUrl: "https://api.example.com/v1",
  modelName: "qwen-plus",
  reasoningEffort: "low",
  hasSavedKey: true
)

@MainActor
private func makeWindowLocalization() -> LocalizationController {
  LocalizationController(
    preference: .english,
    bundle: .main,
    notificationCenter: NotificationCenter(),
    preferredLanguages: { ["en-US"] }
  )
}

@MainActor
private func makeAIClient() -> FakeReceiverCoreClient {
  let client = FakeReceiverCoreClient()
  client.settingsValue = CoreSettingsSnapshot(
    enabled: true, source: .custom, custom: windowSavedModel)
  client.setCanReuseKey { model, address in model.hasSavedKey && model.baseUrl == address }
  return client
}

@MainActor
private func waitUntil(
  timeout: TimeInterval = 2.0, _ condition: () -> Bool
) async throws {
  let deadline = Date().addingTimeInterval(timeout)
  while !condition() {
    if Date() >= deadline {
      Issue.record("timed out waiting for condition")
      return
    }
    try await Task.sleep(for: .milliseconds(10))
  }
}

@Suite("AI Extraction settings window integration")
@MainActor
struct AIExtractionSettingsWindowTests {
  @Test("Departure cleanup fires when switching away from AI and on close but not resign key")
  func departureCleanupWiring() {
    let client = makeAIClient()
    client.revealResult = "sk-live"
    client.saveCustomModelError = .io(message: "disk")
    let model = AIExtractionSettingsModel(client: client)
    let controller = SettingsWindowController(
      tab: .aiExtraction,
      localization: makeWindowLocalization(),
      reduceMotion: ControllableReduceMotion(false).makeObserver(),
      scheduler: ManualWindowTransitionScheduler(),
      aiExtractionSettings: model
    )
    defer { controller.close() }

    model.toggleKeyReveal()
    model.updateModelName("qwen-draft")
    #expect(model.isKeyRevealed)
    #expect(model.modelNameDraft == "qwen-draft")
    #expect(model.feedbackKey == "ai.error.save_failed")

    controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
    #expect(model.isKeyRevealed)
    #expect(model.modelNameDraft == "qwen-draft")
    #expect(model.feedbackKey == "ai.error.save_failed")

    controller.selectTab(.general)
    #expect(controller.selectedTab == .general)
    #expect(!model.isKeyRevealed)
    #expect(model.apiKeyDraft.isEmpty)
    #expect(model.modelNameDraft == "qwen-plus")
    #expect(model.feedbackKey == nil)
    #expect(model.showsMaskedKeyPlaceholder)

    controller.selectTab(.aiExtraction)
    model.toggleKeyReveal()
    #expect(model.isKeyRevealed)
    controller.close()
    #expect(!model.isKeyRevealed)
    #expect(model.apiKeyDraft.isEmpty)
    #expect(model.showsMaskedKeyPlaceholder)
  }

  @Test("Runtime teardown discards revealed API keys and drafts")
  func terminateCleansUpAIModel() throws {
    let harness = try RuntimeHarness(launchMode: .explicit, status: .registered)
    defer { harness.cleanup() }
    harness.client.settingsValue = CoreSettingsSnapshot(
      enabled: true, source: .custom, custom: windowSavedModel)
    harness.client.setCanReuseKey { model, address in
      model.hasSavedKey && model.baseUrl == address
    }
    harness.client.revealResult = "sk-live"
    let runtime = harness.start()
    let model = try #require(runtime.coordinator.aiExtractionSettings)
    model.toggleKeyReveal()
    #expect(model.isKeyRevealed)

    runtime.terminate()
    #expect(!model.isKeyRevealed)
    #expect(model.apiKeyDraft.isEmpty)
    #expect(model.showsMaskedKeyPlaceholder)
  }

  @Test("AI tab height transitions across A, B, and C suppress scrollbars until settled")
  func heightTransitionsSuppressScrollbars() async throws {
    let model = AIExtractionSettingsModel(client: FakeReceiverCoreClient())
    let scheduler = ManualWindowTransitionScheduler()
    let controller = SettingsWindowController(
      tab: .aiExtraction,
      localization: makeWindowLocalization(),
      reduceMotion: ControllableReduceMotion(false).makeObserver(),
      scheduler: scheduler,
      aiExtractionSettings: model
    )
    defer { controller.close() }
    controller.show()
    await Task.yield()
    scheduler.completePending()
    let heightA = controller.desiredContentHeight
    #expect(heightA > 0)
    #expect(!controller.isSuppressingScrollbars)

    let callsBeforeB = scheduler.frameCalls.count
    model.setEnabled(true)
    try await waitUntil { controller.desiredContentHeight > heightA }
    let heightB = controller.desiredContentHeight
    #expect(heightB > heightA)
    #expect(controller.isSuppressingScrollbars)
    #expect(!controller.scrollView.hasVerticalScroller)
    #expect(!controller.isScrollingEnabled)
    #expect(scheduler.pending.count == 1)
    #expect(scheduler.frameCalls.count > callsBeforeB)
    #expect(scheduler.frameCalls.last?.animate == true)
    scheduler.completePending()
    #expect(!controller.isSuppressingScrollbars)

    let callsBeforeC = scheduler.frameCalls.count
    model.setSource(.custom)
    try await waitUntil { controller.desiredContentHeight > heightB }
    let heightC = controller.desiredContentHeight
    #expect(heightC > heightB)
    #expect(controller.isSuppressingScrollbars)
    #expect(!controller.scrollView.hasVerticalScroller)
    #expect(!controller.isScrollingEnabled)
    #expect(scheduler.pending.count == 1)
    #expect(scheduler.frameCalls.count > callsBeforeC)
    #expect(scheduler.frameCalls.last?.animate == true)
    scheduler.completePending()
    #expect(!controller.isSuppressingScrollbars)

    model.setSource(.builtIn)
    try await waitUntil { controller.desiredContentHeight == heightB }
    #expect(controller.isSuppressingScrollbars)
    #expect(scheduler.pending.count == 1)
    scheduler.completePending()

    model.setEnabled(false)
    try await waitUntil { controller.desiredContentHeight == heightA }
    #expect(controller.isSuppressingScrollbars)
    #expect(scheduler.pending.count == 1)
    scheduler.completePending()
    #expect(!controller.isSuppressingScrollbars)
  }

  @Test("Reduce Motion collapses AI tab height changes to instant updates")
  func reduceMotionIsInstant() async throws {
    let model = AIExtractionSettingsModel(client: FakeReceiverCoreClient())
    let scheduler = ManualWindowTransitionScheduler()
    let controller = SettingsWindowController(
      tab: .aiExtraction,
      localization: makeWindowLocalization(),
      reduceMotion: ControllableReduceMotion(true).makeObserver(),
      scheduler: scheduler,
      aiExtractionSettings: model
    )
    defer { controller.close() }
    controller.show()
    await Task.yield()
    scheduler.completePending()
    let heightA = controller.desiredContentHeight

    let callsBeforeB = scheduler.frameCalls.count
    model.setEnabled(true)
    try await waitUntil { controller.desiredContentHeight > heightA }
    let heightB = controller.desiredContentHeight
    #expect(heightB > heightA)
    #expect(scheduler.pending.isEmpty)
    #expect(scheduler.frameCalls.count > callsBeforeB)
    #expect(scheduler.frameCalls.last?.animate == false)
    #expect(!controller.isSuppressingScrollbars)

    let callsBeforeC = scheduler.frameCalls.count
    model.setSource(.custom)
    try await waitUntil { controller.desiredContentHeight > heightB }
    #expect(controller.desiredContentHeight > heightB)
    #expect(scheduler.pending.isEmpty)
    #expect(scheduler.frameCalls.count > callsBeforeC)
    #expect(scheduler.frameCalls.last?.animate == false)
    #expect(!controller.isSuppressingScrollbars)
  }

  @Test("Closing Settings applies cleanup height changes without animation")
  func closeHeightUpdateIsNotAnimated() async throws {
    let client = makeAIClient()
    client.revealError = .io(message: "keychain")
    let model = AIExtractionSettingsModel(client: client)
    model.toggleKeyReveal()
    #expect(model.keyReadErrorKey == "ai.error.key_read_failed")
    let scheduler = ManualWindowTransitionScheduler()
    let controller = SettingsWindowController(
      tab: .aiExtraction,
      localization: makeWindowLocalization(),
      reduceMotion: ControllableReduceMotion(false).makeObserver(),
      scheduler: scheduler,
      aiExtractionSettings: model
    )
    defer { controller.close() }
    controller.show()
    await Task.yield()
    scheduler.completePending()
    let heightWithError = controller.desiredContentHeight
    let callsBeforeClose = scheduler.frameCalls.count

    controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
    try await waitUntil { controller.desiredContentHeight < heightWithError }
    #expect(controller.desiredContentHeight < heightWithError)
    #expect(model.keyReadErrorKey == nil)
    #expect(scheduler.pending.isEmpty)
    #expect(scheduler.frameCalls.count > callsBeforeClose)
    #expect(scheduler.frameCalls.last?.animate == false)
    #expect(!controller.isSuppressingScrollbars)
  }
}
