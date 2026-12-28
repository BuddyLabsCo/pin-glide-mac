import Foundation
import Observation

/// State and persistence orchestration for the Settings AI Extraction tab.
@MainActor
@Observable
public final class AIExtractionSettingsModel {
  public private(set) var isEnabled: Bool
  public private(set) var source: ModelSource
  public private(set) var savedCustom: CustomModel?
  public private(set) var baseUrlDraft: String
  public private(set) var modelNameDraft: String
  public private(set) var reasoningEffortDraft: String
  public private(set) var apiKeyDraft: String
  public private(set) var isReusingSavedKey: Bool
  public private(set) var isKeyRevealed: Bool
  public private(set) var isBaseUrlInvalid: Bool
  public private(set) var isModelNameInvalid: Bool
  public private(set) var isApiKeyInvalid: Bool
  public var feedbackKey: String?
  public var feedbackIsError: Bool
  public var keyReadErrorKey: String?
  public var enabledErrorKey: String?
  public var sourceErrorKey: String?
  public private(set) var toggleControlRevision = 0
  public private(set) var sourceControlRevision = 0

  @ObservationIgnored private let client: any ReceiverCoreClient
  @ObservationIgnored private var savedAddress = ""
  @ObservationIgnored private var touchedBaseUrl = false
  @ObservationIgnored private var touchedModelName = false
  @ObservationIgnored private var touchedApiKey = false
  @ObservationIgnored private var isApiKeyFocused = false
  @ObservationIgnored private var remaskKeyOnBlur = false

  public init(client: any ReceiverCoreClient) {
    self.client = client
    let snapshot = client.settings()
    isEnabled = snapshot.enabled
    source = snapshot.source
    savedCustom = snapshot.custom
    baseUrlDraft = ""
    modelNameDraft = ""
    reasoningEffortDraft = ""
    apiKeyDraft = ""
    isReusingSavedKey = false
    isKeyRevealed = false
    isBaseUrlInvalid = false
    isModelNameInvalid = false
    isApiKeyInvalid = false
    feedbackKey = nil
    feedbackIsError = false
    keyReadErrorKey = nil
    enabledErrorKey = nil
    sourceErrorKey = nil
    resetDraftFromSnapshot(clearControlErrors: true)
  }

  public var showsMaskedKeyPlaceholder: Bool {
    isReusingSavedKey && !isKeyRevealed && apiKeyDraft.isEmpty
  }

  public var isConfigured: Bool {
    savedCustom.map { client.customModelIsConfigured(model: $0) } ?? false
  }

  public func setEnabled(_ enabled: Bool) {
    guard enabled != isEnabled else { return }
    do {
      try client.setExtractionEnabled(enabled: enabled)
    } catch {
      enabledErrorKey = "ai.error.save_failed"
      toggleControlRevision += 1
      return
    }
    applySnapshotFromCore()
    resetDraftFromSnapshot(clearControlErrors: true)
  }

  public func setSource(_ newSource: ModelSource) {
    guard isEnabled, newSource != source else { return }
    do {
      try client.setModelSource(source: newSource)
    } catch {
      sourceErrorKey = "ai.error.save_failed"
      sourceControlRevision += 1
      return
    }
    applySnapshotFromCore()
    resetDraftFromSnapshot(clearControlErrors: true)
  }

  public func updateBaseUrl(_ value: String) {
    guard value != baseUrlDraft else { return }
    baseUrlDraft = value
    applyEdit(.baseUrl)
  }

  public func updateModelName(_ value: String) {
    guard value != modelNameDraft else { return }
    modelNameDraft = value
    applyEdit(.modelName)
  }

  public func updateReasoningEffort(_ value: String) {
    guard value != reasoningEffortDraft else { return }
    reasoningEffortDraft = value
    applyEdit(.effort)
  }

  public func updateApiKey(_ value: String) {
    guard value != apiKeyDraft else { return }
    apiKeyDraft = value
    applyEdit(.apiKey)
  }

  public func setApiKeyFocused(_ focused: Bool) {
    isApiKeyFocused = focused
    guard !focused else { return }
    if remaskKeyOnBlur {
      remaskKeyOnBlur = false
      isKeyRevealed = false
      if isReusingSavedKey {
        apiKeyDraft = ""
      }
    } else if isReusingSavedKey && !isKeyRevealed && !apiKeyDraft.isEmpty {
      apiKeyDraft = ""
    }
  }

  public func toggleKeyReveal() {
    guard isEnabled, source == .custom else { return }
    remaskKeyOnBlur = false
    if isKeyRevealed {
      isKeyRevealed = false
      if isReusingSavedKey {
        apiKeyDraft = ""
      }
      return
    }
    if isReusingSavedKey && apiKeyDraft.isEmpty {
      do {
        apiKeyDraft = try client.revealCustomKey(baseUrl: baseUrlDraft)
      } catch {
        keyReadErrorKey = "ai.error.key_read_failed"
        return
      }
    }
    keyReadErrorKey = nil
    isKeyRevealed = true
  }

  /// Restores the last saved Core snapshot and discards any draft or revealed key.
  public func handleDepartureCleanup() {
    applySnapshotFromCore()
    resetDraftFromSnapshot(clearControlErrors: true)
  }
}

private enum AIEditField {
  case baseUrl
  case modelName
  case apiKey
  case effort
}

extension AIExtractionSettingsModel {
  private func applySnapshotFromCore() {
    let snapshot = client.settings()
    isEnabled = snapshot.enabled
    source = snapshot.source
    savedCustom = snapshot.custom
  }

  private func resetDraftFromSnapshot(clearControlErrors: Bool) {
    if clearControlErrors {
      enabledErrorKey = nil
      sourceErrorKey = nil
    }
    baseUrlDraft = savedCustom?.baseUrl ?? ""
    modelNameDraft = savedCustom?.modelName ?? ""
    reasoningEffortDraft = savedCustom?.reasoningEffort ?? ""
    savedAddress = baseUrlDraft
    touchedBaseUrl = false
    touchedModelName = false
    touchedApiKey = false
    apiKeyDraft = ""
    isKeyRevealed = false
    isApiKeyFocused = false
    remaskKeyOnBlur = false
    keyReadErrorKey = nil
    isBaseUrlInvalid = false
    isModelNameInvalid = false
    isApiKeyInvalid = false
    isReusingSavedKey =
      savedCustom.map { client.customModelCanReuseKey(model: $0, address: baseUrlDraft) } ?? false
    feedbackKey = isConfigured ? nil : "ai.error.details_required"
    feedbackIsError = false
  }

  private func applyEdit(_ field: AIEditField) {
    let saved = savedCustom
    switch field {
    case .baseUrl:
      touchedBaseUrl = true
      let sameOrigin = client.customModelSameOrigin(left: savedAddress, right: baseUrlDraft)
      if !sameOrigin && (client.customModelValidBaseUrl(savedAddress) || saved != nil) {
        apiKeyDraft = ""
        isKeyRevealed = false
        keyReadErrorKey = nil
        isReusingSavedKey =
          saved.map { client.customModelCanReuseKey(model: $0, address: baseUrlDraft) } ?? false
      }
      savedAddress = baseUrlDraft
    case .modelName:
      touchedModelName = true
    case .apiKey:
      touchedApiKey = true
      isReusingSavedKey = false
      keyReadErrorKey = nil
    case .effort:
      break
    }

    let baseUrl = baseUrlDraft
    let model = modelNameDraft
    let effort = reasoningEffortDraft
    let key = apiKeyDraft
    let reuse = isReusingSavedKey
    let validBaseUrl = client.customModelValidBaseUrl(baseUrl)
    let validModel = !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    let validKey = reuse || !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    isBaseUrlInvalid = !validBaseUrl && (saved != nil || touchedBaseUrl)
    isModelNameInvalid = !validModel && (saved != nil || touchedModelName)
    isApiKeyInvalid = !validKey && (saved != nil || touchedApiKey)
    if isBaseUrlInvalid {
      setFeedback("ai.error.https_required", isError: true)
      return
    }
    if isModelNameInvalid {
      setFeedback("ai.error.model_required", isError: true)
      return
    }
    if isApiKeyInvalid {
      setFeedback("ai.error.key_required", isError: true)
      return
    }
    guard validBaseUrl, validModel, validKey else {
      setFeedback("ai.error.details_required", isError: false)
      return
    }
    if isUnchanged(
      saved: saved, baseUrl: baseUrl, model: model, effort: effort, reuse: reuse
    ) {
      setFeedback(nil, isError: false)
      return
    }
    do {
      try client.saveCustomModel(
        baseUrl: baseUrl, modelName: model, effort: effort, newKey: reuse ? nil : key)
    } catch {
      setFeedback("ai.error.save_failed", isError: true)
      return
    }
    savedCustom = client.settings().custom
    let keepsKeyFieldState = field == .apiKey && isApiKeyFocused
    if keepsKeyFieldState {
      remaskKeyOnBlur = true
    } else {
      apiKeyDraft = ""
      isKeyRevealed = false
      remaskKeyOnBlur = false
    }
    isReusingSavedKey = true
    keyReadErrorKey = nil
    setFeedback(nil, isError: false)
  }

  private func isUnchanged(
    saved: CustomModel?, baseUrl: String, model: String, effort: String, reuse: Bool
  ) -> Bool {
    guard reuse, let saved else { return false }
    let normalizedEffort =
      effort.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : effort
    return saved.baseUrl == baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
      && saved.modelName == model.trimmingCharacters(in: .whitespacesAndNewlines)
      && (saved.reasoningEffort ?? "") == normalizedEffort
  }

  private func setFeedback(_ key: String?, isError: Bool) {
    feedbackKey = key
    feedbackIsError = isError
  }
}
