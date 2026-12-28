@testable import PinGlide

extension FakeReceiverCoreClient {
  func settings() -> CoreSettingsSnapshot {
    settingsValue
  }

  func setExtractionEnabled(enabled: Bool) throws {
    try lock.withLock { state in
      state.extractionChanges.append(enabled)
      if let error = state.setExtractionEnabledError { throw error }
      state.settings = CoreSettingsSnapshot(
        enabled: enabled, source: state.settings.source, custom: state.settings.custom)
    }
  }

  func setModelSource(source: ModelSource) throws {
    try lock.withLock { state in
      state.modelSources.append(source)
      if let error = state.setModelSourceError { throw error }
      state.settings = CoreSettingsSnapshot(
        enabled: state.settings.enabled, source: source, custom: state.settings.custom)
    }
  }

  func saveCustomModel(
    baseUrl: String, modelName: String, effort: String, newKey: String?
  ) throws {
    try lock.withLock { state in
      state.savedCustomModels.append(
        SavedCustomModel(baseUrl: baseUrl, modelName: modelName, effort: effort, newKey: newKey))
      if let error = state.saveCustomModelError { throw error }
      let trimmedBaseUrl = baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
      let trimmedModel = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
      let trimmedEffort = effort.trimmingCharacters(in: .whitespacesAndNewlines)
      state.settings = CoreSettingsSnapshot(
        enabled: state.settings.enabled,
        source: state.settings.source,
        custom: CustomModel(
          baseUrl: trimmedBaseUrl,
          modelName: trimmedModel,
          reasoningEffort: trimmedEffort.isEmpty ? nil : effort,
          hasSavedKey: true
        )
      )
      if let newKey {
        state.revealResult = newKey
      }
    }
  }

  func revealCustomKey(baseUrl: String) throws -> String {
    let result = lock.withLock { state -> Result<String, CoreError> in
      state.revealedKeys.append(baseUrl)
      if let error = state.revealError { return .failure(error) }
      return .success(state.revealResult)
    }
    switch result {
    case .success(let value): return value
    case .failure(let error): throw error
    }
  }

  func customModelValidBaseUrl(_ value: String) -> Bool {
    lock.withLock { $0.validBaseUrl }(value)
  }

  func customModelSameOrigin(left: String, right: String) -> Bool {
    lock.withLock { $0.sameOrigin }(left, right)
  }

  func customModelCanReuseKey(model: CustomModel, address: String) -> Bool {
    lock.withLock { $0.canReuseKey }(model, address)
  }

  func customModelIsConfigured(model: CustomModel) -> Bool {
    lock.withLock { $0.isConfigured }(model)
  }
}

extension FakeReceiverCoreClient {
  var startReceiverResult: ReceptionStart? {
    get { lock.withLock { $0.startReceiverResult } }
    set { lock.withLock { $0.startReceiverResult = newValue } }
  }
}
