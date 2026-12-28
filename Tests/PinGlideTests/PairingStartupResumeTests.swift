import Testing

@testable import PinGlide

@Suite("Pending enrollment startup resume edge cases")
@MainActor
struct PairingStartupResumeTests {
  @Test("Already-completed pending enrollment keeps Sender naming instead of finishing hidden")
  func pendingEnrollmentCompletedResume() throws {
    let client = FakeReceiverCoreClient()
    let completed = FakePairingOperationHandle(progress: .completed(pairingId: "p8"))
    client.resumePendingHandle = completed
    let coordinator = MainRouteCoordinator(
      route: .pairing,
      localization: makeTestLocalization(),
      reduceMotion: ControllableReduceMotion(true).makeObserver(),
      client: client,
      reception: ReceptionStart(
        startup: .pendingEnrollment(recoveringReceiver: false), operation: nil)
    )
    let flow = try #require(coordinator.flow)
    #expect(client.startedPairingStarts == [.resumePending])
    #expect(coordinator.route == .pairing)
    #expect(flow.mode == .enrollment)
    #expect(flow.operation === completed)
    #expect(flow.progress == .completed(pairingId: "p8"))

    coordinator.showMain()
    #expect(coordinator.route == .pairing)
    #expect(flow.progress == .completed(pairingId: "p8"))
  }

  @Test("Already-reconciled pending recovery resume returns to devices")
  func pendingRecoveryResumeReconciled() throws {
    let client = FakeReceiverCoreClient()
    let handle = FakePairingOperationHandle(
      progress: .recoveryConnected,
      recoveringReceiver: true,
      enrollmentActive: false
    )
    client.resumePendingHandle = handle
    client.registration.reconciledValue = true
    let coordinator = MainRouteCoordinator(
      route: .recoverReceiver,
      localization: makeTestLocalization(),
      reduceMotion: ControllableReduceMotion(true).makeObserver(),
      client: client,
      reception: ReceptionStart(
        startup: .pendingEnrollment(recoveringReceiver: true), operation: nil)
    )
    let flow = try #require(coordinator.flow)
    #expect(client.startedPairingStarts == [.resumePending])
    #expect(coordinator.route == .devices)
    #expect(flow.currentRoute == .devices)
    #expect(flow.mode == nil)
    #expect(flow.progress == nil)
  }

  @Test("Unreconciled pending recovery resume stays on RecoveryConnected")
  func pendingRecoveryResumeAwaitingReconciliation() throws {
    let client = FakeReceiverCoreClient()
    let handle = FakePairingOperationHandle(
      progress: .recoveryConnected,
      recoveringReceiver: true,
      enrollmentActive: false
    )
    client.resumePendingHandle = handle
    let coordinator = MainRouteCoordinator(
      route: .recoverReceiver,
      localization: makeTestLocalization(),
      reduceMotion: ControllableReduceMotion(true).makeObserver(),
      client: client,
      reception: ReceptionStart(
        startup: .pendingEnrollment(recoveringReceiver: true), operation: nil)
    )
    let flow = try #require(coordinator.flow)
    #expect(coordinator.route == .recoverReceiver)
    #expect(flow.mode == .recoverReceiver)
    #expect(flow.progress == .recoveryConnected)
    #expect(flow.operation === handle)

    coordinator.showMain()
    #expect(coordinator.route == .recoverReceiver)
    #expect(flow.progress == .recoveryConnected)
  }
}
