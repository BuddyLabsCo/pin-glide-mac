import Foundation
import PinGlide
import Testing

@Suite("AI Extraction model real Core smoke")
struct AIExtractionModelFFISmokeTests {
  @MainActor
  @Test("AI Extraction model applies real Core origin, key reuse, reveal, and effort rules")
  func aiExtractionModelRealCoreParity() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("pinglide-ai-model-core-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let client = try PinGlide.LiveReceiverCoreClient(
      storageDirectory: directory,
      secretProtector: PinGlide.InMemorySecretProtector(),
      serviceOrigin: nil
    )
    defer { client.stop() }
    let model = PinGlide.AIExtractionSettingsModel(client: client)
    #expect(!model.isEnabled)
    #expect(model.source == .builtIn)

    model.setEnabled(true)
    model.setSource(.custom)
    #expect(model.isEnabled)
    #expect(model.source == .custom)

    model.updateBaseUrl("http://models.example.com/v1")
    model.updateModelName("smoke-model")
    model.updateApiKey("sk-smoke-key")
    #expect(model.feedbackKey == "ai.error.https_required")
    #expect(model.isBaseUrlInvalid)
    #expect(client.settings().custom == nil)

    model.updateBaseUrl("http://localhost:8080/v1")
    #expect(model.feedbackKey == nil)
    #expect(model.savedCustom?.baseUrl == "http://localhost:8080/v1")
    #expect(client.settings().custom?.reasoningEffort == nil)

    model.updateReasoningEffort("low")
    #expect(model.savedCustom?.reasoningEffort == "low")
    model.updateReasoningEffort("")
    #expect(model.savedCustom?.reasoningEffort == nil)

    model.toggleKeyReveal()
    #expect(model.isKeyRevealed)
    #expect(model.apiKeyDraft == "sk-smoke-key")
    model.toggleKeyReveal()
    #expect(!model.isKeyRevealed)
    #expect(model.showsMaskedKeyPlaceholder)

    model.updateBaseUrl("http://127.0.0.1:8080/v1")
    #expect(!model.isBaseUrlInvalid)
    #expect(model.feedbackKey == "ai.error.key_required")
    model.updateBaseUrl("http://[::1]:8080/v1")
    #expect(!model.isBaseUrlInvalid)
    #expect(model.feedbackKey == "ai.error.key_required")
    model.updateBaseUrl("http://localhost:8080/v2")
    #expect(model.feedbackKey == nil)
    #expect(model.isReusingSavedKey)
    #expect(model.savedCustom?.baseUrl == "http://localhost:8080/v2")

    model.updateBaseUrl("https://models.example.com/v1")
    #expect(model.feedbackKey == "ai.error.key_required")
    model.updateApiKey("sk-https-key")
    #expect(model.savedCustom?.baseUrl == "https://models.example.com/v1")
    model.updateBaseUrl("https://models.example.com:443/v2")
    #expect(model.feedbackKey == nil)
    #expect(model.isReusingSavedKey)
    #expect(model.savedCustom?.baseUrl == "https://models.example.com:443/v2")
    model.updateBaseUrl("https://models.example.com:8443/v2")
    #expect(model.feedbackKey == "ai.error.key_required")
    #expect(!model.isReusingSavedKey)
  }
}
