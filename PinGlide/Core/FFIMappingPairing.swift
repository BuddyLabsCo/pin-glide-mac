import Foundation
import ReceiverCoreFFI

extension FFIMapping {
  static func sessionState(_ value: ReceiverCoreFFI.SessionState) -> SessionState {
    switch value {
    case .awaitingAuthorization: return .awaitingAuthorization
    case .awaitingConfirmation: return .awaitingConfirmation
    case .credentialReady: return .credentialReady
    case .credentialIssued: return .credentialIssued
    case .completed: return .completed
    case .canceled: return .canceled
    case .expired: return .expired
    case .superseded: return .superseded
    }
  }

  static func pairingOutcome(_ value: ReceiverCoreFFI.PairingOutcome) -> PairingOutcome {
    switch value {
    case .createFailed: return .createFailed
    case .enrollmentUnavailable: return .enrollmentUnavailable
    case .recoveryUnavailable: return .recoveryUnavailable
    case .failed: return .failed
    case .expired: return .expired
    case .canceled: return .canceled
    case .superseded: return .superseded
    case .keyConfirmed(let state): return .keyConfirmed(sessionState(state))
    }
  }

  static func pairingStatus(_ value: ReceiverCoreFFI.PairingStatus?) -> PairingStatus? {
    guard let value else { return nil }
    switch value {
    case .preparing: return .preparing
    case .waiting(let seconds): return .waiting(seconds: seconds)
    case .confirming: return .confirming
    case .registering: return .registering
    case .finished(let outcome): return .finished(pairingOutcome(outcome))
    }
  }

  static func pairingProgress(_ value: ReceiverCoreFFI.PairingProgress) -> PairingProgress {
    switch value {
    case .preparing: return .preparing
    case .waiting(let seconds): return .waiting(seconds: seconds)
    case .confirming: return .confirming
    case .credentialReady: return .credentialReady
    case .checking: return .checking
    case .connecting: return .connecting
    case .completed(let pairingId): return .completed(pairingId: pairingId)
    case .recoveryConnected: return .recoveryConnected
    case .finished(let outcome): return .finished(pairingOutcome(outcome))
    }
  }

  static func ffiPairingProgress(_ value: PairingProgress) -> ReceiverCoreFFI.PairingProgress {
    switch value {
    case .preparing: return .preparing
    case .waiting(let seconds): return .waiting(seconds: seconds)
    case .confirming: return .confirming
    case .credentialReady: return .credentialReady
    case .checking: return .checking
    case .connecting: return .connecting
    case .completed(let pairingId): return .completed(pairingId: pairingId)
    case .recoveryConnected: return .recoveryConnected
    case .finished(let outcome):
      return ReceiverCoreFFI.PairingProgress.finished(outcome: ffiPairingOutcome(outcome))
    }
  }

  static func ffiPairingOutcome(_ value: PairingOutcome) -> ReceiverCoreFFI.PairingOutcome {
    switch value {
    case .createFailed: return .createFailed
    case .enrollmentUnavailable: return .enrollmentUnavailable
    case .recoveryUnavailable: return .recoveryUnavailable
    case .failed: return .failed
    case .expired: return .expired
    case .canceled: return .canceled
    case .superseded: return .superseded
    case .keyConfirmed(let state): return .keyConfirmed(state: ffiSessionState(state))
    }
  }

  static func ffiSessionState(_ value: SessionState) -> ReceiverCoreFFI.SessionState {
    switch value {
    case .awaitingAuthorization: return .awaitingAuthorization
    case .awaitingConfirmation: return .awaitingConfirmation
    case .credentialReady: return .credentialReady
    case .credentialIssued: return .credentialIssued
    case .completed: return .completed
    case .canceled: return .canceled
    case .expired: return .expired
    case .superseded: return .superseded
    }
  }

  static func pairingStart(_ value: ReceiverCoreFFI.PairingStart) -> PairingStart {
    switch value {
    case .pairOrResume: return .pairOrResume
    case .resumePending: return .resumePending
    case .startupUnavailable: return .startupUnavailable
    case .fresh: return .fresh
    case .recoverReceiver: return .recoverReceiver
    case .addSender: return .addSender
    }
  }

  static func ffiPairingStart(_ value: PairingStart) -> ReceiverCoreFFI.PairingStart {
    switch value {
    case .pairOrResume: return .pairOrResume
    case .resumePending: return .resumePending
    case .startupUnavailable: return .startupUnavailable
    case .fresh: return .fresh
    case .recoverReceiver: return .recoverReceiver
    case .addSender: return .addSender
    }
  }
}
