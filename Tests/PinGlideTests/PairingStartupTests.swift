import Foundation
import Testing

@testable import PinGlide

@Suite("Pairing startup, cold attach, and retry state")
@MainActor
struct PairingStartupTests {
  @Test("Cold attach adopts terminal operations instead of showing preparing forever")
  func coldAttachTerminalOperation() {
    let harness = makeTestFlow(route: .pairing)
    let handle = FakePairingOperationHandle(progress: .finished(.expired))
    harness.client.pairingOperationHandle = handle
    harness.flow.attach(route: .pairing)

    #expect(harness.flow.operation === handle)
    #expect(harness.flow.mode == .enrollment)
    #expect(harness.flow.progress == .finished(.expired))
    #expect(harness.flow.statusText(at: Date()) == "The QR code has expired.")
    #expect(harness.flow.problemActionKey == "pairing.action.refresh_qr")
  }

  @Test("Cold attach keeps a completed operation available for Sender naming")
  func coldAttachCompletedOperation() {
    let harness = makeTestFlow(route: .pairing)
    let handle = FakePairingOperationHandle(progress: .completed(pairingId: "p1"))
    harness.client.pairingOperationHandle = handle
    harness.flow.attach(route: .pairing)
    #expect(harness.flow.progress == .completed(pairingId: "p1"))

    harness.flow.mainVisibilityDidChange(true)
    #expect(harness.flow.progress == .completed(pairingId: "p1"))
    #expect(harness.flow.statusText(at: Date()) == "Pairing complete")

    harness.flow.setNameDraft("Phone")
    harness.flow.submitSenderName()
    #expect(harness.flow.currentRoute == .devices)
    #expect(harness.client.registration.renamedCalls.map(\.name) == ["Phone"])
  }

  @Test("Cold attach adopts RecoveryConnected and completes once reconciled")
  func coldAttachRecoveryConnected() {
    let harness = makeTestFlow(route: .recoverReceiver)
    let handle = FakePairingOperationHandle(
      progress: .recoveryConnected,
      recoveringReceiver: true,
      enrollmentActive: false
    )
    harness.client.pairingOperationHandle = handle
    harness.flow.attach(route: .recoverReceiver)
    #expect(harness.flow.mode == .recoverReceiver)
    #expect(harness.flow.progress == .recoveryConnected)
    #expect(harness.flow.operation === handle)

    harness.client.registration.reconciledValue = true
    harness.client.emit(.refresh)
    #expect(harness.flow.currentRoute == .devices)
    #expect(harness.flow.progress == nil)
  }

  @Test("Reception operation is adopted when Core pairingOperation is unavailable")
  func receptionOperationAdoption() throws {
    let client = FakeReceiverCoreClient()
    client.pairingOperationReturnsNil = true
    let handle = FakePairingOperationHandle(
      progress: .waiting(seconds: 180),
      qr: makeTestQR(remainingSeconds: 180)
    )
    let coordinator = MainRouteCoordinator(
      route: .pairing,
      localization: makeTestLocalization(),
      reduceMotion: ControllableReduceMotion(true).makeObserver(),
      client: client,
      reception: ReceptionStart(startup: .registered, operation: handle)
    )
    let flow = try #require(coordinator.flow)
    #expect(flow.operation === handle)
    #expect(flow.mode == .enrollment)
    #expect(flow.progress == .waiting(seconds: 180))
    #expect(flow.qr == handle.qrValue)
    #expect(client.startedPairingStarts.isEmpty)
  }

  @Test("Pending enrollment resumes through Core when no operation handle is available")
  func pendingEnrollmentResume() throws {
    let enrollmentClient = FakeReceiverCoreClient()
    let enrollmentCoordinator = MainRouteCoordinator(
      route: .pairing,
      localization: makeTestLocalization(),
      reduceMotion: ControllableReduceMotion(true).makeObserver(),
      client: enrollmentClient,
      reception: ReceptionStart(
        startup: .pendingEnrollment(recoveringReceiver: false), operation: nil)
    )
    let enrollmentFlow = try #require(enrollmentCoordinator.flow)
    #expect(enrollmentClient.startedPairingStarts == [.resumePending])
    #expect(enrollmentCoordinator.route == .pairing)
    #expect(enrollmentFlow.mode == .enrollment)
    #expect(enrollmentFlow.operation === enrollmentClient.pairingOperationHandle)

    let recoveryClient = FakeReceiverCoreClient()
    recoveryClient.resumePendingHandle = FakePairingOperationHandle(
      recoveringReceiver: true, enrollmentActive: false)
    let recoveryCoordinator = MainRouteCoordinator(
      route: .recoverReceiver,
      localization: makeTestLocalization(),
      reduceMotion: ControllableReduceMotion(true).makeObserver(),
      client: recoveryClient,
      reception: ReceptionStart(
        startup: .pendingEnrollment(recoveringReceiver: true), operation: nil)
    )
    let recoveryFlow = try #require(recoveryCoordinator.flow)
    #expect(recoveryClient.startedPairingStarts == [.resumePending])
    #expect(recoveryCoordinator.route == .recoverReceiver)
    #expect(recoveryFlow.mode == .recoverReceiver)
  }

  @Test("Failed Register a new Receiver retry keeps the fresh start request")
  func freshRetryAfterStartFailure() {
    let harness = makeTestFlow()
    let client = harness.client
    let flow = harness.flow
    let stale = FakePairingOperationHandle(recoveringReceiver: true, enrollmentActive: false)
    client.pairingOperationHandle = stale
    client.startPairingError = .io(message: "spawn failed")

    flow.registerNewReceiver()
    #expect(flow.currentRoute == .pairing)
    #expect(flow.mode == .enrollment)
    #expect(flow.progress == .finished(.createFailed))
    #expect(flow.operation == nil)
    #expect(client.startedPairingStarts == [.fresh])

    client.emit(.refresh)
    #expect(flow.mode == .enrollment)
    #expect(flow.progress == .finished(.createFailed))
    #expect(flow.operation == nil)

    client.startPairingError = nil
    flow.performProblemAction()
    #expect(client.startedPairingStarts == [.fresh, .fresh])
    #expect(flow.currentRoute == .pairing)
    #expect(flow.mode == .enrollment)
    #expect(flow.progress == .preparing)
    #expect(flow.operation != nil)
  }

  @Test("Refresh failure clears the stale handle so later events cannot clobber it")
  func refreshFailureClearsStaleHandle() throws {
    let harness = makeTestFlow()
    let client = harness.client
    let flow = harness.flow
    let handle = try startVisiblePairing(.enrollment, client: client, flow: flow)
    handle.progressValue = .finished(.expired)
    client.emit(.refresh)
    #expect(flow.progress == .finished(.expired))
    client.refreshError = .io(message: "refresh failed")

    flow.performProblemAction()
    #expect(flow.operation == nil)
    #expect(flow.progress == .finished(.failed))
    #expect(flow.qr == nil)
    #expect(flow.countdown == nil)

    handle.progressValue = .finished(.expired)
    client.emit(.refresh)
    #expect(flow.operation == nil)
    #expect(flow.progress == .finished(.failed))
    #expect(flow.statusText(at: Date()) == "Pairing failed. Please try again.")
  }

  @Test("Countdown never increases for an unchanged QR matrix on clock skew")
  func countdownMonotonicForSameMatrix() throws {
    let clock = TestClock()
    let harness = makeTestFlow(clock: clock)
    let client = harness.client
    let flow = harness.flow
    let handle = try startVisiblePairing(.enrollment, client: client, flow: flow)
    let qr = makeTestQR(remainingSeconds: 320, darkIndices: [1, 2])
    handle.progressValue = .waiting(seconds: 320)
    handle.qrValue = qr
    client.emit(.refresh)
    #expect(flow.formattedCountdown(at: clock.now) == "05:00")

    clock.advance(25)
    #expect(flow.formattedCountdown(at: clock.now) == "04:35")

    let skewed = PairingQr(matrix: qr.matrix, remainingSeconds: 295)
    handle.progressValue = .waiting(seconds: 295)
    handle.qrValue = skewed
    client.emit(.refresh)
    #expect(flow.formattedCountdown(at: clock.now) == "04:35")

    let shorter = PairingQr(matrix: qr.matrix, remainingSeconds: 200)
    handle.progressValue = .waiting(seconds: 200)
    handle.qrValue = shorter
    client.emit(.refresh)
    #expect(flow.formattedCountdown(at: clock.now) == "03:20")
  }

  @Test("Starting a new pairing ignores an unrelated Core handle during re-entrant routing")
  func startPairingReentrancy() throws {
    let client = FakeReceiverCoreClient()
    let coordinator = MainRouteCoordinator(
      route: .welcome,
      localization: makeTestLocalization(),
      reduceMotion: ControllableReduceMotion(true).makeObserver(),
      client: client
    )
    let flow = try #require(coordinator.flow)
    coordinator.showMain()
    let stale = FakePairingOperationHandle(progress: .finished(.expired))
    client.pairingOperationHandle = stale

    flow.startEnrollment()
    let started = try #require(client.pairingOperationHandle)
    #expect(started !== stale)
    #expect(flow.operation === started)
    #expect(flow.progress == .preparing)
    #expect(coordinator.route == .pairing)
  }
}
