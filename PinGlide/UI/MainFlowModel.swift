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
  var deviceEditor: DeviceEditorState?
  var deviceRevealRequest: DeviceRevealRequest?
  var cachedPairingAction: PairingStart?
  private(set) var isMainVisible = false

  @ObservationIgnored var operation: (any PairingOperationHandle)?
  @ObservationIgnored var completedPairingId: String?
  @ObservationIgnored var lastQRMatrix: QrMatrix?
  @ObservationIgnored var startupOperation: (any PairingOperationHandle)?
  @ObservationIgnored var pendingStart: PairingStart?
  @ObservationIgnored var deviceRevealToken = 0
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
    let registrationHandle = client.receiverRegistration()
    registration = registrationHandle.snapshot()
    cachedPairingAction = registrationHandle.pairingAction()
  }

  func attach(route: MainRoute) {
    currentRoute = route
    refreshRegistration()
    syncPairingFromCore(isInitialAttach: true)
  }

  func routeDidChange(_ route: MainRoute) {
    currentRoute = route
    if route != .devices {
      clearDeviceEditor()
    }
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
    if resumeBackgroundPairing(for: .addSender) { return }
    startPairing(mode: .addSender, start: .addSender)
  }

  func startRecoverReceiver() {
    if resumeBackgroundPairing(for: .recoverReceiver) { return }
    startPairing(mode: .recoverReceiver, start: .recoverReceiver)
  }

  func registerNewReceiver() {
    startPairing(mode: .enrollment, start: .fresh)
  }

  func resumeBackgroundPairing() {
    guard let background = backgroundPairingMode else { return }
    _ = resumeBackgroundPairing(for: background)
  }

  func navigateBack() {
    guard let mode, mode.showsBackButton else { return }
    if mode != .recoverReceiver, case .completed = progress, operation != nil {
      finishPairingToDevices()
      return
    }
    if case .finished = progress {
      finishPairingToDevices()
      return
    }
    requestRoute(.devices)
  }

  func performProblemAction() {
    guard case .finished(let outcome) = progress else { return }
    if outcome.normalizedProblemOutcome == .recoveryUnavailable {
      registerNewReceiver()
    } else {
      refreshPairing()
    }
  }

  func refreshPairing() {
    guard let previous = operation else {
      let currentMode = mode ?? .enrollment
      startPairing(
        mode: currentMode,
        start: pendingStart ?? startForMode(currentMode)
      )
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
      operation = nil
      progress = .finished(.failed)
      qr = nil
      clearCountdown()
      completedPairingId = nil
    }
  }

  private func resumeBackgroundPairing(for target: PairingSlotMode) -> Bool {
    guard mode == target, let operation else { return false }
    requestRoute(target.route)
    guard self.operation === operation else { return true }
    apply(operation: operation)
    refreshRegistration()
    return true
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
