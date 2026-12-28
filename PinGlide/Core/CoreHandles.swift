import Foundation

public protocol PopupSourceHandle: AnyObject, Sendable {
  func order() -> UInt64
  func isActive() -> Bool
  func isPaired() -> Bool
  func closed() -> PopupClose?
}

public protocol LatestOtpHandle: AnyObject, Sendable {
  func code() -> String
  func order() -> UInt64
  func isCurrent() -> Bool
}

public protocol PopupUpdateHandle: AnyObject, Sendable {
  func isCurrent() -> Bool
  func source() -> any PopupSourceHandle
  func state() -> ExtractionState
}

public protocol PairingOperationHandle: AnyObject, Sendable {
  func progress() -> PairingProgress
  func qr() -> PairingQr?
  func addingSender() -> Bool
  func recoveringReceiver() -> Bool
  func enrollmentActive() -> Bool
  func deliveryStatus() -> DeliveryStatus
  func cancel()
}

public protocol ReceiverRegistrationHandle: AnyObject, Sendable {
  func snapshot() -> RegistrationSnapshot
  func renameSender(pairingId: String, name: String) throws -> String
  func deleteUnreadablePairing(pairingId: String) throws
  func senderLabel(pairingId: String) throws -> String?
  func pairingAction() -> PairingStart?
  func pairingUnavailable(delivery: DeliveryStatus, adding: Bool, progress: PairingProgress) -> Bool
  func reconciled() -> Bool
}

public protocol ConnectivityControlling: AnyObject, Sendable {
  func setSuspended(_ suspended: Bool)
  func improved()
}

public protocol SecretProtector: AnyObject, Sendable {
  func protect(plaintext: Data) throws -> Data
  func unprotect(ciphertext: Data) throws -> Data
}

public protocol SessionEpochSource: AnyObject, Sendable {
  func unlockedEpoch() -> UInt64?
}
