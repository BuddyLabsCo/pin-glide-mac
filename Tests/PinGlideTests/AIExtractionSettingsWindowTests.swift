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
private func settleUI() async throws {
  try await Task.sleep(for: .milliseconds(300))
}

@Suite("AI Extraction settings window integration")
@MainActor
struct AIExtractionSettingsWindowTests {
  @Test("Departure cleanup fires on tab switch and close but not on resign key")
  func departureCleanupWiring() {
    let client = makeAIClient()
    client.revealResult = "sk-live"
    client.saveCustomModelError = .io(message: "disk")
    let model = AIExtractionSettingsModel(client: client)
    let controller = SettingsWindowController(
      tab: .general,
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

    controller.selectTab(.aiExtraction)
    #expect(!model.isKeyRevealed)
    #expect(model.apiKeyDraft.isEmpty)
    #expect(model.modelNameDraft == "qwen-plus")
    #expect(model.feedbackKey == nil)
    #expect(model.showsMaskedKeyPlaceholder)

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
    let client = FakeReceiverCoreClient()
    client.setValidBaseUrl { _ in true }
    client.setSameOrigin { _, _ in true }
    let model = AIExtractionSettingsModel(client: client)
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
    try await settleUI()
    scheduler.completePending()
    let heightA = controller.desiredContentHeight
    #expect(heightA > 0)
    #expect(!controller.isSuppressingScrollbars)

    model.setEnabled(true)
    try await settleUI()
    let heightB = controller.desiredContentHeight
    #expect(heightB > heightA)
    #expect(controller.isSuppressingScrollbars)
    #expect(!controller.scrollView.hasVerticalScroller)
    #expect(!controller.isScrollingEnabled)
    #expect(scheduler.pending.count == 1)
    #expect(scheduler.frameCalls.last?.animate == true)
    scheduler.completePending()
    #expect(!controller.isSuppressingScrollbars)

    model.setSource(.custom)
    try await settleUI()
    let heightC = controller.desiredContentHeight
    #expect(heightC > heightB)
    #expect(controller.isSuppressingScrollbars)
    #expect(!controller.scrollView.hasVerticalScroller)
    #expect(!controller.isScrollingEnabled)
    #expect(scheduler.pending.count == 1)
    #expect(scheduler.frameCalls.last?.animate == true)
    scheduler.completePending()
    #expect(!controller.isSuppressingScrollbars)

    model.setSource(.builtIn)
    try await settleUI()
    #expect(controller.desiredContentHeight == heightB)
    #expect(controller.isSuppressingScrollbars)
    scheduler.completePending()
    model.setEnabled(false)
    try await settleUI()
    #expect(controller.desiredContentHeight == heightA)
    #expect(controller.isSuppressingScrollbars)
    scheduler.completePending()
  }

  @Test("Reduce Motion collapses AI tab height changes to instant updates")
  func reduceMotionIsInstant() async throws {
    let client = FakeReceiverCoreClient()
    client.setValidBaseUrl { _ in true }
    client.setSameOrigin { _, _ in true }
    let model = AIExtractionSettingsModel(client: client)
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
    try await settleUI()
    scheduler.completePending()
    let heightA = controller.desiredContentHeight

    model.setEnabled(true)
    try await settleUI()
    #expect(controller.desiredContentHeight > heightA)
    #expect(scheduler.pending.isEmpty)
    #expect(scheduler.frameCalls.last?.animate == false)
    #expect(!controller.isSuppressingScrollbars)

    model.setSource(.custom)
    try await settleUI()
    #expect(scheduler.pending.isEmpty)
    #expect(scheduler.frameCalls.last?.animate == false)
    #expect(!controller.isSuppressingScrollbars)
  }
}
