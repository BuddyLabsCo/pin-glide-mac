import Foundation

public enum DeliveryStatus: Equatable, Hashable, Sendable {
  case unregistered
  case connecting
  case ready
  case disconnected
  case occupied
  case `protocol`
  case heartbeat
  case suspended
  case credential
  case missingCredential
  case registrationUnavailable
  case revoked
  case unconfigured
}

public enum SessionState: Equatable, Hashable, Sendable {
  case awaitingAuthorization
  case awaitingConfirmation
  case credentialReady
  case credentialIssued
  case completed
  case canceled
  case expired
  case superseded
}

public enum PairingOutcome: Equatable, Hashable, Sendable {
  case createFailed
  case enrollmentUnavailable
  case recoveryUnavailable
  case failed
  case expired
  case canceled
  case superseded
  case keyConfirmed(SessionState)
}

public enum PairingStatus: Equatable, Hashable, Sendable {
  case preparing
  case waiting(seconds: UInt64)
  case confirming
  case registering
  case finished(PairingOutcome)
}

public enum PairingProgress: Equatable, Hashable, Sendable {
  case preparing
  case waiting(seconds: UInt64)
  case confirming
  case credentialReady
  case checking
  case connecting
  case completed(pairingId: String)
  case recoveryConnected
  case finished(PairingOutcome)
}

public enum PairingStart: Equatable, Hashable, Sendable {
  case pairOrResume
  case resumePending
  case startupUnavailable
  case fresh
  case recoverReceiver
  case addSender
}

public struct Snapshot: Equatable, Hashable, Sendable {
  public let delivery: DeliveryStatus
  public let pairing: PairingStatus?

  public init(delivery: DeliveryStatus, pairing: PairingStatus?) {
    self.delivery = delivery
    self.pairing = pairing
  }
}

public enum ReceptionStartup: Equatable, Hashable, Sendable {
  case unregistered
  case registered
  case pendingEnrollment(recoveringReceiver: Bool)
  case unavailable
}

public enum ModelSource: Equatable, Hashable, Sendable {
  case builtIn
  case custom
}

public struct CustomModel: Equatable, Hashable, Sendable {
  public let baseUrl: String
  public let modelName: String
  public let reasoningEffort: String?
  public let hasSavedKey: Bool

  public init(baseUrl: String, modelName: String, reasoningEffort: String?, hasSavedKey: Bool) {
    self.baseUrl = baseUrl
    self.modelName = modelName
    self.reasoningEffort = reasoningEffort
    self.hasSavedKey = hasSavedKey
  }
}

public struct CoreSettingsSnapshot: Equatable, Hashable, Sendable {
  public let enabled: Bool
  public let source: ModelSource
  public let custom: CustomModel?

  public init(enabled: Bool, source: ModelSource, custom: CustomModel?) {
    self.enabled = enabled
    self.source = source
    self.custom = custom
  }
}

public enum RegistrationStatus: Equatable, Hashable, Sendable {
  case unregistered
  case registered
  case missingCredential
  case malformed
  case unavailable
  case revoked
}

public struct SenderDevice: Equatable, Hashable, Sendable {
  public let pairingId: String
  public let name: String
  public let needsRepair: Bool

  public init(pairingId: String, name: String, needsRepair: Bool) {
    self.pairingId = pairingId
    self.name = name
    self.needsRepair = needsRepair
  }
}

public struct RegistrationSnapshot: Equatable, Hashable, Sendable {
  public let status: RegistrationStatus
  public let pairings: [SenderDevice]

  public init(status: RegistrationStatus, pairings: [SenderDevice]) {
    self.status = status
    self.pairings = pairings
  }
}

public struct QrMatrix: Equatable, Hashable, Sendable {
  public let width: UInt32
  public let modules: Data

  public init(width: UInt32, modules: Data) {
    self.width = width
    self.modules = modules
  }
}

public struct PairingQr: Equatable, Hashable, Sendable {
  public let matrix: QrMatrix
  public let remainingSeconds: UInt64

  public init(matrix: QrMatrix, remainingSeconds: UInt64) {
    self.matrix = matrix
    self.remainingSeconds = remainingSeconds
  }
}

public struct Arrival: Equatable, Hashable, Sendable {
  public let time: Date
  public let order: UInt64
  public let unlockedEpoch: UInt64?

  public init(time: Date, order: UInt64, unlockedEpoch: UInt64?) {
    self.time = time
    self.order = order
    self.unlockedEpoch = unlockedEpoch
  }
}

public struct SmsOriginal: Equatable, Hashable, Sendable {
  public let arrival: Arrival
  public let sourceTime: Date
  public let pairingId: String
  public let body: String

  public init(arrival: Arrival, sourceTime: Date, pairingId: String, body: String) {
    self.arrival = arrival
    self.sourceTime = sourceTime
    self.pairingId = pairingId
    self.body = body
  }
}

public enum ExtractionState: Equatable, Hashable, Sendable {
  case pending
  case finished(code: String?)
}

public enum PopupClose: Equatable, Hashable, Sendable {
  case dismissed
  case expired
  case evicted
  case locked
}

public struct ReceivedSms: Sendable {
  public let original: SmsOriginal
  public let senderName: String
  public let source: any PopupSourceHandle
  public let displayEpoch: UInt64?
  public let otp: String

  public init(
    original: SmsOriginal, senderName: String, source: any PopupSourceHandle,
    displayEpoch: UInt64?, otp: String
  ) {
    self.original = original
    self.senderName = senderName
    self.source = source
    self.displayEpoch = displayEpoch
    self.otp = otp
  }
}

public struct ReceptionStart: Sendable {
  public let startup: ReceptionStartup
  public let operation: (any PairingOperationHandle)?

  public init(startup: ReceptionStartup, operation: (any PairingOperationHandle)?) {
    self.startup = startup
    self.operation = operation
  }
}

public enum ReceiverCoreCommand: Equatable, Hashable, Sendable {
  case cancelPairing
  case sessionLocked
  case sessionUnlocked(epoch: UInt64)
  case popupClosed(order: UInt64, reason: PopupClose)
  case refresh
}

public enum ReceiverCoreEvent: Sendable {
  case refresh
  case state(Snapshot)
  case original(ReceivedSms)
  case popupUpdate(any PopupUpdateHandle)
}
