struct DeviceEditorState: Equatable, Sendable {
  let pairingId: String
  let needsRepair: Bool
  var draft: String
  var renameError: SenderNameError?
  var deleteError: Bool

  init(pairingId: String, needsRepair: Bool, draft: String) {
    self.pairingId = pairingId
    self.needsRepair = needsRepair
    self.draft = draft
    renameError = nil
    deleteError = false
  }
}

struct DeviceRevealRequest: Equatable, Sendable {
  let pairingId: String
  let token: Int
}

struct DevicesEmptyState: Equatable, Sendable {
  let messageKey: String
  let isError: Bool
}

@MainActor
extension MainFlowModel {
  var visibleSenders: [SenderDevice] {
    registration.status == .registered ? registration.pairings : []
  }

  var devicesEmptyState: DevicesEmptyState? {
    switch registration.status {
    case .registered:
      guard registration.pairings.isEmpty else { return nil }
      return DevicesEmptyState(messageKey: "receiver.empty", isError: false)
    case .revoked:
      return DevicesEmptyState(messageKey: "receiver.revoked", isError: true)
    case .missingCredential:
      return DevicesEmptyState(messageKey: "receiver.missing_credential", isError: true)
    case .malformed, .unavailable:
      return DevicesEmptyState(messageKey: "receiver.malformed", isError: true)
    case .unregistered:
      return DevicesEmptyState(messageKey: "receiver.empty", isError: false)
    }
  }

  var devicesPrimaryActionTitleKey: String {
    registration.status == .unavailable ? "main.retry" : "main.pair_new_device"
  }

  var isDevicesPrimaryActionEnabled: Bool {
    registration.status == .unavailable || cachedPairingAction != nil
  }

  func toggleExpandedSender(_ pairingId: String) {
    if deviceEditor?.pairingId == pairingId {
      clearDeviceEditor()
      return
    }
    guard let device = visibleSenders.first(where: { $0.pairingId == pairingId }) else { return }
    deviceEditor = DeviceEditorState(
      pairingId: pairingId,
      needsRepair: device.needsRepair,
      draft: device.name
    )
    requestDeviceReveal(for: pairingId)
  }

  func collapseExpandedSender() {
    clearDeviceEditor()
  }

  func setExpandedSenderDraft(_ value: String) {
    guard var editor = deviceEditor, editor.draft != value else { return }
    editor.draft = value
    if editor.renameError != nil {
      editor.renameError = nil
    }
    deviceEditor = editor
  }

  func saveExpandedSenderName() {
    guard let editor = deviceEditor,
      let device = visibleSenders.first(where: { $0.pairingId == editor.pairingId }),
      !device.needsRepair
    else { return }
    do {
      _ = try client.receiverRegistration().renameSender(
        pairingId: editor.pairingId,
        name: editor.draft
      )
      clearDeviceEditor()
      refreshRegistration()
    } catch let error as SenderNameError {
      updateExpandedSenderError(pairingId: editor.pairingId, error: error)
    } catch {
      updateExpandedSenderError(pairingId: editor.pairingId, error: .storage)
    }
  }

  func deleteExpandedUnreadableSender() {
    guard let editor = deviceEditor,
      let device = visibleSenders.first(where: { $0.pairingId == editor.pairingId }),
      device.needsRepair
    else { return }
    do {
      try client.receiverRegistration().deleteUnreadablePairing(pairingId: editor.pairingId)
      clearDeviceEditor()
      refreshRegistration()
    } catch {
      updateExpandedSenderError(pairingId: editor.pairingId, deleteFailed: true)
    }
  }

  func performDevicesPrimaryAction() {
    clearDeviceEditor()
    refreshRegistration()
    if registration.status == .unavailable {
      retryRegistration()
      return
    }
    guard let action = cachedPairingAction else { return }
    startDevicesAction(action)
  }

  func retryRegistration() {
    do {
      let reception = try client.startReceiver()
      if let started = reception.operation {
        startupOperation = nil
        pendingStart = nil
        completedPairingId = nil
        nameDraft = ""
        nameError = nil
        progress = nil
        qr = nil
        clearCountdown()
        refreshRegistration()
        let resolvedMode = started.pairingMode
        mode = resolvedMode
        operation = started
        requestRoute(resolvedMode.route)
        guard self.operation === started else { return }
        apply(operation: started)
        return
      }
      if case .pendingEnrollment(let recovering) = reception.startup {
        startPairing(
          mode: recovering ? .recoverReceiver : .enrollment,
          start: .resumePending
        )
        return
      }
      refreshRegistration()
      if reception.startup == .unregistered, registration.status == .unregistered {
        requestRoute(.welcome)
      }
    } catch {
      refreshRegistration()
    }
  }

  func reconcileExpandedSender() {
    guard let editor = deviceEditor else { return }
    guard registration.status == .registered,
      let device = registration.pairings.first(where: { $0.pairingId == editor.pairingId }),
      device.needsRepair == editor.needsRepair
    else {
      clearDeviceEditor()
      return
    }
  }

  func clearDeviceEditor() {
    deviceEditor = nil
    deviceRevealRequest = nil
  }

  private func startDevicesAction(_ start: PairingStart) {
    switch start {
    case .addSender:
      startAddSender()
    case .recoverReceiver:
      startRecoverReceiver()
    case .fresh:
      registerNewReceiver()
    case .pairOrResume:
      startEnrollment()
    case .resumePending:
      startPairing(mode: .enrollment, start: .resumePending)
    case .startupUnavailable:
      retryRegistration()
    }
  }

  private func updateExpandedSenderError(pairingId: String, error: SenderNameError) {
    guard var editor = deviceEditor, editor.pairingId == pairingId else { return }
    editor.renameError = error
    deviceEditor = editor
    requestDeviceReveal(for: pairingId)
  }

  private func updateExpandedSenderError(pairingId: String, deleteFailed: Bool) {
    guard var editor = deviceEditor, editor.pairingId == pairingId else { return }
    editor.deleteError = deleteFailed
    deviceEditor = editor
    requestDeviceReveal(for: pairingId)
  }

  private func requestDeviceReveal(for pairingId: String) {
    deviceRevealToken += 1
    deviceRevealRequest = DeviceRevealRequest(pairingId: pairingId, token: deviceRevealToken)
  }
}
