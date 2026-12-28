import Testing

@testable import PinGlide

@Suite("Main devices registration retry")
@MainActor
struct DevicesRetryTests {
  @Test("Unavailable retry re-evaluates Core storage and adopts pending enrollment")
  func unavailableRetry() {
    let harness = makeDevicesTestFlow(status: .unavailable, action: .startupUnavailable)
    harness.flow.performDevicesPrimaryAction()
    #expect(harness.client.startReceiverCount == 1)
    #expect(harness.client.startedPairingStarts.isEmpty)
    #expect(harness.flow.currentRoute == .devices)

    let pendingHarness = makeDevicesTestFlow(status: .unavailable, action: .startupUnavailable)
    pendingHarness.client.startReceiverResult = ReceptionStart(
      startup: .pendingEnrollment(recoveringReceiver: true), operation: nil)
    pendingHarness.client.resumePendingHandle = FakePairingOperationHandle(
      recoveringReceiver: true, enrollmentActive: false)
    pendingHarness.flow.performDevicesPrimaryAction()
    #expect(pendingHarness.client.startReceiverCount == 1)
    #expect(pendingHarness.client.startedPairingStarts == [.resumePending])
    #expect(pendingHarness.flow.currentRoute == .recoverReceiver)
    #expect(pendingHarness.flow.mode == .recoverReceiver)
  }

  @Test("Retry startReceiver failure refreshes registration and stays on devices")
  func retryFailureStaysOnDevices() {
    let harness = makeDevicesTestFlow(status: .unavailable, action: .startupUnavailable)
    harness.client.startReceiverError = .io(message: "storage busy")
    harness.flow.performDevicesPrimaryAction()
    #expect(harness.client.startReceiverCount == 1)
    #expect(harness.client.startedPairingStarts.isEmpty)
    #expect(harness.flow.currentRoute == .devices)
    #expect(harness.flow.registration.status == .unavailable)
    #expect(harness.flow.deviceEditor == nil)

    harness.client.registration.snapshotValue = RegistrationSnapshot(
      status: .registered,
      pairings: [makeSenderDevice("p1", "Pixel 9 Pro")]
    )
    harness.client.registration.pairingActionValue = .addSender
    harness.flow.retryRegistration()
    #expect(harness.client.startReceiverCount == 2)
    #expect(harness.flow.registration.status == .registered)
    #expect(harness.flow.registration.pairings.map(\.pairingId) == ["p1"])
    #expect(harness.flow.currentRoute == .devices)
  }

  @Test("Retry from an unregistered receiver routes back to Welcome")
  func retryUnregisteredRoutesWelcome() {
    let harness = makeDevicesTestFlow(status: .unavailable, action: .startupUnavailable)
    harness.client.startReceiverResult = ReceptionStart(startup: .unregistered, operation: nil)
    harness.client.registration.snapshotValue = RegistrationSnapshot(
      status: .unregistered, pairings: [])
    harness.flow.retryRegistration()
    #expect(harness.flow.currentRoute == .welcome)
    #expect(harness.flow.registration.status == .unregistered)
  }

  @Test("Retry adopting a reception operation refreshes registration and resets transient state")
  func retryAdoptsOperation() throws {
    let harness = makeDevicesTestFlow(status: .unavailable, action: .startupUnavailable)
    let flow = harness.flow
    let handle = FakePairingOperationHandle(
      progress: .confirming, addingSender: true, enrollmentActive: false)
    harness.client.startReceiverResult = ReceptionStart(startup: .registered, operation: handle)
    harness.client.registration.snapshotValue = RegistrationSnapshot(
      status: .registered,
      pairings: [makeSenderDevice("p1", "Pixel 9 Pro")]
    )
    flow.completedPairingId = "stale"
    flow.nameDraft = "stale"
    flow.nameError = .duplicate
    flow.pendingStart = .addSender
    flow.startupOperation = FakePairingOperationHandle()
    flow.qr = makeTestQR()
    flow.updateCountdown(for: .waiting(seconds: 30), qr: nil)
    #expect(flow.countdown != nil)

    flow.retryRegistration()

    #expect(flow.registration.status == .registered)
    #expect(flow.registration.pairings.map(\.pairingId) == ["p1"])
    #expect(flow.mode == .addSender)
    #expect(flow.operation === handle)
    #expect(flow.progress == .confirming)
    #expect(flow.completedPairingId == nil)
    #expect(flow.nameDraft == "")
    #expect(flow.nameError == nil)
    #expect(flow.pendingStart == nil)
    #expect(flow.startupOperation == nil)
    #expect(flow.qr == nil)
    #expect(flow.countdown == nil)
  }

  @Test("Retry adopting reconciled recovery does not resurrect recovery state")
  func retryReconciledRecoveryWithCoordinator() throws {
    let client = FakeReceiverCoreClient()
    let handle = FakePairingOperationHandle(
      progress: .recoveryConnected, recoveringReceiver: true, enrollmentActive: false)
    client.startReceiverResult = ReceptionStart(startup: .registered, operation: handle)
    client.registration.snapshotValue = RegistrationSnapshot(status: .unavailable, pairings: [])
    client.registration.pairingActionValue = .startupUnavailable
    client.registration.reconciledValue = true
    let harness = try DevicesCoordinatorHarness(route: .devices, client: client)
    let coordinator = harness.coordinator
    let flow = harness.flow
    defer { harness.close() }

    flow.performDevicesPrimaryAction()

    #expect(coordinator.route == .devices)
    #expect(flow.currentRoute == .devices)
    #expect(flow.operation == nil)
    #expect(flow.mode == nil)
    #expect(flow.progress == nil)

    coordinator.closeMain()
    coordinator.showMain()
    #expect(coordinator.route == .devices)
    #expect(flow.currentRoute == .devices)
  }

  @Test("Retry pending recovery resume does not resurrect reconciled recovery state")
  func retryPendingRecoveryReconciledWithCoordinator() throws {
    let client = FakeReceiverCoreClient()
    client.startReceiverResult = ReceptionStart(
      startup: .pendingEnrollment(recoveringReceiver: true), operation: nil)
    client.resumePendingHandle = FakePairingOperationHandle(
      progress: .recoveryConnected, recoveringReceiver: true, enrollmentActive: false)
    client.registration.snapshotValue = RegistrationSnapshot(status: .unavailable, pairings: [])
    client.registration.pairingActionValue = .startupUnavailable
    client.registration.reconciledValue = true
    let harness = try DevicesCoordinatorHarness(route: .devices, client: client)
    let coordinator = harness.coordinator
    let flow = harness.flow
    defer { harness.close() }

    flow.performDevicesPrimaryAction()

    #expect(coordinator.route == .devices)
    #expect(flow.currentRoute == .devices)
    #expect(flow.operation == nil)
    #expect(flow.mode == nil)
    #expect(flow.progress == nil)
  }
}
