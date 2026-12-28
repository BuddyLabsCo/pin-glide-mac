import Foundation
import Testing

@testable import PinGlide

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

  @Test("Focused Show on a saved masked key survives the field swap focus drop")
  func focusedShowOnSavedMaskedKey() {
    let client = makeClient(settings: customSettings(savedCustomFixture))
    client.revealResult = "sk-live"
    let model = AIExtractionSettingsModel(client: client)
    model.setApiKeyFocused(true)
    model.toggleKeyReveal()
    #expect(client.revealedKeys == ["https://api.example.com/v1"])
    #expect(model.isKeyRevealed)
    #expect(model.apiKeyDraft == "sk-live")

    model.setApiKeyFocused(false)
    #expect(model.isKeyRevealed)
    #expect(model.apiKeyDraft == "sk-live")

    model.setApiKeyFocused(true)
    model.setApiKeyFocused(false)
    #expect(model.isKeyRevealed)
    #expect(model.apiKeyDraft == "sk-live")

    model.toggleKeyReveal()
    #expect(!model.isKeyRevealed)
    #expect(model.apiKeyDraft.isEmpty)
    #expect(model.showsMaskedKeyPlaceholder)
  }

  @Test("Focused Show after a concealed key auto-save keeps the typed key")
  func focusedShowAfterConcealedKeyAutoSave() {
    let client = makeClient(settings: customSettings(savedCustomFixture))
    let model = AIExtractionSettingsModel(client: client)
    model.setApiKeyFocused(true)
    model.updateApiKey("sk-typed")
    #expect(client.savedCustomModels.count == 1)
    #expect(!model.isKeyRevealed)
    #expect(model.apiKeyDraft == "sk-typed")
    #expect(model.isReusingSavedKey)

    model.toggleKeyReveal()
    #expect(model.isKeyRevealed)
    #expect(model.apiKeyDraft == "sk-typed")

    model.setApiKeyFocused(false)
    #expect(model.isKeyRevealed)
    #expect(model.apiKeyDraft == "sk-typed")

    model.toggleKeyReveal()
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
