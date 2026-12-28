import Foundation
import Observation

@MainActor
@Observable
final class MainFlowModel {
  let client: ReceiverCoreClient
  let localization: LocalizationController
  var registration: RegistrationSnapshot
  var mode: PairingSlotMode?
  var progress: PairingProgress?
  var qr: PairingQr?
  var countdown: PairingCountdown?
  var nameDraft = ""
  var nameError: SenderNameError?
  var currentRoute: MainRoute
  private(set) var isMainVisible = false

  @ObservationIgnored var operation: (any PairingOperationHandle)?
  @ObservationIgnored var completedPairingId: String?
  @ObservationIgnored var lastCoreSeconds: UInt64?
  @ObservationIgnored var lastQRMatrix: QrMatrix?
  @ObservationIgnored let now: @MainActor () -> Date
  @ObservationIgnored var onRouteRequest: ((MainRoute) -> Void)?

  init(
    client: ReceiverCoreClient,
    localization: LocalizationController,
    initialRoute: MainRoute = .welcome,
    now: @escaping @MainActor () -> Date = { Date() }
  ) {
    self.client = client
    self.localization = localization
    self.currentRoute = initialRoute
    self.now = now
    registration = client.receiverRegistration().snapshot()
    client.eventHandler = { [weak self] event in
      self?.handle(event)
    }
  }

  func attach(route: MainRoute) {
    currentRoute = route
    refreshRegistration()
    syncPairingFromCore()
  }

  func routeDidChange(_ route: MainRoute) {
    currentRoute = route
    if isMainVisible {
      refreshPairingState()
    }
  }

  func mainVisibilityDidChange(_ visible: Bool) {
    isMainVisible = visible
    if visible {
      refreshPairingState()
    } else {
      checkRecoveryReconciled()
      if let mode, mode != .recoverReceiver, case .completed = progress, operation != nil {
        finishPairingToDevices()
      }
    }
  }

  func refreshPairingState() {
    refreshRegistration()
    syncPairingFromCore()
    checkRecoveryReconciled()
  }

  // MARK: - Pairing entry points

  func startEnrollment() {
    startPairing(mode: .enrollment, start: .pairOrResume)
  }

  func startAddSender() {
    startPairing(mode: .addSender, start: .addSender)
  }

  func startRecoverReceiver() {
    startPairing(mode: .recoverReceiver, start: .recoverReceiver)
  }

  func registerNewReceiver() {
    startPairing(mode: .enrollment, start: .fresh)
  }

  func navigateBack() {
    guard let mode, mode.showsBackButton else { return }
    if mode != .recoverReceiver, case .completed = progress, operation != nil {
      finishPairingToDevices()
      return
    }
    requestRoute(.devices)
  }

  func performProblemAction() {
    guard case .finished(let outcome) = progress else { return }
    if outcome == .recoveryUnavailable {
      registerNewReceiver()
    } else {
      refreshPairing()
    }
  }

  func refreshPairing() {
    guard let previous = operation else {
      let mode = mode ?? .enrollment
      startPairing(mode: mode, start: startForMode(mode))
      return
    }
    do {
      let refreshed = try client.refreshPairing(previous: previous)
      if let refreshed {
        operation = refreshed
        apply(operation: refreshed)
      } else {
        finishPairingToDevices()
      }
    } catch {
      progress = .finished(.failed)
      qr = nil
      countdown = nil
      lastCoreSeconds = nil
      lastQRMatrix = nil
    }
  }

  // MARK: - Sender naming

  func setNameDraft(_ value: String) {
    guard nameDraft != value else { return }
    nameDraft = value
    if nameError != nil {
      nameError = nil
    }
  }

  func submitSenderName() {
    guard let pairingId = completedPairingId, let mode, mode != .recoverReceiver else {
      return
    }
    do {
      _ = try client.receiverRegistration().renameSender(pairingId: pairingId, name: nameDraft)
      finishPairingToDevices()
    } catch let error as SenderNameError {
      nameError = error
    } catch {
      nameError = .storage
    }
  }
}
