import Foundation
import Testing

@testable import PinGlide

@Suite("Pairing recovery and coordinator integration")
@MainActor
struct PairingRecoveryAndCoordinatorTests {
  @Test("RecoveryConnected skips naming and returns automatically once reconciled")
  func recoveryConnectedReconciliation() throws {
    let harness = makeTestFlow(route: .recoverReceiver)
    let client = harness.client
    let flow = harness.flow
    let handle = try startVisiblePairing(.recoverReceiver, client: client, flow: flow)
    handle.progressValue = .recoveryConnected
    client.emit(.refresh)

    #expect(flow.progress == .recoveryConnected)
    #expect(flow.currentRoute == .recoverReceiver)
    #expect(flow.statusText(at: Date()) == "Pairing complete")
    #expect(client.registration.renamedCalls.isEmpty)

    client.registration.reconciledValue = true
    client.emit(.refresh)
    #expect(flow.currentRoute == .devices)
    #expect(flow.mode == nil)
    #expect(flow.progress == nil)
    #expect(client.registration.renamedCalls.isEmpty)
  }

  @Test("RecoveryConnected returns immediately when reconciliation already completed")
  func recoveryAlreadyReconciled() throws {
    let harness = makeTestFlow(route: .recoverReceiver)
    let client = harness.client
    let flow = harness.flow
    let handle = try startVisiblePairing(.recoverReceiver, client: client, flow: flow)
    client.registration.reconciledValue = true
    handle.progressValue = .recoveryConnected
    client.emit(.refresh)

    #expect(flow.currentRoute == .devices)
    #expect(flow.mode == nil)
    #expect(flow.progress == nil)
  }

  @Test("RecoveryConnected while Main is closed still returns to Main after reconciliation")
  func recoveryReconciliationWhileHidden() throws {
    let harness = makeTestFlow(route: .recoverReceiver)
    let client = harness.client
    let flow = harness.flow
    let handle = try startVisiblePairing(.recoverReceiver, client: client, flow: flow)
    flow.mainVisibilityDidChange(false)
    handle.progressValue = .recoveryConnected
    client.emit(.refresh)
    #expect(flow.currentRoute == .recoverReceiver)
    #expect(flow.mode == .recoverReceiver)

    client.registration.reconciledValue = true
    client.emit(.state(Snapshot(delivery: .ready, pairing: nil)))
    #expect(flow.currentRoute == .devices)
    #expect(flow.mode == nil)
  }

  @Test("Retained operation handle still completes when Core stops returning pairingOperation")
  func retainedHandleAfterPromotion() throws {
    let harness = makeTestFlow()
    let client = harness.client
    let flow = harness.flow
    let handle = try startVisiblePairing(.enrollment, client: client, flow: flow)
    handle.progressValue = .waiting(seconds: 60)
    handle.qrValue = makeTestQR(remainingSeconds: 60)
    client.emit(.refresh)
    flow.mainVisibilityDidChange(false)
    client.pairingOperationReturnsNil = true

    handle.progressValue = .completed(pairingId: "p6")
    client.emit(.refresh)
    #expect(flow.currentRoute == .devices)
    #expect(flow.mode == nil)
    #expect(flow.progress == nil)
  }

  @Test("Retained RecoveryConnected operation returns to Main after reconciliation")
  func retainedRecoveryHandle() throws {
    let harness = makeTestFlow(route: .recoverReceiver)
    let client = harness.client
    let flow = harness.flow
    let handle = try startVisiblePairing(.recoverReceiver, client: client, flow: flow)
    client.pairingOperationReturnsNil = true
    handle.progressValue = .recoveryConnected
    client.emit(.refresh)
    #expect(flow.progress == .recoveryConnected)
    #expect(flow.currentRoute == .recoverReceiver)

    client.registration.reconciledValue = true
    client.emit(.refresh)
    #expect(flow.currentRoute == .devices)
    #expect(flow.mode == nil)
  }

  @Test("Coordinator registers the flow as Core event handler and routes on frames")
  func coordinatorIntegration() throws {
    let client = FakeReceiverCoreClient()
    let localization = makeTestLocalization()
    let coordinator = MainRouteCoordinator(
      route: .welcome,
      localization: localization,
      reduceMotion: ControllableReduceMotion(true).makeObserver(),
      client: client
    )
    let flow = try #require(coordinator.flow)
    #expect(client.eventHandler != nil)

    coordinator.showMain()
    flow.startEnrollment()
    #expect(coordinator.route == .pairing)
    let handle = try #require(client.pairingOperationHandle)
    handle.progressValue = .waiting(seconds: 200)
    handle.qrValue = makeTestQR(remainingSeconds: 200)
    client.emit(.refresh)
    #expect(flow.progress == .waiting(seconds: 200))

    coordinator.closeMain()
    #expect(flow.isMainVisible == false)
    #expect(flow.operation === handle)
    handle.progressValue = .checking
    client.emit(.refresh)
    coordinator.showMain()
    #expect(coordinator.route == .pairing)
    #expect(flow.progress == .checking)
  }
}
