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
    let handle = client.receiverRegistration()
    registration = handle.snapshot()
    cachedPairingAction = handle.pairingAction()
    reconcileExpandedSender()
  }

  func prepareStartup(_ reception: ReceptionStart?) {
    guard let reception else { return }
    if let operation = reception.operation {
      startupOperation = operation
      return
    }
    guard mode == nil, operation == nil, client.pairingOperation() == nil else { return }
    if case .pendingEnrollment(let recovering) = reception.startup {
      startPairing(
        mode: recovering ? .recoverReceiver : .enrollment,
        start: .resumePending,
        initial: true
      )
    }
  }

  func startPairing(mode: PairingSlotMode, start: PairingStart, initial: Bool = false) {
    self.mode = mode
    startupOperation = nil
    pendingStart = start
    completedPairingId = nil
    nameDraft = ""
    nameError = nil
    operation = nil
    progress = .preparing
    qr = nil
    clearCountdown()
    do {
      let started = try client.startPairing(start: start)
      let resolvedMode = started.pairingMode
      self.mode = resolvedMode
      pendingStart = nil
      operation = started
      requestRoute(resolvedMode.route)
      guard self.operation === started else { return }
      apply(operation: started, initial: initial)
    } catch {
      operation = nil
      progress = .finished(.createFailed)
      requestRoute(mode.route)
    }
  }

  func startForMode(_ mode: PairingSlotMode) -> PairingStart {
    switch mode {
    case .enrollment: return .pairOrResume
    case .addSender: return .addSender
    case .recoverReceiver: return .recoverReceiver
    }
  }

  func syncPairingFromCore(isInitialAttach: Bool = false) {
    if let current = operation {
      apply(operation: current, initial: isInitialAttach)
    } else if mode == nil, let current = client.pairingOperation() ?? startupOperation {
      startupOperation = nil
      operation = current
      mode = current.pairingMode
      apply(operation: current, initial: isInitialAttach)
    }
    checkRecoveryReconciled()
  }

  func apply(operation: any PairingOperationHandle, initial: Bool = false) {
    if mode == nil {
      mode = operation.pairingMode
    }
    let newProgress = operation.progress()
    let newQr = operation.qr()
    switch newProgress {
    case .completed(let pairingId):
      handleCompleted(pairingId: pairingId, qr: newQr, initial: initial)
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

  func handleCompleted(pairingId: String, qr newQr: PairingQr?, initial: Bool) {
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
    let canPresent = presented || (initial && currentRoute == currentMode.route)
    if completedPairingId == pairingId, case .completed = progress, canPresent {
      qr = newQr
      return
    }
    completedPairingId = pairingId
    guard canPresent else {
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
    let now = self.now()
    let matrixChanged = lastQRMatrix != newQr?.matrix
    if countdown == nil || matrixChanged {
      countdown = PairingCountdown(seconds: coreSeconds, startedAt: now)
      lastQRMatrix = newQr?.matrix
      return
    }
    let currentRemaining = countdown?.remaining(at: now) ?? 0
    if coreSeconds < currentRemaining {
      countdown = PairingCountdown(seconds: coreSeconds, startedAt: now)
    }
  }

  func clearCountdown() {
    countdown = nil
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
    startupOperation = nil
    pendingStart = nil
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
