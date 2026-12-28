import Foundation
import Testing

@testable import PinGlide

@Suite("Pairing flow stages and naming")
@MainActor
struct PairingFlowTests {
  @Test("Get started starts Enrollment with pairOrResume and renders preparing")
  func welcomeStartsEnrollment() throws {
    let harness = makeTestFlow()
    let client = harness.client
    let flow = harness.flow
    flow.mainVisibilityDidChange(true)
    flow.startEnrollment()

    #expect(flow.currentRoute == .pairing)
    #expect(flow.mode == .enrollment)
    #expect(client.startedPairingStarts == [.pairOrResume])
    #expect(flow.progress == .preparing)
    #expect(flow.showsHeaderEscapeHatch == false)
    #expect(PairingSlotMode.enrollment.showsBackButton == false)
    #expect(flow.statusText(at: Date()) == "Preparing QR code…")
  }

  @Test("All loading progress stages map to their localized status line")
  func loadingStages() throws {
    let harness = makeTestFlow()
    let client = harness.client
    let flow = harness.flow
    let handle = try startVisiblePairing(.enrollment, client: client, flow: flow)
    let expectations: [(PairingProgress, String)] = [
      (.preparing, "Preparing QR code…"),
      (.confirming, "Pairing…"),
      (.credentialReady, "Preparing the Receiver…"),
      (.checking, "Checking the registration result…"),
      (.connecting, "Connecting to the delivery service…"),
    ]
    for (progress, text) in expectations {
      handle.progressValue = progress
      client.emit(.refresh)
      #expect(flow.progress == progress)
      #expect(flow.statusText(at: Date()) == text)
    }
  }

  @Test("Waiting renders Core's QR matrix with a live countdown capped at five minutes")
  func waitingQrAndCountdown() throws {
    let clock = TestClock()
    let harness = makeTestFlow(clock: clock)
    let client = harness.client
    let flow = harness.flow
    let handle = try startVisiblePairing(.enrollment, client: client, flow: flow)
    let qr = makeTestQR(remainingSeconds: 320)
    handle.progressValue = .waiting(seconds: 320)
    handle.qrValue = qr
    client.emit(.refresh)

    #expect(flow.qr == qr)
    #expect(flow.formattedCountdown(at: clock.now) == "05:00")
    #expect(flow.statusText(at: clock.now) == "Waiting for scan · 05:00")
    #expect(flow.waitingHintKey == "pairing.hint.scan")

    clock.advance(2)
    #expect(flow.formattedCountdown(at: clock.now) == "04:58")
    #expect(flow.statusText(at: clock.now) == "Waiting for scan · 04:58")

    handle.qrValue = makeTestQR(remainingSeconds: 60, darkIndices: [3, 4])
    client.emit(.refresh)
    #expect(flow.formattedCountdown(at: clock.now) == "01:00")
  }

  @Test("Repeated waiting refreshes with unchanged Core seconds keep ticking locally")
  func waitingRepeatedRefreshKeepsTicking() throws {
    let clock = TestClock()
    let harness = makeTestFlow(clock: clock)
    let client = harness.client
    let flow = harness.flow
    let handle = try startVisiblePairing(.enrollment, client: client, flow: flow)
    let qr = makeTestQR(remainingSeconds: 120)
    handle.progressValue = .waiting(seconds: 120)
    handle.qrValue = qr
    client.emit(.refresh)
    clock.advance(5)
    client.emit(.refresh)
    #expect(flow.formattedCountdown(at: clock.now) == "01:55")
  }

  @Test("Completed shows the Sender naming form and keeps focus-relevant state on error")
  func completedNamingValidation() throws {
    let harness = makeTestFlow()
    let client = harness.client
    let flow = harness.flow
    let handle = try startVisiblePairing(.enrollment, client: client, flow: flow)
    handle.progressValue = .completed(pairingId: "pairing-1")
    client.emit(.refresh)
    #expect(flow.progress == .completed(pairingId: "pairing-1"))
    #expect(flow.statusText(at: Date()) == "Pairing complete")

    client.registration.setRenameHandler { _, _ in throw SenderNameError.duplicate }
    flow.setNameDraft("Pixel 9 Pro")
    flow.submitSenderName()

    #expect(flow.nameError == .duplicate)
    #expect(flow.nameDraft == "Pixel 9 Pro")
    #expect(flow.progress == .completed(pairingId: "pairing-1"))
    #expect(client.registration.renamedCalls.map(\.pairingId) == ["pairing-1"])
    #expect(client.registration.renamedCalls.map(\.name) == ["Pixel 9 Pro"])

    flow.setNameDraft("Pixel 9 Pro ")
    #expect(flow.nameError == nil)
    client.registration.setRenameHandler { _, name in
      name.trimmingCharacters(in: .whitespaces)
    }
    flow.submitSenderName()
    #expect(flow.nameError == nil)
    #expect(flow.currentRoute == .devices)
    #expect(flow.mode == nil)
    #expect(flow.progress == nil)
    #expect(client.registration.renamedCalls.last?.name == "Pixel 9 Pro ")
  }

  @Test("Sender name errors map to localized inline messages and non-Core failures store")
  func senderNameErrorMessages() throws {
    let harness = makeTestFlow()
    let client = harness.client
    let flow = harness.flow
    let handle = try startVisiblePairing(.enrollment, client: client, flow: flow)
    handle.progressValue = .completed(pairingId: "pairing-1")
    client.emit(.refresh)
    let cases: [(SenderNameError, String)] = [
      (.empty, "Enter a device name."),
      (.tooLong, "Device name must be 40 characters or fewer."),
      (.invalidCharacter, "Device name contains invalid characters."),
      (.duplicate, "A device with this name already exists."),
      (.storage, "Could not save the device name. Try again."),
    ]
    for (error, message) in cases {
      client.registration.setRenameHandler { _, _ in throw error }
      flow.setNameDraft("Candidate \(error)")
      flow.submitSenderName()
      #expect(flow.nameError == error)
      let key = error.localizationKey
      #expect(flow.localization.localized(key) == message)
    }
    client.registration.setRenameHandler { _, _ in throw CoreError.io(message: "disk") }
    flow.submitSenderName()
    #expect(flow.nameError == .storage)
  }

  @Test("Start failure and every terminal outcome render a problem state")
  func terminalProblems() throws {
    let harness = makeTestFlow()
    let client = harness.client
    let flow = harness.flow
    client.startPairingError = .io(message: "spawn failed")
    flow.startEnrollment()
    #expect(flow.progress == .finished(.createFailed))
    #expect(flow.statusText(at: Date()) == "Could not prepare the pairing QR code.")
    #expect(flow.problemActionKey == "pairing.action.refresh_qr")
    client.startPairingError = nil

    let outcomes: [(PairingOutcome, String)] = [
      (.createFailed, "Could not prepare the pairing QR code."),
      (.expired, "The QR code has expired."),
      (.canceled, "Pairing was canceled."),
      (.failed, "Pairing failed. Please try again."),
      (.enrollmentUnavailable, "Could not verify the local registration state."),
      (.recoveryUnavailable, "This Receiver cannot be recovered."),
    ]
    for (outcome, expectedStatus) in outcomes {
      let harness = makeTestFlow()
      let freshClient = harness.client
      let freshFlow = harness.flow
      let handle = try startVisiblePairing(.enrollment, client: freshClient, flow: freshFlow)
      handle.progressValue = .finished(outcome)
      freshClient.emit(.refresh)
      #expect(freshFlow.progress == .finished(outcome))
      #expect(freshFlow.statusText(at: Date()) == expectedStatus)
      #expect(freshFlow.problemActionKey != nil)
      #expect(freshFlow.showsPrimaryProblemAction == (outcome == .recoveryUnavailable))
    }
  }

  @Test("Refresh QR code calls Core.refreshPairing and adopts the refreshed operation")
  func refreshQRCode() throws {
    let clock = TestClock()
    let harness = makeTestFlow(clock: clock)
    let client = harness.client
    let flow = harness.flow
    let handle = try startVisiblePairing(.enrollment, client: client, flow: flow)
    handle.progressValue = .finished(.expired)
    client.emit(.refresh)
    let refreshed = FakePairingOperationHandle(
      progress: .waiting(seconds: 120),
      qr: makeTestQR(remainingSeconds: 120)
    )
    client.pairingOperationHandle = refreshed
    flow.performProblemAction()

    #expect(client.refreshPrevious.count == 1)
    #expect(client.refreshPrevious.first === handle)
    #expect(flow.progress == .waiting(seconds: 120))
    #expect(flow.formattedCountdown(at: clock.now) == "02:00")
  }

  @Test("Refresh returning nil leaves pairing and returns to Main")
  func refreshReturnsNil() throws {
    let harness = makeTestFlow()
    let client = harness.client
    let flow = harness.flow
    let handle = try startVisiblePairing(.enrollment, client: client, flow: flow)
    handle.progressValue = .finished(.enrollmentUnavailable)
    client.emit(.refresh)
    client.refreshReturnsNil = true
    flow.performProblemAction()
    #expect(flow.currentRoute == .devices)
    #expect(flow.mode == nil)
    #expect(flow.progress == nil)
  }

  @Test("EnrollmentUnavailable offers Try again and the header escape hatch")
  func enrollmentUnavailableEscape() throws {
    let harness = makeTestFlow()
    let client = harness.client
    let flow = harness.flow
    let handle = try startVisiblePairing(.addSender, client: client, flow: flow)
    handle.progressValue = .finished(.enrollmentUnavailable)
    client.emit(.refresh)

    #expect(flow.problemActionKey == "pairing.action.try_again")
    #expect(flow.showsHeaderEscapeHatch)
    #expect(flow.showsPrimaryProblemAction == false)

    flow.performProblemAction()
    #expect(client.refreshPrevious.count == 1)
    flow.registerNewReceiver()
    #expect(client.startedPairingStarts.last == .fresh)
    #expect(flow.mode == .enrollment)
    #expect(flow.currentRoute == .pairing)
  }

  @Test("RecoveryUnavailable promotes Register a new Receiver to the primary action")
  func recoveryUnavailableEscape() throws {
    let harness = makeTestFlow()
    let client = harness.client
    let flow = harness.flow
    let handle = try startVisiblePairing(.recoverReceiver, client: client, flow: flow)
    handle.progressValue = .finished(.recoveryUnavailable)
    client.emit(.refresh)

    #expect(flow.showsHeaderEscapeHatch == false)
    #expect(flow.showsPrimaryProblemAction)
    #expect(flow.problemActionKey == "pairing.register_new_receiver")
    #expect(flow.statusText(at: Date()) == "This Receiver cannot be recovered.")

    flow.performProblemAction()
    #expect(client.startedPairingStarts == [.recoverReceiver, .fresh])
    #expect(flow.mode == .enrollment)
    #expect(flow.currentRoute == .pairing)
  }
}
