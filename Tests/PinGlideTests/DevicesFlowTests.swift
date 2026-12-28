import Testing

@testable import PinGlide

@MainActor
struct DevicesCoordinatorHarness {
  let coordinator: MainRouteCoordinator
  let flow: MainFlowModel

  init(route: MainRoute = .devices, client: FakeReceiverCoreClient) throws {
    let coordinator = MainRouteCoordinator(
      route: route,
      localization: makeTestLocalization(),
      reduceMotion: ControllableReduceMotion(true).makeObserver(),
      client: client
    )
    coordinator.showMain()
    self.coordinator = coordinator
    flow = try #require(coordinator.flow)
  }

  func close() {
    coordinator.closeMain()
  }
}

@MainActor
func makeDevicesTestFlow(
  status: RegistrationStatus = .registered,
  pairings: [SenderDevice] = [],
  action: PairingStart? = nil
) -> TestFlowHarness {
  let harness = makeTestFlow(route: .devices)
  harness.client.registration.snapshotValue = RegistrationSnapshot(
    status: status, pairings: pairings)
  harness.client.registration.pairingActionValue = action
  harness.flow.refreshRegistration()
  return harness
}

func makeSenderDevice(
  _ id: String, _ name: String, needsRepair: Bool = false
) -> SenderDevice {
  SenderDevice(pairingId: id, name: name, needsRepair: needsRepair)
}

@Suite("Main devices inline editors and Pairing deletion")
@MainActor
struct DevicesFlowTests {
  @Test("Expanding a Sender replaces any previous row and collapsing clears state")
  func expandCollapseSingleRow() {
    let p1 = makeSenderDevice("p1", "Pixel 9 Pro")
    let p2 = makeSenderDevice("p2", "Work Phone")
    let harness = makeDevicesTestFlow(pairings: [p1, p2])
    let flow = harness.flow

    flow.toggleExpandedSender("p1")
    #expect(
      flow.deviceEditor
        == DeviceEditorState(pairingId: "p1", needsRepair: false, draft: "Pixel 9 Pro"))
    let firstToken = flow.deviceRevealRequest?.token
    #expect(flow.deviceRevealRequest?.pairingId == "p1")
    #expect(firstToken != nil)

    flow.toggleExpandedSender("p2")
    #expect(
      flow.deviceEditor
        == DeviceEditorState(pairingId: "p2", needsRepair: false, draft: "Work Phone"))
    #expect((flow.deviceRevealRequest?.token ?? 0) > (firstToken ?? 0))

    flow.toggleExpandedSender("p2")
    #expect(flow.deviceEditor == nil)
    #expect(flow.deviceRevealRequest == nil)

    flow.toggleExpandedSender("p1")
    flow.routeDidChange(.welcome)
    #expect(flow.deviceEditor == nil)
    #expect(flow.deviceRevealRequest == nil)
  }

  @Test("collapseExpandedSender clears the active editor and reveal request")
  func collapseExpandedSenderClearsState() {
    let harness = makeDevicesTestFlow(pairings: [makeSenderDevice("p1", "Pixel 9 Pro")])
    let flow = harness.flow
    flow.toggleExpandedSender("p1")
    #expect(flow.deviceEditor != nil)
    #expect(flow.deviceRevealRequest != nil)
    flow.collapseExpandedSender()
    #expect(flow.deviceEditor == nil)
    #expect(flow.deviceRevealRequest == nil)
  }

  @Test("Healthy Sender rename calls Core, collapses the editor, and refreshes the list")
  func renameSuccess() {
    let harness = makeDevicesTestFlow(pairings: [makeSenderDevice("p1", "Pixel 9 Pro")])
    let flow = harness.flow
    let registration = harness.client.registration
    registration.setRenameHandler { _, _ in "Renamed Phone" }

    flow.toggleExpandedSender("p1")
    flow.setExpandedSenderDraft("  Renamed Phone  ")
    registration.snapshotValue = RegistrationSnapshot(
      status: .registered,
      pairings: [makeSenderDevice("p1", "Renamed Phone")]
    )
    flow.saveExpandedSenderName()

    #expect(registration.renamedCalls.count == 1)
    #expect(registration.renamedCalls.first?.pairingId == "p1")
    #expect(registration.renamedCalls.first?.name == "  Renamed Phone  ")
    #expect(flow.deviceEditor == nil)
    #expect(flow.deviceRevealRequest == nil)
    #expect(flow.registration.pairings.first?.name == "Renamed Phone")
  }

  @Test("SenderNameError keeps the draft, shows the error, and re-requests reveal and focus")
  func renameValidationErrors() {
    let errors: [SenderNameError] = [.empty, .tooLong, .invalidCharacter, .duplicate, .storage]
    for error in errors {
      let harness = makeDevicesTestFlow(pairings: [makeSenderDevice("p1", "Pixel 9 Pro")])
      let flow = harness.flow
      harness.client.registration.setRenameHandler { _, _ in throw error }
      flow.toggleExpandedSender("p1")
      flow.setExpandedSenderDraft("Pixel 9 Pro")
      let tokenBefore = flow.deviceRevealRequest?.token ?? 0

      flow.saveExpandedSenderName()
      #expect(flow.deviceEditor?.pairingId == "p1")
      #expect(flow.deviceEditor?.draft == "Pixel 9 Pro")
      #expect(flow.deviceEditor?.renameError == error)
      #expect((flow.deviceRevealRequest?.token ?? 0) > tokenBefore)

      let tokenAfterFirstError = flow.deviceRevealRequest?.token ?? 0
      flow.saveExpandedSenderName()
      #expect(flow.deviceEditor?.renameError == error)
      #expect((flow.deviceRevealRequest?.token ?? 0) > tokenAfterFirstError)

      flow.setExpandedSenderDraft("New Name")
      #expect(flow.deviceEditor?.draft == "New Name")
      #expect(flow.deviceEditor?.renameError == nil)
    }
  }

  @Test("Non-Core rename failures map to the storage error")
  func renameCoreFailureMapsToStorage() {
    let harness = makeDevicesTestFlow(pairings: [makeSenderDevice("p1", "Pixel 9 Pro")])
    let flow = harness.flow
    harness.client.registration.setRenameHandler { _, _ in
      throw CoreError.io(message: "disk full")
    }
    flow.toggleExpandedSender("p1")
    flow.saveExpandedSenderName()
    #expect(flow.deviceEditor?.renameError == .storage)
  }

  @Test("Unreadable local Pairing shows Delete and removes only that Pairing")
  func deleteUnreadablePairing() {
    let healthy = makeSenderDevice("p1", "Pixel 9 Pro")
    let unreadable = makeSenderDevice("p2", "Galaxy S24", needsRepair: true)
    let harness = makeDevicesTestFlow(pairings: [healthy, unreadable])
    let flow = harness.flow
    let registration = harness.client.registration

    flow.toggleExpandedSender("p2")
    #expect(
      flow.deviceEditor
        == DeviceEditorState(
          pairingId: "p2", needsRepair: true, draft: "Galaxy S24"))
    flow.saveExpandedSenderName()
    #expect(registration.renamedCalls.isEmpty)

    registration.snapshotValue = RegistrationSnapshot(status: .registered, pairings: [healthy])
    flow.deleteExpandedUnreadableSender()
    #expect(registration.deletedCalls == ["p2"])
    #expect(flow.deviceEditor == nil)
    #expect(flow.registration.pairings == [healthy])
    #expect(flow.visibleSenders == [healthy])
  }

  @Test("Delete failure keeps the row expanded with an inline delete error")
  func deleteFailure() {
    let harness = makeDevicesTestFlow(pairings: [
      makeSenderDevice("p2", "Galaxy S24", needsRepair: true)
    ])
    let flow = harness.flow
    harness.client.registration.setDeleteHandler { _ in
      throw CoreError.io(message: "disk full")
    }
    flow.toggleExpandedSender("p2")
    let tokenBefore = flow.deviceRevealRequest?.token ?? 0
    flow.deleteExpandedUnreadableSender()
    #expect(flow.deviceEditor?.pairingId == "p2")
    #expect(flow.deviceEditor?.deleteError == true)
    #expect((flow.deviceRevealRequest?.token ?? 0) > tokenBefore)
  }

  @Test("Delete on healthy rows is a no-op and Save on unreadable rows is a no-op")
  func guardedEditorActions() {
    let harness = makeDevicesTestFlow(pairings: [
      makeSenderDevice("p1", "Pixel 9 Pro"),
      makeSenderDevice("p2", "Galaxy S24", needsRepair: true),
    ])
    let flow = harness.flow
    let registration = harness.client.registration

    flow.toggleExpandedSender("p1")
    flow.deleteExpandedUnreadableSender()
    #expect(registration.deletedCalls.isEmpty)

    flow.toggleExpandedSender("p2")
    flow.saveExpandedSenderName()
    #expect(registration.renamedCalls.isEmpty)
  }

  @Test("Core refreshes reconcile stale editors while preserving another row's draft")
  func reconcileExpandedEditor() {
    let p1 = makeSenderDevice("p1", "Pixel 9 Pro")
    let p1Unreadable = makeSenderDevice("p1", "Pixel 9 Pro", needsRepair: true)
    let p2 = makeSenderDevice("p2", "Work Phone")
    let harness = makeDevicesTestFlow(pairings: [p1, p2])
    let flow = harness.flow
    let registration = harness.client.registration

    flow.toggleExpandedSender("p1")
    flow.setExpandedSenderDraft("Draft Name")
    registration.snapshotValue = RegistrationSnapshot(
      status: .registered,
      pairings: [p1, makeSenderDevice("p2", "Renamed Work Phone")]
    )
    harness.client.emit(.refresh)
    #expect(flow.deviceEditor?.pairingId == "p1")
    #expect(flow.deviceEditor?.draft == "Draft Name")
    #expect(flow.registration.pairings.map(\.name) == ["Pixel 9 Pro", "Renamed Work Phone"])

    registration.snapshotValue = RegistrationSnapshot(
      status: .registered, pairings: [p1Unreadable, p2])
    harness.client.emit(.refresh)
    #expect(flow.deviceEditor == nil)

    flow.toggleExpandedSender("p2")
    registration.snapshotValue = RegistrationSnapshot(status: .registered, pairings: [p1])
    harness.client.emit(.refresh)
    #expect(flow.deviceEditor == nil)

    flow.toggleExpandedSender("p1")
    registration.snapshotValue = RegistrationSnapshot(status: .revoked, pairings: [])
    harness.client.emit(.refresh)
    #expect(flow.deviceEditor == nil)
  }
}
