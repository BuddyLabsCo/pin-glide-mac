import Foundation
import ReceiverCoreFFI
import os

/// Production `ReceiverCoreClient` backed by the real `ReceiverCoreFFI` Core.
public final class LiveReceiverCoreClient: ReceiverCoreClient {
  private let bridge: LiveCoreBridge
  private let core: ReceiverCoreFFI.Core
  private let service: ReceiverCoreFFI.Service?
  private let pairingSettings: ReceiverCoreFFI.PairingSettings
  private let connectivityController: FFIConnectivityController

  public let sessionState: SessionStateProvider
  public let eventWaker: EventWaker

  public var connectivity: any ConnectivityControlling {
    connectivityController
  }

  public var eventHandler: (@MainActor @Sendable (ReceiverCoreEvent) -> Void)? {
    get { bridge.eventHandler }
    set { bridge.setEventHandler(newValue) }
  }

  public init(
    storageDirectory: URL,
    secretProtector: any SecretProtector,
    sessionState: SessionStateProvider = SessionStateProvider(),
    eventHandler: (@MainActor @Sendable (ReceiverCoreEvent) -> Void)? = nil,
    serviceOrigin: String? = ServiceOrigin.configuredOriginFromBundle(),
    scheduler: any MainQueueScheduling = DispatchMainQueueScheduler()
  ) throws {
    let service = try ServiceOrigin.makeService(origin: serviceOrigin)
    let connectivity = FFIConnectivityController()
    let bridge = LiveCoreBridge()
    bridge.setEventHandler(eventHandler)
    let waker = EventWaker(scheduler: scheduler) { [weak bridge] in
      bridge?.drain()
    }
    bridge.attach(waker: waker)
    let settings = ReceiverCoreFFI.PairingSettings(
      connectivity: connectivity.source,
      sessionState: sessionState
    )
    let core: ReceiverCoreFFI.Core
    do {
      core = try ReceiverCoreFFI.Core.start(
        storageDir: storageDirectory.path,
        protector: SecretProtectorBridge(secretProtector),
        configured: service != nil,
        waker: waker
      )
    } catch let error as ReceiverCoreFFI.CoreError {
      bridge.invalidate()
      throw CoreErrorMapping.map(error)
    } catch {
      bridge.invalidate()
      throw CoreError.io(message: String(describing: error))
    }
    bridge.setCore(core)

    self.bridge = bridge
    self.core = core
    self.service = service
    self.pairingSettings = settings
    self.connectivityController = connectivity
    self.sessionState = sessionState
    self.eventWaker = waker
  }

  public func snapshot() -> Snapshot {
    FFIMapping.snapshot(core.snapshot())
  }

  public func submit(command: ReceiverCoreCommand) throws {
    try ensureActive()
    try mapErrors {
      try core.submit(command: FFIMapping.command(command))
    }
  }

  public func startReceiver() throws -> ReceptionStart {
    try ensureActive()
    let reception = try mapErrors {
      try core.startReceiver(service: service, settings: pairingSettings)
    }
    return ReceptionStart(
      startup: FFIMapping.receptionStartup(reception.startup),
      operation: reception.operation.map(LivePairingOperationHandle.init)
    )
  }

  public func startPairing(start: PairingStart) throws -> any PairingOperationHandle {
    try ensureActive()
    let operation = try mapErrors {
      try core.startPairing(
        service: service,
        start: FFIMapping.ffiPairingStart(start),
        settings: pairingSettings
      )
    }
    return LivePairingOperationHandle(raw: operation)
  }

  public func refreshPairing(
    previous: any PairingOperationHandle
  ) throws -> (any PairingOperationHandle)? {
    try ensureActive()
    guard let previous = previous as? LivePairingOperationHandle else {
      throw CoreError.invalidInput(message: "pairing operation does not belong to this client")
    }
    let refreshed = try mapErrors {
      try core.refreshPairing(
        previous: previous.raw, service: service, settings: pairingSettings)
    }
    return refreshed.map(LivePairingOperationHandle.init)
  }

  public func pairingOperation() -> (any PairingOperationHandle)? {
    core.pairingOperation().map(LivePairingOperationHandle.init)
  }

  public func receiverRegistration() -> any ReceiverRegistrationHandle {
    LiveReceiverRegistrationHandle(raw: core.receiverRegistration())
  }

  public func latestOtp() -> (any LatestOtpHandle)? {
    core.latestOtp().map(LiveLatestOtpHandle.init)
  }

  public func popupUndisplayable(order: UInt64) throws {
    try ensureActive()
    try mapErrors {
      try core.popupUndisplayable(order: order)
    }
  }

  public func settings() -> CoreSettingsSnapshot {
    FFIMapping.settingsSnapshot(core.settings())
  }

  public func setExtractionEnabled(enabled: Bool) throws {
    try ensureActive()
    try mapErrors {
      try core.setExtractionEnabled(enabled: enabled)
    }
  }

  public func setModelSource(source: ModelSource) throws {
    try ensureActive()
    try mapErrors {
      try core.setModelSource(source: FFIMapping.ffiModelSource(source))
    }
  }

  public func saveCustomModel(
    baseUrl: String, modelName: String, effort: String, newKey: String?
  ) throws {
    try ensureActive()
    try mapErrors {
      try core.saveCustomModel(
        baseUrl: baseUrl, modelName: modelName, effort: effort, newKey: newKey)
    }
  }

  public func revealCustomKey(baseUrl: String) throws -> String {
    try ensureActive()
    return try mapErrors {
      try core.revealCustomKey(baseUrl: baseUrl)
    }
  }

  public func customModelValidBaseUrl(_ value: String) -> Bool {
    ReceiverCoreFFI.customModelValidBaseUrl(value: value)
  }

  public func customModelSameOrigin(left: String, right: String) -> Bool {
    ReceiverCoreFFI.customModelSameOrigin(left: left, right: right)
  }

  public func customModelCanReuseKey(model: CustomModel, address: String) -> Bool {
    ReceiverCoreFFI.customModelCanReuseKey(
      model: FFIMapping.ffiCustomModel(model), address: address)
  }

  public func customModelIsConfigured(model: CustomModel) -> Bool {
    ReceiverCoreFFI.customModelIsConfigured(model: FFIMapping.ffiCustomModel(model))
  }

  public func stop() {
    bridge.markStopped()?.stop()
  }

  private func ensureActive() throws {
    guard !bridge.isStopped else {
      throw CoreError.stopped(message: "client is stopping")
    }
  }

  private func mapErrors<T>(_ body: () throws -> T) throws -> T {
    do {
      return try body()
    } catch let error as ReceiverCoreFFI.CoreError {
      throw CoreErrorMapping.map(error)
    } catch let error as ReceiverCoreFFI.CreateError {
      throw CoreErrorMapping.map(error)
    } catch let error as ReceiverCoreFFI.SenderNameError {
      throw CoreErrorMapping.map(error)
    } catch {
      throw CoreError.io(message: String(describing: error))
    }
  }
}

private final class LiveCoreBridge: Sendable {
  private struct State {
    var core: ReceiverCoreFFI.Core?
    var handler: (@MainActor @Sendable (ReceiverCoreEvent) -> Void)?
    var waker: EventWaker?
    var stopped = false
    var pendingDrain = false
  }

  private let state = OSAllocatedUnfairLock(initialState: State())

  var eventHandler: (@MainActor @Sendable (ReceiverCoreEvent) -> Void)? {
    state.withLock { $0.handler }
  }

  var isStopped: Bool {
    state.withLock { $0.stopped }
  }

  func attach(waker: EventWaker) {
    state.withLock { state in
      guard !state.stopped else { return }
      state.waker = waker
    }
    wakeIfPending()
  }

  func setCore(_ core: ReceiverCoreFFI.Core) {
    state.withLock { state in
      guard !state.stopped else { return }
      state.core = core
    }
    wakeIfPending()
  }

  func setEventHandler(_ handler: (@MainActor @Sendable (ReceiverCoreEvent) -> Void)?) {
    let waker = state.withLock { state -> EventWaker? in
      guard !state.stopped else { return nil }
      state.handler = handler
      guard handler != nil else { return nil }
      state.pendingDrain = true
      guard state.core != nil, let waker = state.waker else { return nil }
      state.pendingDrain = false
      return waker
    }
    waker?.wake()
  }

  func invalidate() {
    state.withLock { state in
      state.stopped = true
      state.core = nil
      state.handler = nil
      state.waker = nil
      state.pendingDrain = false
    }
  }

  @MainActor
  func drain() {
    let core: ReceiverCoreFFI.Core? = state.withLock { state -> ReceiverCoreFFI.Core? in
      guard !state.stopped else { return nil }
      guard state.handler != nil, let core = state.core else {
        state.pendingDrain = true
        return nil
      }
      state.pendingDrain = false
      return core
    }
    guard let core else { return }
    while true {
      let handler: (@MainActor @Sendable (ReceiverCoreEvent) -> Void)? = state.withLock { state in
        guard !state.stopped, state.core != nil else { return nil }
        return state.handler
      }
      guard let handler else { return }
      guard let event = core.nextEvent() else { return }
      handler(ReceiverCoreEvent(ffiEvent: event))
    }
  }

  func markStopped() -> ReceiverCoreFFI.Core? {
    state.withLock { state -> ReceiverCoreFFI.Core? in
      guard !state.stopped else { return nil }
      state.stopped = true
      state.handler = nil
      state.waker = nil
      state.pendingDrain = false
      let core = state.core
      state.core = nil
      return core
    }
  }

  private func wakeIfPending() {
    let waker = state.withLock { state -> EventWaker? in
      guard !state.stopped, state.pendingDrain, let waker = state.waker else { return nil }
      state.pendingDrain = false
      return waker
    }
    waker?.wake()
  }
}
