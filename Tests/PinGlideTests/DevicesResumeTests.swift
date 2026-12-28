import Testing

@testable import PinGlide

@Suite("Main devices background pairing resume")
@MainActor
struct DevicesResumeTests {
  @Test("Background AddSender and RecoverReceiver expose resume banner state without restart")
  func resumeBackgroundPairing() throws {
    for mode in [PairingSlotMode.addSender, .recoverReceiver] {
      let harness = makeTestFlow(route: mode.route)
      let handle = try startVisiblePairing(mode, client: harness.client, flow: harness.flow)
      handle.progressValue = .waiting(seconds: 180)
      handle.qrValue = makeTestQR(remainingSeconds: 180)
      harness.client.emit(.refresh)

      harness.flow.navigateBack()
      #expect(harness.flow.currentRoute == .devices)
      #expect(harness.flow.backgroundPairingMode == mode)

      harness.flow.resumeBackgroundPairing()
      #expect(harness.flow.currentRoute == mode.route)
      #expect(harness.flow.operation === handle)
      #expect(harness.client.startedPairingStarts.count == 1)
    }

    let addHarness = makeTestFlow(route: .addSender)
    let addHandle = try startVisiblePairing(
      .addSender, client: addHarness.client, flow: addHarness.flow)
    addHandle.progressValue = .waiting(seconds: 120)
    addHarness.client.emit(.refresh)
    addHarness.flow.navigateBack()
    addHarness.client.registration.pairingActionValue = .addSender
    addHarness.flow.refreshRegistration()
    addHarness.flow.performDevicesPrimaryAction()
    #expect(addHarness.client.startedPairingStarts == [.addSender])
    #expect(addHarness.flow.operation === addHandle)
    #expect(addHarness.flow.currentRoute == .addSender)
  }

  @Test("Resume view reopens background RecoverReceiver through the coordinator")
  func resumeRecoverReceiverThroughCoordinator() throws {
    let client = FakeReceiverCoreClient()
    client.registration.snapshotValue = RegistrationSnapshot(
      status: .registered,
      pairings: [makeSenderDevice("p1", "Pixel 9 Pro")]
    )
    client.registration.pairingActionValue = .recoverReceiver
    let coordinator = MainRouteCoordinator(
      route: .devices,
      localization: makeTestLocalization(),
      reduceMotion: ControllableReduceMotion(true).makeObserver(),
      client: client
    )
    let flow = try #require(coordinator.flow)
    coordinator.showMain()
    defer { coordinator.closeMain() }

    flow.startRecoverReceiver()
    let handle = try #require(client.pairingOperationHandle)
    handle.progressValue = .waiting(seconds: 200)
    handle.qrValue = makeTestQR(remainingSeconds: 200)
    client.emit(.refresh)
    flow.navigateBack()
    #expect(coordinator.route == .devices)
    #expect(flow.backgroundPairingMode == .recoverReceiver)

    flow.resumeBackgroundPairing()

    #expect(coordinator.route == .recoverReceiver)
    #expect(flow.currentRoute == .recoverReceiver)
    #expect(flow.operation === handle)
    #expect(flow.progress == .waiting(seconds: 200))
    #expect(client.startedPairingStarts == [.recoverReceiver])
  }

  @Test("Primary CTA resumes background RecoverReceiver through the coordinator")
  func primaryActionResumesRecoverReceiverThroughCoordinator() throws {
    let client = FakeReceiverCoreClient()
    client.registration.snapshotValue = RegistrationSnapshot(
      status: .registered,
      pairings: [makeSenderDevice("p1", "Pixel 9 Pro")]
    )
    client.registration.pairingActionValue = .recoverReceiver
    let coordinator = MainRouteCoordinator(
      route: .devices,
      localization: makeTestLocalization(),
      reduceMotion: ControllableReduceMotion(true).makeObserver(),
      client: client
    )
    let flow = try #require(coordinator.flow)
    coordinator.showMain()
    defer { coordinator.closeMain() }

    flow.startRecoverReceiver()
    let handle = try #require(client.pairingOperationHandle)
    handle.progressValue = .waiting(seconds: 150)
    handle.qrValue = makeTestQR(remainingSeconds: 150)
    client.emit(.refresh)
    flow.navigateBack()
    #expect(coordinator.route == .devices)

    flow.performDevicesPrimaryAction()

    #expect(coordinator.route == .recoverReceiver)
    #expect(flow.currentRoute == .recoverReceiver)
    #expect(flow.operation === handle)
    #expect(flow.progress == .waiting(seconds: 150))
    #expect(client.startedPairingStarts == [.recoverReceiver])
  }

  @Test("Resuming reconciled background recovery settles on devices without resurrecting mode")
  func resumeReconciledBackgroundRecovery() throws {
    let client = FakeReceiverCoreClient()
    let coordinator = MainRouteCoordinator(
      route: .recoverReceiver,
      localization: makeTestLocalization(),
      reduceMotion: ControllableReduceMotion(true).makeObserver(),
      client: client
    )
    let flow = try #require(coordinator.flow)
    coordinator.showMain()
    defer { coordinator.closeMain() }

    flow.startRecoverReceiver()
    let handle = try #require(client.pairingOperationHandle)
    handle.progressValue = .waiting(seconds: 200)
    client.emit(.refresh)
    flow.navigateBack()
    #expect(coordinator.route == .devices)

    handle.progressValue = .recoveryConnected
    client.registration.reconciledValue = true
    client.registration.snapshotValue = RegistrationSnapshot(
      status: .registered, pairings: [])
    client.registration.pairingActionValue = .recoverReceiver
    flow.refreshRegistration()
    #expect(flow.backgroundPairingMode == .recoverReceiver)

    flow.resumeBackgroundPairing()

    #expect(coordinator.route == .devices)
    #expect(flow.currentRoute == .devices)
    #expect(flow.operation == nil)
    #expect(flow.mode == nil)
    #expect(flow.progress == nil)
    #expect(flow.backgroundPairingMode == nil)
  }
}
