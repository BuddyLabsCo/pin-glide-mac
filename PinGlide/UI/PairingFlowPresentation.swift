import Foundation

struct PairingProblemPresentation: Equatable, Sendable {
  let localizationKey: String
  let actionKey: String
  let actionIsPrimary: Bool
}

extension PairingOperationHandle {
  var pairingMode: PairingSlotMode {
    if recoveringReceiver() { return .recoverReceiver }
    if addingSender() { return .addSender }
    return .enrollment
  }
}

extension PairingSlotMode {
  var titleKey: String {
    switch self {
    case .enrollment: return "pairing.title"
    case .addSender: return "pairing.add_device_title"
    case .recoverReceiver: return "pairing.recover_title"
    }
  }

  var route: MainRoute {
    switch self {
    case .enrollment: return .pairing
    case .addSender: return .addSender
    case .recoverReceiver: return .recoverReceiver
    }
  }

  var showsBackButton: Bool {
    self != .enrollment
  }
}

extension PairingOutcome {
  /// Normalizes Core outcomes that share one of the six Host terminal problem screens.
  var normalizedProblemOutcome: PairingOutcome {
    switch self {
    case .createFailed, .enrollmentUnavailable, .recoveryUnavailable, .failed, .expired, .canceled:
      return self
    case .superseded:
      return .canceled
    case .keyConfirmed(let state):
      switch state {
      case .expired: return .expired
      case .canceled: return .canceled
      default: return .failed
      }
    }
  }

  var problemPresentation: PairingProblemPresentation {
    switch normalizedProblemOutcome {
    case .createFailed:
      return PairingProblemPresentation(
        localizationKey: "pairing.problem.create_failed",
        actionKey: "pairing.action.refresh_qr",
        actionIsPrimary: false
      )
    case .enrollmentUnavailable:
      return PairingProblemPresentation(
        localizationKey: "pairing.problem.enrollment_unavailable",
        actionKey: "pairing.action.try_again",
        actionIsPrimary: false
      )
    case .recoveryUnavailable:
      return PairingProblemPresentation(
        localizationKey: "pairing.problem.recovery_unavailable",
        actionKey: "pairing.register_new_receiver",
        actionIsPrimary: true
      )
    case .expired:
      return PairingProblemPresentation(
        localizationKey: "pairing.problem.expired",
        actionKey: "pairing.action.refresh_qr",
        actionIsPrimary: false
      )
    case .canceled:
      return PairingProblemPresentation(
        localizationKey: "pairing.problem.canceled",
        actionKey: "pairing.action.refresh_qr",
        actionIsPrimary: false
      )
    case .failed, .superseded, .keyConfirmed:
      return PairingProblemPresentation(
        localizationKey: "pairing.problem.failed",
        actionKey: "pairing.action.refresh_qr",
        actionIsPrimary: false
      )
    }
  }

  var problemLocalizationKey: String {
    problemPresentation.localizationKey
  }
}

extension SenderNameError {
  var localizationKey: String {
    switch self {
    case .empty: return "sender.error.empty"
    case .tooLong: return "sender.error.too_long"
    case .invalidCharacter: return "sender.error.invalid_character"
    case .duplicate: return "sender.error.duplicate"
    case .storage: return "sender.error.storage"
    }
  }
}

extension MainFlowModel {
  var showsHeaderEscapeHatch: Bool {
    guard let mode, let progress else { return false }
    switch progress {
    case .finished(let outcome):
      switch outcome.normalizedProblemOutcome {
      case .enrollmentUnavailable: return true
      case .recoveryUnavailable: return false
      default: return mode == .recoverReceiver
      }
    case .waiting:
      return mode == .recoverReceiver
    default:
      return false
    }
  }

  var problemActionKey: String? {
    guard case .finished(let outcome) = progress else { return nil }
    return outcome.problemPresentation.actionKey
  }

  var showsPrimaryProblemAction: Bool {
    guard case .finished(let outcome) = progress else { return false }
    return outcome.problemPresentation.actionIsPrimary
  }

  var waitingHintKey: String? {
    guard case .waiting = progress else { return nil }
    return mode == .recoverReceiver ? "pairing.hint.recovery" : "pairing.hint.scan"
  }

  var backgroundPairingMode: PairingSlotMode? {
    guard let mode, mode != .enrollment, currentRoute != mode.route, operation != nil else {
      return nil
    }
    return mode
  }

  func formattedCountdown(at date: Date) -> String? {
    countdown?.formatted(at: date)
  }

  func statusText(at date: Date) -> String? {
    guard let progress else { return nil }
    switch progress {
    case .preparing:
      return localization.localized("pairing.stage.preparing_qr")
    case .waiting:
      let formatted = countdown?.formatted(at: date) ?? "00:00"
      return localization.localizedFormat("pairing.stage.waiting", formatted)
    case .confirming:
      return localization.localized("pairing.stage.pairing")
    case .credentialReady:
      return localization.localized("pairing.stage.preparing_receiver")
    case .checking:
      return localization.localized("pairing.stage.checking_registration")
    case .connecting:
      return localization.localized("pairing.stage.connecting")
    case .completed, .recoveryConnected:
      return localization.localized("pairing.stage.complete")
    case .finished(let outcome):
      return localization.localized(outcome.problemPresentation.localizationKey)
    }
  }
}
