import Foundation

@MainActor
extension MainFlowModel {
  // MARK: - Core synchronization

  func handle(_ event: ReceiverCoreEvent) {
    switch event {
    case .state, .refresh:
      refreshRegistration()
      syncPairingFromCore()
    case .original, .popupUpdate:
      break
    }
  }

  func refreshRegistration() {
    registration = client.receiverRegistration().snapshot()
  }

  func startPairing(mode: PairingSlotMode, start: PairingStart) {
    self.mode = mode
    nameDraft = ""
    nameError = nil
    completedPairingId = nil
    progress = .preparing
    qr = nil
    countdown = nil
    lastCoreSeconds = nil
    lastQRMatrix = nil
    requestRoute(mode.route)
    do {
      let operation = try client.startPairing(start: start)
      self.operation = operation
      apply(operation: operation)
    } catch {
      self.operation = nil
      progress = .finished(.createFailed)
    }
  }

  func startForMode(_ mode: PairingSlotMode) -> PairingStart {
    switch mode {
    case .enrollment: return .pairOrResume
    case .addSender: return .addSender
    case .recoverReceiver: return .recoverReceiver
    }
  }

  func syncPairingFromCore() {
    if let current = client.pairingOperation() {
      if operation == nil && mode == nil {
        switch current.progress() {
        case .preparing, .waiting, .confirming, .credentialReady, .checking, .connecting:
          mode =
            current.recoveringReceiver()
            ? .recoverReceiver : (current.addingSender() ? .addSender : .enrollment)
          operation = current
          apply(operation: current)
        default:
          break
        }
      } else {
        operation = current
        apply(operation: current)
      }
    } else if let current = operation {
      // Core drops `pairing_operation()` after promotion; keep reading the retained handle.
      apply(operation: current)
    }
    checkRecoveryReconciled()
  }

  func apply(operation: any PairingOperationHandle) {
    if mode == nil {
      mode =
        operation.recoveringReceiver()
        ? .recoverReceiver : (operation.addingSender() ? .addSender : .enrollment)
    }
    let newProgress = operation.progress()
    let newQr = operation.qr()
    switch newProgress {
    case .completed(let pairingId):
      handleCompleted(pairingId: pairingId, qr: newQr)
    case .recoveryConnected:
      progress = .recoveryConnected
      qr = newQr
      clearCountdown()
      checkRecoveryReconciled()
    case .finished(let outcome):
      progress = .finished(outcome.normalizedProblemOutcome)
      qr = newQr
      clearCountdown()
      completedPairingId = nil
    default:
      progress = newProgress
      qr = newQr
      updateCountdown(for: newProgress, qr: newQr)
    }
  }

  func handleCompleted(pairingId: String, qr newQr: PairingQr?) {
    let currentMode = mode ?? .enrollment
    if currentMode == .recoverReceiver {
      completedPairingId = pairingId
      progress = .recoveryConnected
      qr = newQr
      clearCountdown()
      checkRecoveryReconciled()
      return
    }
    let presented = isMainVisible && currentRoute == currentMode.route
    if completedPairingId == pairingId, case .completed = progress, presented {
      qr = newQr
      return
    }
    completedPairingId = pairingId
    guard presented else {
      finishPairingToDevices()
      return
    }
    progress = .completed(pairingId: pairingId)
    qr = newQr
    clearCountdown()
    nameDraft = ""
    nameError = nil
  }

  func updateCountdown(for progress: PairingProgress, qr newQr: PairingQr?) {
    guard case .waiting(let seconds) = progress else {
      clearCountdown()
      return
    }
    let rawSeconds = newQr?.remainingSeconds ?? seconds
    let coreSeconds = min(rawSeconds, PairingCountdown.maximumSeconds)
    let matrixChanged = lastQRMatrix != newQr?.matrix
    if countdown == nil || lastCoreSeconds != coreSeconds || matrixChanged {
      countdown = PairingCountdown(seconds: coreSeconds, startedAt: now())
      lastCoreSeconds = coreSeconds
      lastQRMatrix = newQr?.matrix
    }
  }

  func clearCountdown() {
    countdown = nil
    lastCoreSeconds = nil
    lastQRMatrix = nil
  }

  func checkRecoveryReconciled() {
    guard mode == .recoverReceiver, case .recoveryConnected = progress, operation != nil else {
      return
    }
    if client.receiverRegistration().reconciled() {
      finishPairingToDevices()
    }
  }

  func finishPairingToDevices() {
    operation = nil
    mode = nil
    progress = nil
    qr = nil
    clearCountdown()
    completedPairingId = nil
    nameDraft = ""
    nameError = nil
    refreshRegistration()
    requestRoute(.devices)
  }

  func requestRoute(_ route: MainRoute) {
    guard currentRoute != route else { return }
    currentRoute = route
    onRouteRequest?(route)
  }
}
