import Foundation

public protocol ReceiverCoreClient: AnyObject, Sendable {
  var eventHandler: (@MainActor @Sendable (ReceiverCoreEvent) -> Void)? { get set }

  func snapshot() -> Snapshot
  func submit(command: ReceiverCoreCommand) throws
  func startReceiver() throws -> ReceptionStart
  func startPairing(start: PairingStart) throws -> any PairingOperationHandle
  func refreshPairing(previous: any PairingOperationHandle) throws -> (any PairingOperationHandle)?
  func pairingOperation() -> (any PairingOperationHandle)?
  func receiverRegistration() -> any ReceiverRegistrationHandle
  func latestOtp() -> (any LatestOtpHandle)?
  func popupUndisplayable(order: UInt64) throws

  func settings() -> CoreSettingsSnapshot
  func setExtractionEnabled(enabled: Bool) throws
  func setModelSource(source: ModelSource) throws
  func saveCustomModel(baseUrl: String, modelName: String, effort: String, newKey: String?) throws
  func revealCustomKey(baseUrl: String) throws -> String
  func customModelValidBaseUrl(_ value: String) -> Bool
  func customModelSameOrigin(left: String, right: String) -> Bool
  func customModelCanReuseKey(model: CustomModel, address: String) -> Bool
  func customModelIsConfigured(model: CustomModel) -> Bool

  func stop()
}
