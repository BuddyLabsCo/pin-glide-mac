import Foundation
import os

@testable import PinGlide

final class FakeReceiverCoreClient: ReceiverCoreClient {
  struct SavedCustomModel: Equatable, Sendable {
    let baseUrl: String
    let modelName: String
    let effort: String
    let newKey: String?
  }

  struct State {
    var snapshot = Snapshot(delivery: .unregistered, pairing: nil)
    var settings = CoreSettingsSnapshot(enabled: false, source: .builtIn, custom: nil)
    var handler: (@MainActor @Sendable (ReceiverCoreEvent) -> Void)?
    var commands: [ReceiverCoreCommand] = []
    var pairingOperation: FakePairingOperationHandle?
    var latestOtp: FakeLatestOtpHandle?
    var poppedUndisplayable: [UInt64] = []
    var savedCustomModels: [SavedCustomModel] = []
    var revealedKeys: [String] = []
    var extractionChanges: [Bool] = []
    var modelSources: [ModelSource] = []
    var stopCount = 0
    var startReceiverCount = 0
    var startPairingStarts: [PairingStart] = []
    var refreshPrevious: [FakePairingOperationHandle] = []
    var submitError: CoreError?
    var startReceiverError: CoreError?
    var startPairingError: CoreError?
    var saveCustomModelError: CoreError?
    var revealError: CoreError?
    var onSubmit: (@Sendable (ReceiverCoreCommand) -> Void)?
    var onStop: (@Sendable () -> Void)?
    var revealResult = ""
    var validBaseUrl: @Sendable (String) -> Bool = { _ in true }
    var sameOrigin: @Sendable (String, String) -> Bool = { _, _ in true }
    var canReuseKey: @Sendable (CustomModel, String) -> Bool = { _, _ in false }
    var isConfigured: @Sendable (CustomModel) -> Bool = { _ in true }
  }

  private let lock = OSAllocatedUnfairLock(initialState: State())
  let registration = FakeReceiverRegistrationHandle()

  var eventHandler: (@MainActor @Sendable (ReceiverCoreEvent) -> Void)? {
    get { lock.withLock { $0.handler } }
    set { lock.withLock { $0.handler = newValue } }
  }

  var snapshotValue: Snapshot {
    get { lock.withLock { $0.snapshot } }
    set { lock.withLock { $0.snapshot = newValue } }
  }

  var settingsValue: CoreSettingsSnapshot {
    get { lock.withLock { $0.settings } }
    set { lock.withLock { $0.settings = newValue } }
  }

  var commands: [ReceiverCoreCommand] {
    lock.withLock { $0.commands }
  }

  var pairingOperationHandle: FakePairingOperationHandle? {
    get { lock.withLock { $0.pairingOperation } }
    set { lock.withLock { $0.pairingOperation = newValue } }
  }

  var latestOtpHandle: FakeLatestOtpHandle? {
    get { lock.withLock { $0.latestOtp } }
    set { lock.withLock { $0.latestOtp = newValue } }
  }

  var poppedUndisplayableOrders: [UInt64] {
    lock.withLock { $0.poppedUndisplayable }
  }

  var savedCustomModels: [SavedCustomModel] {
    lock.withLock { $0.savedCustomModels }
  }

  var revealedKeys: [String] {
    lock.withLock { $0.revealedKeys }
  }

  var extractionChanges: [Bool] {
    lock.withLock { $0.extractionChanges }
  }

  var modelSources: [ModelSource] {
    lock.withLock { $0.modelSources }
  }

  var stopCount: Int {
    lock.withLock { $0.stopCount }
  }

  var startReceiverCount: Int {
    lock.withLock { $0.startReceiverCount }
  }

  var startedPairingStarts: [PairingStart] {
    lock.withLock { $0.startPairingStarts }
  }

  var submitError: CoreError? {
    get { lock.withLock { $0.submitError } }
    set { lock.withLock { $0.submitError = newValue } }
  }

  var startReceiverError: CoreError? {
    get { lock.withLock { $0.startReceiverError } }
    set { lock.withLock { $0.startReceiverError = newValue } }
  }

  var startPairingError: CoreError? {
    get { lock.withLock { $0.startPairingError } }
    set { lock.withLock { $0.startPairingError = newValue } }
  }

  var saveCustomModelError: CoreError? {
    get { lock.withLock { $0.saveCustomModelError } }
    set { lock.withLock { $0.saveCustomModelError = newValue } }
  }

  var revealError: CoreError? {
    get { lock.withLock { $0.revealError } }
    set { lock.withLock { $0.revealError = newValue } }
  }

  var revealResult: String {
    get { lock.withLock { $0.revealResult } }
    set { lock.withLock { $0.revealResult = newValue } }
  }

  var onSubmit: (@Sendable (ReceiverCoreCommand) -> Void)? {
    get { lock.withLock { $0.onSubmit } }
    set { lock.withLock { $0.onSubmit = newValue } }
  }

  var onStop: (@Sendable () -> Void)? {
    get { lock.withLock { $0.onStop } }
    set { lock.withLock { $0.onStop = newValue } }
  }

  func setValidBaseUrl(_ handler: @escaping @Sendable (String) -> Bool) {
    lock.withLock { $0.validBaseUrl = handler }
  }

  func setSameOrigin(_ handler: @escaping @Sendable (String, String) -> Bool) {
    lock.withLock { $0.sameOrigin = handler }
  }

  func setCanReuseKey(_ handler: @escaping @Sendable (CustomModel, String) -> Bool) {
    lock.withLock { $0.canReuseKey = handler }
  }

  func setIsConfigured(_ handler: @escaping @Sendable (CustomModel) -> Bool) {
    lock.withLock { $0.isConfigured = handler }
  }

  @MainActor
  func emit(_ event: ReceiverCoreEvent) {
    eventHandler?(event)
  }

  func snapshot() -> Snapshot {
    snapshotValue
  }

  func submit(command: ReceiverCoreCommand) throws {
    typealias SubmitObserver = @Sendable (ReceiverCoreCommand) -> Void
    let result = lock.withLock { state -> (CoreError?, SubmitObserver?) in
      state.commands.append(command)
      return (state.submitError, state.onSubmit)
    }
    result.1?(command)
    if let error = result.0 {
      throw error
    }
  }

  func startReceiver() throws -> ReceptionStart {
    if let error = lock.withLock({ state -> CoreError? in
      state.startReceiverCount += 1
      return state.startReceiverError
    }) {
      throw error
    }
    return ReceptionStart(startup: .registered, operation: pairingOperationHandle)
  }

  func startPairing(start: PairingStart) throws -> any PairingOperationHandle {
    let result = lock.withLock { state -> Result<FakePairingOperationHandle, CoreError> in
      state.startPairingStarts.append(start)
      if let error = state.startPairingError { return .failure(error) }
      if let existing = state.pairingOperation { return .success(existing) }
      let created = FakePairingOperationHandle()
      state.pairingOperation = created
      return .success(created)
    }
    switch result {
    case .success(let operation): return operation
    case .failure(let error): throw error
    }
  }

  func refreshPairing(
    previous: any PairingOperationHandle
  ) throws -> (any PairingOperationHandle)? {
    guard let fake = previous as? FakePairingOperationHandle else {
      throw CoreError.invalidInput(message: "unexpected handle type")
    }
    return lock.withLock { state in
      state.refreshPrevious.append(fake)
      return state.pairingOperation ?? fake
    }
  }

  func pairingOperation() -> (any PairingOperationHandle)? {
    pairingOperationHandle
  }

  func receiverRegistration() -> any ReceiverRegistrationHandle {
    registration
  }

  func latestOtp() -> (any LatestOtpHandle)? {
    latestOtpHandle
  }

  func popupUndisplayable(order: UInt64) throws {
    lock.withLock { $0.poppedUndisplayable.append(order) }
  }

  func settings() -> CoreSettingsSnapshot {
    settingsValue
  }

  func setExtractionEnabled(enabled: Bool) throws {
    lock.withLock { state in
      state.extractionChanges.append(enabled)
      state.settings = CoreSettingsSnapshot(
        enabled: enabled, source: state.settings.source, custom: state.settings.custom)
    }
  }

  func setModelSource(source: ModelSource) throws {
    lock.withLock { state in
      state.modelSources.append(source)
      state.settings = CoreSettingsSnapshot(
        enabled: state.settings.enabled, source: source, custom: state.settings.custom)
    }
  }

  func saveCustomModel(
    baseUrl: String, modelName: String, effort: String, newKey: String?
  ) throws {
    let error = lock.withLock { state -> CoreError? in
      state.savedCustomModels.append(
        SavedCustomModel(baseUrl: baseUrl, modelName: modelName, effort: effort, newKey: newKey))
      return state.saveCustomModelError
    }
    if let error { throw error }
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

  func stop() {
    let callback = lock.withLock { state -> (@Sendable () -> Void)? in
      state.stopCount += 1
      return state.onStop
    }
    callback?()
  }
}
