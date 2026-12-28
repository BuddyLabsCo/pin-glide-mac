import Foundation
import ReceiverCoreFFI

enum CoreErrorMapping {
  static func map(_ error: ReceiverCoreFFI.CoreError) -> CoreError {
    switch error {
    case .Stopped(let message): return .stopped(message: message)
    case .InvalidInput(let message): return .invalidInput(message: message)
    case .InvalidData(let message): return .invalidData(message: message)
    case .WouldBlock(let message): return .wouldBlock(message: message)
    case .NotFound(let message): return .notFound(message: message)
    case .Io(let message): return .io(message: message)
    }
  }

  static func map(_ error: CoreError) -> ReceiverCoreFFI.CoreError {
    switch error {
    case .stopped(let message): return .Stopped(message: message)
    case .invalidInput(let message): return .InvalidInput(message: message)
    case .invalidData(let message): return .InvalidData(message: message)
    case .wouldBlock(let message): return .WouldBlock(message: message)
    case .notFound(let message): return .NotFound(message: message)
    case .io(let message): return .Io(message: message)
    }
  }

  static func map(_ error: ReceiverCoreFFI.CreateError) -> CreateError {
    switch error {
    case .InvalidOrigin:
      return .invalidOrigin
    case .Transport(let connect):
      return .transport(connect: connect)
    case .InvalidResponse:
      return .invalidResponse
    case .Http(let status):
      return .http(status: status)
    case .Business(let status, let code, let requestId, let detail, let errors):
      return .business(
        status: status,
        code: code,
        requestId: requestId,
        detail: detail,
        errors: errors?.map { ValidationError(location: $0.location, message: $0.message) }
      )
    }
  }

  static func map(_ error: ReceiverCoreFFI.SenderNameError) -> SenderNameError {
    switch error {
    case .Empty: return .empty
    case .TooLong: return .tooLong
    case .InvalidCharacter: return .invalidCharacter
    case .Duplicate: return .duplicate
    case .Storage: return .storage
    }
  }
}

enum FFIMapping {
  static func snapshot(_ value: ReceiverCoreFFI.Snapshot) -> Snapshot {
    Snapshot(delivery: deliveryStatus(value.delivery), pairing: pairingStatus(value.pairing))
  }

  private static let simpleDeliveryStatus: [ReceiverCoreFFI.DeliveryStatus: DeliveryStatus] = [
    .unregistered: .unregistered,
    .connecting: .connecting,
    .ready: .ready,
    .disconnected: .disconnected,
    .occupied: .occupied,
    .heartbeat: .heartbeat,
    .suspended: .suspended,
    .credential: .credential,
    .revoked: .revoked,
  ]

  private static let simpleFFIDeliveryStatus: [DeliveryStatus: ReceiverCoreFFI.DeliveryStatus] = [
    .unregistered: .unregistered,
    .connecting: .connecting,
    .ready: .ready,
    .disconnected: .disconnected,
    .occupied: .occupied,
    .heartbeat: .heartbeat,
    .suspended: .suspended,
    .credential: .credential,
    .revoked: .revoked,
  ]

  static func deliveryStatus(_ value: ReceiverCoreFFI.DeliveryStatus) -> DeliveryStatus {
    if let mapped = simpleDeliveryStatus[value] {
      return mapped
    }
    switch value {
    case .protocol: return .protocol
    case .missingCredential: return .missingCredential
    case .registrationUnavailable: return .registrationUnavailable
    case .unconfigured: return .unconfigured
    default: return .unregistered
    }
  }

  static func ffiDeliveryStatus(_ value: DeliveryStatus) -> ReceiverCoreFFI.DeliveryStatus {
    if let mapped = simpleFFIDeliveryStatus[value] {
      return mapped
    }
    switch value {
    case .protocol: return .protocol
    case .missingCredential: return .missingCredential
    case .registrationUnavailable: return .registrationUnavailable
    case .unconfigured: return .unconfigured
    default: return .unregistered
    }
  }

  static func receptionStartup(_ value: ReceiverCoreFFI.ReceptionStartup) -> ReceptionStartup {
    switch value {
    case .unregistered: return .unregistered
    case .registered: return .registered
    case .pendingEnrollment(let recovering):
      return .pendingEnrollment(recoveringReceiver: recovering)
    case .unavailable: return .unavailable
    }
  }

  static func registrationStatus(
    _ value: ReceiverCoreFFI.RegistrationStatus
  ) -> RegistrationStatus {
    switch value {
    case .unregistered: return .unregistered
    case .registered: return .registered
    case .missingCredential: return .missingCredential
    case .malformed: return .malformed
    case .unavailable: return .unavailable
    case .revoked: return .revoked
    }
  }

  static func senderDevice(_ value: ReceiverCoreFFI.SenderDevice) -> SenderDevice {
    SenderDevice(
      pairingId: value.pairingId, name: value.name, needsRepair: value.needsRepair)
  }

  static func registrationSnapshot(
    _ value: ReceiverCoreFFI.RegistrationSnapshot
  ) -> RegistrationSnapshot {
    RegistrationSnapshot(
      status: registrationStatus(value.status),
      pairings: value.pairings.map(senderDevice)
    )
  }
}
