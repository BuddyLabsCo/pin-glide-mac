import Foundation
import Testing

@testable import PinGlide

private let savedCustomFixture = CustomModel(
  baseUrl: "https://api.example.com/v1",
  modelName: "qwen-plus",
  reasoningEffort: "low",
  hasSavedKey: true
)

private func testOrigin(_ value: String) -> String? {
  let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
  guard let components = URLComponents(string: trimmed),
    let scheme = components.scheme?.lowercased(),
    let host = components.host?.lowercased(),
    !host.isEmpty,
    components.user == nil,
    components.password == nil
  else { return nil }
  if scheme == "http" {
    guard host == "localhost" || host == "::1" || host.hasPrefix("127.") else { return nil }
  } else if scheme != "https" {
    return nil
  }
  let port = components.port ?? (scheme == "https" ? 443 : 80)
  return "\(scheme)://\(host):\(port)"
}

private func testValidBaseUrl(_ value: String) -> Bool {
  testOrigin(value) != nil
}

private func testSameOrigin(_ left: String, _ right: String) -> Bool {
  guard let leftOrigin = testOrigin(left), let rightOrigin = testOrigin(right) else { return false }
  return leftOrigin == rightOrigin
}

private func testCanReuseKey(_ model: CustomModel, _ address: String) -> Bool {
  model.hasSavedKey && testSameOrigin(model.baseUrl, address)
}

private func testIsConfigured(_ model: CustomModel) -> Bool {
  testValidBaseUrl(model.baseUrl)
    && !model.modelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    && model.hasSavedKey
}

@MainActor
private func makeClient(
  settings: CoreSettingsSnapshot = CoreSettingsSnapshot(
    enabled: false, source: .builtIn, custom: nil)
) -> FakeReceiverCoreClient {
  let client = FakeReceiverCoreClient()
  client.settingsValue = settings
  client.setValidBaseUrl { testValidBaseUrl($0) }
  client.setSameOrigin { testSameOrigin($0, $1) }
  client.setCanReuseKey { testCanReuseKey($0, $1) }
  client.setIsConfigured { testIsConfigured($0) }
  return client
}

private func customSettings(_ custom: CustomModel?) -> CoreSettingsSnapshot {
  CoreSettingsSnapshot(enabled: true, source: .custom, custom: custom)
}

@Suite("AI Extraction settings model")
@MainActor
struct AIExtractionSettingsModelTests {
  @Test("Defaults off, first enable uses Built-in, and re-enable restores saved Custom")
  func enableLifecycle() {
    let client = makeClient()
    let model = AIExtractionSettingsModel(client: client)
    #expect(!model.isEnabled)
    #expect(model.source == .builtIn)
    #expect(model.feedbackKey == "ai.error.details_required")
    #expect(!model.feedbackIsError)

    model.setEnabled(true)
    #expect(model.isEnabled)
    #expect(model.source == .builtIn)
    #expect(client.extractionChanges == [true])

    model.setEnabled(false)
    #expect(!model.isEnabled)
    #expect(client.extractionChanges == [true, false])

    let savedClient = makeClient(
      settings: CoreSettingsSnapshot(
        enabled: false, source: .custom, custom: savedCustomFixture))
    let restored = AIExtractionSettingsModel(client: savedClient)
    #expect(restored.source == .custom)
    restored.setEnabled(true)
    #expect(restored.isEnabled)
    #expect(restored.source == .custom)
    #expect(restored.baseUrlDraft == savedCustomFixture.baseUrl)
    #expect(restored.modelNameDraft == "qwen-plus")
    #expect(restored.reasoningEffortDraft == "low")
    #expect(restored.isReusingSavedKey)
    #expect(restored.showsMaskedKeyPlaceholder)
  }

  @Test("Enable failure reverts the switch with inline save error")
  func enableFailure() {
    let client = makeClient()
    client.setExtractionEnabledError = .io(message: "disk")
    let model = AIExtractionSettingsModel(client: client)

    model.setEnabled(true)
    #expect(!model.isEnabled)
    #expect(model.enabledErrorKey == "ai.error.save_failed")
    #expect(model.toggleControlRevision == 1)
    #expect(client.extractionChanges == [true])
  }

  @Test("Disable failure preserves enabled state, revealed key, and draft")
  func disableFailurePreservesState() {
    let client = makeClient(settings: customSettings(savedCustomFixture))
    client.revealResult = "sk-live"
    let model = AIExtractionSettingsModel(client: client)
    model.toggleKeyReveal()
    #expect(model.isKeyRevealed)
    client.setExtractionEnabledError = .io(message: "disk")

    model.setEnabled(false)
    #expect(model.isEnabled)
    #expect(model.enabledErrorKey == "ai.error.save_failed")
    #expect(model.toggleControlRevision == 1)
    #expect(model.isKeyRevealed)
    #expect(client.extractionChanges == [false])

    client.setExtractionEnabledError = nil
    model.setEnabled(false)
    #expect(!model.isEnabled)
    #expect(model.enabledErrorKey == nil)
    #expect(model.toggleControlRevision == 1)
    #expect(!model.isKeyRevealed)
    #expect(model.showsMaskedKeyPlaceholder)
    #expect(client.extractionChanges == [false, false])
  }

  @Test("Turning AI off persists, re-masks revealed keys, and discards drafts")
  func disableRemasksAndDiscards() {
    let client = makeClient(settings: customSettings(savedCustomFixture))
    client.revealResult = "sk-live"
    client.saveCustomModelError = .io(message: "disk")
    let model = AIExtractionSettingsModel(client: client)
    model.toggleKeyReveal()
    #expect(model.isKeyRevealed)
    model.updateModelName("qwen-unsaved")
    #expect(model.modelNameDraft == "qwen-unsaved")
    #expect(model.feedbackKey == "ai.error.save_failed")

    model.setEnabled(false)
    #expect(!model.isEnabled)
    #expect(client.extractionChanges == [false])
    #expect(!model.isKeyRevealed)
    #expect(model.apiKeyDraft.isEmpty)
    #expect(model.showsMaskedKeyPlaceholder)
    #expect(model.modelNameDraft == "qwen-plus")
    #expect(model.feedbackKey == nil)
  }

  @Test("Model source persists via Core and switching discards drafts to the saved snapshot")
  func sourcePersistenceAndDiscard() {
    let client = makeClient(settings: customSettings(savedCustomFixture))
    let model = AIExtractionSettingsModel(client: client)
    model.updateModelName("")
    #expect(model.modelNameDraft.isEmpty)
    #expect(model.feedbackKey == "ai.error.model_required")

    model.setSource(.builtIn)
    #expect(model.source == .builtIn)
    #expect(client.modelSources == [.builtIn])
    #expect(model.modelNameDraft == "qwen-plus")
    #expect(model.feedbackKey == nil)
    #expect(model.showsMaskedKeyPlaceholder)

    model.setSource(.custom)
    #expect(model.source == .custom)
    #expect(client.modelSources == [.builtIn, .custom])
    #expect(model.baseUrlDraft == savedCustomFixture.baseUrl)
    #expect(model.showsMaskedKeyPlaceholder)
  }

  @Test("Model source failure reverts selection with inline save error")
  func sourceFailure() {
    let client = makeClient(
      settings: CoreSettingsSnapshot(enabled: true, source: .builtIn, custom: nil))
    client.setModelSourceError = .io(message: "disk")
    let model = AIExtractionSettingsModel(client: client)

    model.setSource(.custom)
    #expect(model.source == .builtIn)
    #expect(model.sourceErrorKey == "ai.error.save_failed")
    #expect(model.sourceControlRevision == 1)
    #expect(client.modelSources == [.custom])
  }

  @Test("Custom validation renders exact missing, URL, model, and key feedback")
  func validationFeedback() {
    let client = makeClient(settings: customSettings(nil))
    let model = AIExtractionSettingsModel(client: client)
    #expect(model.feedbackKey == "ai.error.details_required")
    #expect(!model.feedbackIsError)

    model.updateBaseUrl("http://api.example.com/v1")
    #expect(model.feedbackKey == "ai.error.https_required")
    #expect(model.feedbackIsError)
    #expect(model.isBaseUrlInvalid)

    model.updateBaseUrl("https://api.example.com/v1")
    #expect(model.feedbackKey == "ai.error.details_required")
    #expect(!model.feedbackIsError)

    model.updateModelName("qwen-plus")
    model.updateModelName("")
    #expect(model.feedbackKey == "ai.error.model_required")
    #expect(model.feedbackIsError)
    #expect(model.isModelNameInvalid)

    model.updateModelName("qwen-plus")
    model.setApiKeyFocused(true)
    model.updateApiKey("sk-test")
    #expect(client.savedCustomModels.count == 1)
    model.updateApiKey("")
    #expect(model.feedbackKey == "ai.error.key_required")
    #expect(model.feedbackIsError)
    #expect(model.isApiKeyInvalid)
  }

  @Test("Loopback HTTP is accepted and complete edits save immediately")
  func loopbackHttpSaves() {
    let client = makeClient(settings: customSettings(nil))
    let model = AIExtractionSettingsModel(client: client)
    model.updateBaseUrl("http://127.0.0.1:8080/v1")
    model.updateModelName("qwen-plus")
    model.updateReasoningEffort("low")
    model.updateApiKey("sk-test")

    let expected = FakeReceiverCoreClient.SavedCustomModel(
      baseUrl: "http://127.0.0.1:8080/v1", modelName: "qwen-plus", effort: "low", newKey: "sk-test")
    #expect(client.savedCustomModels == [expected])
    #expect(model.feedbackKey == nil)
    #expect(model.isReusingSavedKey)
    #expect(model.showsMaskedKeyPlaceholder)
    #expect(
      model.savedCustom
        == CustomModel(
          baseUrl: "http://127.0.0.1:8080/v1",
          modelName: "qwen-plus",
          reasoningEffort: "low",
          hasSavedKey: true
        ))
  }

  @Test("Complete saved edits reuse the origin key with nil newKey and skip unchanged writes")
  func reuseKeyAndUnchanged() {
    let client = makeClient(settings: customSettings(savedCustomFixture))
    let model = AIExtractionSettingsModel(client: client)

    model.updateReasoningEffort("high")
    #expect(client.savedCustomModels.count == 1)
    #expect(client.savedCustomModels[0].newKey == nil)
    #expect(client.savedCustomModels[0].effort == "high")
    #expect(model.reasoningEffortDraft == "high")
    #expect(model.isReusingSavedKey)

    model.updateModelName("qwen-max")
    #expect(client.savedCustomModels.count == 2)
    #expect(client.savedCustomModels[1].newKey == nil)
    #expect(client.savedCustomModels[1].modelName == "qwen-max")
    #expect(model.showsMaskedKeyPlaceholder)

    model.updateModelName("qwen-max")
    model.updateBaseUrl("https://api.example.com/v1 ")
    #expect(client.savedCustomModels.count == 2)
    #expect(model.feedbackKey == nil)
  }
}

@Suite("AI Extraction key and cleanup")
@MainActor
struct AIExtractionKeySettingsTests {
  @Test("Origin edits clear reuse and reveal, then require a new key or restore same-origin reuse")
  func originBoundKeyRules() {
    let client = makeClient(settings: customSettings(savedCustomFixture))
    client.revealResult = "sk-live"
    let model = AIExtractionSettingsModel(client: client)

    model.toggleKeyReveal()
    #expect(model.isKeyRevealed)
    #expect(client.revealedKeys == ["https://api.example.com/v1"])
    model.toggleKeyReveal()
    #expect(!model.isKeyRevealed)
    #expect(model.apiKeyDraft.isEmpty)
    #expect(model.showsMaskedKeyPlaceholder)
    #expect(client.revealedKeys.count == 1)

    model.toggleKeyReveal()
    model.updateBaseUrl("https://other.example.com/v1")
    #expect(!model.isReusingSavedKey)
    #expect(!model.isKeyRevealed)
    #expect(model.apiKeyDraft.isEmpty)
    #expect(model.isApiKeyInvalid)
    #expect(model.feedbackKey == "ai.error.key_required")
    #expect(client.savedCustomModels.isEmpty)

    model.updateBaseUrl("https://api.example.com/v1")
    #expect(model.isReusingSavedKey)
    #expect(model.feedbackKey == nil)
    #expect(model.showsMaskedKeyPlaceholder)
    #expect(client.savedCustomModels.isEmpty)

    model.updateBaseUrl("https://other.example.com/v1")
    model.updateApiKey("sk-new")
    #expect(client.savedCustomModels.count == 1)
    #expect(client.savedCustomModels[0].newKey == "sk-new")
    #expect(client.savedCustomModels[0].baseUrl == "https://other.example.com/v1")
    #expect(model.isReusingSavedKey)
    #expect(model.showsMaskedKeyPlaceholder)
  }

  @Test("Reveal failure survives same-origin validation edits and clears on origin change")
  func revealFailure() {
    let client = makeClient(settings: customSettings(savedCustomFixture))
    client.revealError = .io(message: "keychain")
    let model = AIExtractionSettingsModel(client: client)

    model.toggleKeyReveal()
    #expect(!model.isKeyRevealed)
    #expect(model.keyReadErrorKey == "ai.error.key_read_failed")

    model.updateModelName("")
    #expect(model.feedbackKey == "ai.error.model_required")
    #expect(model.keyReadErrorKey == "ai.error.key_read_failed")

    model.updateModelName("qwen-plus")
    model.updateBaseUrl("http://api.example.com/v1")
    #expect(model.feedbackKey == "ai.error.https_required")
    #expect(model.keyReadErrorKey == nil)
  }

  @Test("Save failure keeps drafts and retrying succeeds")
  func saveFailureKeepsDraft() {
    let client = makeClient(settings: customSettings(savedCustomFixture))
    client.saveCustomModelError = .io(message: "disk")
    let model = AIExtractionSettingsModel(client: client)

    model.updateModelName("qwen-max")
    #expect(model.modelNameDraft == "qwen-max")
    #expect(model.savedCustom == savedCustomFixture)
    #expect(model.feedbackKey == "ai.error.save_failed")
    #expect(model.feedbackIsError)

    client.saveCustomModelError = nil
    model.updateModelName("qwen-max2")
    #expect(model.feedbackKey == nil)
    #expect(model.savedCustom?.modelName == "qwen-max2")
  }

  @Test("Key text stays while focused after save and clears to masked placeholder on blur")
  func keyFocusRetention() {
    let client = makeClient(settings: customSettings(savedCustomFixture))
    let model = AIExtractionSettingsModel(client: client)
    model.setApiKeyFocused(true)

    model.updateApiKey("sk-new")
    #expect(client.savedCustomModels.count == 1)
    #expect(model.apiKeyDraft == "sk-new")
    #expect(model.isReusingSavedKey)
    #expect(!model.isKeyRevealed)

    model.updateApiKey("sk-newer")
    #expect(client.savedCustomModels.count == 2)
    #expect(client.savedCustomModels[1].newKey == "sk-newer")
    #expect(model.apiKeyDraft == "sk-newer")

    model.setApiKeyFocused(false)
    #expect(model.apiKeyDraft.isEmpty)
    #expect(model.showsMaskedKeyPlaceholder)
  }

  @Test("Editing a revealed API key while focused keeps it revealed until blur")
  func revealedKeyEditingWhileFocused() {
    let client = makeClient(settings: customSettings(savedCustomFixture))
    client.revealResult = "sk-live"
    let model = AIExtractionSettingsModel(client: client)
    model.setApiKeyFocused(true)
    model.toggleKeyReveal()
    #expect(model.isKeyRevealed)
    #expect(model.apiKeyDraft == "sk-live")

    model.updateApiKey("sk-live-x")
    #expect(model.isKeyRevealed)
    #expect(model.apiKeyDraft == "sk-live-x")
    #expect(model.isReusingSavedKey)
    #expect(client.savedCustomModels.last?.newKey == "sk-live-x")

    model.updateApiKey("sk-live-xy")
    #expect(model.isKeyRevealed)
    #expect(model.apiKeyDraft == "sk-live-xy")
    #expect(client.savedCustomModels.count == 2)
    #expect(client.savedCustomModels.last?.newKey == "sk-live-xy")

    model.setApiKeyFocused(false)
    #expect(!model.isKeyRevealed)
    #expect(model.apiKeyDraft.isEmpty)
    #expect(model.showsMaskedKeyPlaceholder)
  }

  @Test("Departure cleanup restores the last saved snapshot and clears transient errors")
  func departureCleanup() {
    let client = makeClient(settings: customSettings(savedCustomFixture))
    client.revealResult = "sk-live"
    let model = AIExtractionSettingsModel(client: client)
    model.toggleKeyReveal()
    model.updateBaseUrl("https://other.example.com/v1")
    model.updateModelName("")
    #expect(model.feedbackKey != nil)

    model.handleDepartureCleanup()
    #expect(model.baseUrlDraft == savedCustomFixture.baseUrl)
    #expect(model.modelNameDraft == "qwen-plus")
    #expect(model.reasoningEffortDraft == "low")
    #expect(model.showsMaskedKeyPlaceholder)
    #expect(!model.isKeyRevealed)
    #expect(model.feedbackKey == nil)
    #expect(model.keyReadErrorKey == nil)
    #expect(!model.isBaseUrlInvalid)
    #expect(!model.isModelNameInvalid)
    #expect(!model.isApiKeyInvalid)

    let emptyClient = makeClient(settings: customSettings(nil))
    let emptyModel = AIExtractionSettingsModel(client: emptyClient)
    emptyModel.updateBaseUrl("https://api.example.com/v1")
    emptyModel.updateModelName("qwen-plus")
    emptyModel.handleDepartureCleanup()
    #expect(emptyModel.baseUrlDraft.isEmpty)
    #expect(emptyModel.modelNameDraft.isEmpty)
    #expect(emptyModel.apiKeyDraft.isEmpty)
    #expect(!emptyModel.isReusingSavedKey)
    #expect(emptyModel.feedbackKey == "ai.error.details_required")
    #expect(!emptyModel.feedbackIsError)
  }
}
