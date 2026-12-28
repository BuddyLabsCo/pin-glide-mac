import Testing

@testable import PinGlide

@Suite("Pairing resume and close/reopen continuity")
@MainActor
struct PairingResumeTests {
  @Test("Add a device resumes the active background operation instead of restarting Core")
  func resumeAddSenderAfterBack() throws {
    let clock = TestClock()
    let harness = makeTestFlow(route: .addSender, clock: clock)
    let client = harness.client
    let flow = harness.flow
    let handle = try startVisiblePairing(.addSender, client: client, flow: flow)
    let qr = makeTestQR(remainingSeconds: 180)
    handle.progressValue = .waiting(seconds: 180)
    handle.qrValue = qr
    client.emit(.refresh)
    clock.advance(5)

    flow.navigateBack()
    #expect(flow.currentRoute == .devices)
    #expect(flow.backgroundPairingMode == .addSender)

    flow.startAddSender()
    #expect(flow.currentRoute == .addSender)
    #expect(flow.mode == .addSender)
    #expect(flow.operation === handle)
    #expect(flow.progress == .waiting(seconds: 180))
    #expect(flow.qr == qr)
    #expect(flow.formattedCountdown(at: clock.now) == "02:55")
    #expect(client.startedPairingStarts == [.addSender])
  }

  @Test("Recover Receiver resumes the active background operation instead of restarting Core")
  func resumeRecoverReceiverAfterBack() throws {
    let harness = makeTestFlow(route: .recoverReceiver)
    let client = harness.client
    let flow = harness.flow
    let handle = try startVisiblePairing(.recoverReceiver, client: client, flow: flow)
    let qr = makeTestQR(remainingSeconds: 240)
    handle.progressValue = .waiting(seconds: 240)
    handle.qrValue = qr
    client.emit(.refresh)

    flow.navigateBack()
    #expect(flow.backgroundPairingMode == .recoverReceiver)

    flow.startRecoverReceiver()
    #expect(flow.currentRoute == .recoverReceiver)
    #expect(flow.mode == .recoverReceiver)
    #expect(flow.operation === handle)
    #expect(flow.progress == .waiting(seconds: 240))
    #expect(flow.qr == qr)
    #expect(flow.waitingHintKey == "pairing.hint.recovery")
    #expect(client.startedPairingStarts == [.recoverReceiver])
  }

  @Test("Back from a terminal problem screen clears the dead operation")
  func backFromTerminalProblemClearsOperation() throws {
    let harness = makeTestFlow(route: .addSender)
    let client = harness.client
    let flow = harness.flow
    let handle = try startVisiblePairing(.addSender, client: client, flow: flow)
    handle.progressValue = .finished(.expired)
    client.emit(.refresh)
    #expect(flow.progress == .finished(.expired))

    flow.navigateBack()
    #expect(flow.currentRoute == .devices)
    #expect(flow.mode == nil)
    #expect(flow.operation == nil)
    #expect(flow.progress == nil)
    #expect(flow.backgroundPairingMode == nil)

    flow.startAddSender()
    #expect(flow.currentRoute == .addSender)
    #expect(flow.mode == .addSender)
    #expect(flow.operation !== handle)
    #expect(client.startedPairingStarts == [.addSender, .addSender])
  }

  @Test("Reopening Main restores an active background Add a device view")
  func coordinatorReopenRestoresBackgroundAddSender() throws {
    let client = FakeReceiverCoreClient()
    let localization = makeTestLocalization()
    let coordinator = MainRouteCoordinator(
      route: .addSender,
      localization: localization,
      reduceMotion: ControllableReduceMotion(true).makeObserver(),
      client: client
    )
    let flow = try #require(coordinator.flow)
    coordinator.showMain()
    flow.startAddSender()
    let handle = try #require(client.pairingOperationHandle)
    handle.progressValue = .waiting(seconds: 200)
    handle.qrValue = makeTestQR(remainingSeconds: 200)
    client.emit(.refresh)

    flow.navigateBack()
    #expect(coordinator.route == .devices)
    coordinator.closeMain()
    #expect(!flow.isMainVisible)
    handle.progressValue = .confirming
    client.emit(.refresh)

    coordinator.showMain()
    #expect(coordinator.route == .addSender)
    #expect(flow.currentRoute == .addSender)
    #expect(flow.progress == .confirming)
    #expect(flow.operation === handle)
    #expect(client.startedPairingStarts == [.addSender])
  }

  @Test("Closing and reopening Main during Add a device preserves live progress")
  func closeAndReopenAddSender() throws {
    let client = FakeReceiverCoreClient()
    let coordinator = MainRouteCoordinator(
      route: .addSender,
      localization: makeTestLocalization(),
      reduceMotion: ControllableReduceMotion(true).makeObserver(),
      client: client
    )
    let flow = try #require(coordinator.flow)
    coordinator.showMain()
    flow.startAddSender()
    let handle = try #require(client.pairingOperationHandle)
    handle.progressValue = .waiting(seconds: 190)
    handle.qrValue = makeTestQR(remainingSeconds: 190)
    client.emit(.refresh)
    coordinator.closeMain()
    #expect(!flow.isMainVisible)

    handle.progressValue = .checking
    client.emit(.refresh)
    coordinator.showMain()
    #expect(coordinator.route == .addSender)
    #expect(flow.progress == .checking)
    #expect(flow.operation === handle)
    #expect(client.startedPairingStarts == [.addSender])
  }

  @Test("Closing and reopening Main during Recovery preserves live progress")
  func closeAndReopenRecoverReceiver() throws {
    let client = FakeReceiverCoreClient()
    let coordinator = MainRouteCoordinator(
      route: .recoverReceiver,
      localization: makeTestLocalization(),
      reduceMotion: ControllableReduceMotion(true).makeObserver(),
      client: client
    )
    let flow = try #require(coordinator.flow)
    coordinator.showMain()
    flow.startRecoverReceiver()
    let handle = try #require(client.pairingOperationHandle)
    handle.progressValue = .waiting(seconds: 220)
    handle.qrValue = makeTestQR(remainingSeconds: 220)
    client.emit(.refresh)
    coordinator.closeMain()
    #expect(!flow.isMainVisible)

    handle.progressValue = .recoveryConnected
    client.emit(.refresh)
    coordinator.showMain()
    #expect(coordinator.route == .recoverReceiver)
    #expect(flow.progress == .recoveryConnected)
    #expect(flow.operation === handle)
    #expect(client.startedPairingStarts == [.recoverReceiver])
  }
}
