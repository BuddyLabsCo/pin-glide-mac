import Foundation
import Testing

@testable import PinGlide

private struct EmptyStateCase {
  let status: RegistrationStatus
  let senders: [SenderDevice]
  let expected: DevicesEmptyState?
}

private struct RouteCase {
  let action: PairingStart
  let expectedStart: PairingStart
  let expectedRoute: MainRoute
}

@Suite("Main devices registration routing, resume banner, and fixed window")
@MainActor
struct DevicesRoutingTests {
  @Test("Registration status maps 1:1 to empty and problem cards with primary CTA copy")
  func registrationEmptyStates() {
    let pairings = [makeSenderDevice("p1", "Pixel 9 Pro")]
    let cases: [EmptyStateCase] = [
      EmptyStateCase(status: .registered, senders: pairings, expected: nil),
      EmptyStateCase(
        status: .registered,
        senders: [],
        expected: DevicesEmptyState(messageKey: "receiver.empty", isError: false)
      ),
      EmptyStateCase(
        status: .revoked,
        senders: pairings,
        expected: DevicesEmptyState(messageKey: "receiver.revoked", isError: true)
      ),
      EmptyStateCase(
        status: .missingCredential,
        senders: [],
        expected: DevicesEmptyState(messageKey: "receiver.missing_credential", isError: true)
      ),
      EmptyStateCase(
        status: .malformed,
        senders: [],
        expected: DevicesEmptyState(messageKey: "receiver.malformed", isError: true)
      ),
      EmptyStateCase(
        status: .unavailable,
        senders: [],
        expected: DevicesEmptyState(messageKey: "receiver.malformed", isError: true)
      ),
      EmptyStateCase(
        status: .unregistered,
        senders: [],
        expected: DevicesEmptyState(messageKey: "receiver.empty", isError: false)
      ),
    ]
    for testCase in cases {
      let harness = makeDevicesTestFlow(
        status: testCase.status, pairings: testCase.senders, action: .addSender)
      #expect(harness.flow.devicesEmptyState == testCase.expected)
      #expect(
        harness.flow.visibleSenders
          == (testCase.status == .registered ? testCase.senders : []))
      let titleKey =
        testCase.status == .unavailable ? "main.retry" : "main.pair_new_device"
      #expect(harness.flow.devicesPrimaryActionTitleKey == titleKey)
    }
  }

  @Test("Primary CTA stays disabled when Core exposes no pairing action")
  func primaryActionDisabledWithoutAction() {
    let harness = makeDevicesTestFlow(status: .registered, action: nil)
    #expect(harness.flow.isDevicesPrimaryActionEnabled == false)
    harness.flow.performDevicesPrimaryAction()
    #expect(harness.client.startedPairingStarts.isEmpty)
    #expect(harness.client.startReceiverCount == 0)
    #expect(harness.flow.currentRoute == .devices)
  }

  @Test("Primary CTA routes each Core pairingAction 1:1 and resumes background operations")
  func primaryActionRouting() {
    let cases: [RouteCase] = [
      RouteCase(action: .addSender, expectedStart: .addSender, expectedRoute: .addSender),
      RouteCase(
        action: .recoverReceiver, expectedStart: .recoverReceiver,
        expectedRoute: .recoverReceiver),
      RouteCase(action: .fresh, expectedStart: .fresh, expectedRoute: .pairing),
      RouteCase(action: .pairOrResume, expectedStart: .pairOrResume, expectedRoute: .pairing),
    ]
    for testCase in cases {
      let harness = makeDevicesTestFlow(status: .registered, action: testCase.action)
      harness.flow.mainVisibilityDidChange(true)
      harness.flow.performDevicesPrimaryAction()
      #expect(harness.client.startedPairingStarts == [testCase.expectedStart])
      #expect(harness.flow.currentRoute == testCase.expectedRoute)
    }

    let resumeHarness = makeDevicesTestFlow(status: .malformed, action: .resumePending)
    resumeHarness.client.resumePendingHandle = FakePairingOperationHandle(
      recoveringReceiver: true, enrollmentActive: false)
    resumeHarness.flow.performDevicesPrimaryAction()
    #expect(resumeHarness.client.startedPairingStarts == [.resumePending])
    #expect(resumeHarness.flow.currentRoute == .recoverReceiver)
    #expect(resumeHarness.flow.mode == .recoverReceiver)
  }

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

  @Test("Fixed Main window keeps 396x540 dimensions while a Sender row expands")
  func fixedWindowAroundExpansion() throws {
    let harness = makeTestFlow(route: .devices)
    harness.client.registration.snapshotValue = RegistrationSnapshot(
      status: .registered,
      pairings: [
        makeSenderDevice("p1", "Pixel 9 Pro"),
        makeSenderDevice("p2", "Pixel 9 Pro"),
        makeSenderDevice("p3", "Pixel 9 Pro"),
        makeSenderDevice("p4", "Pixel 9 Pro"),
      ]
    )
    harness.client.registration.pairingActionValue = .addSender
    let coordinator = MainRouteCoordinator(
      route: .devices,
      localization: harness.localization,
      reduceMotion: ControllableReduceMotion(false).makeObserver(),
      client: harness.client
    )
    coordinator.showMain()
    let window = try #require(coordinator.mainWindowController.window)
    let initial = window.contentRect(forFrameRect: window.frame).size
    #expect(abs(initial.width - 396) < 0.5)
    #expect(abs(initial.height - 540) < 0.5)

    coordinator.flow?.toggleExpandedSender("p4")
    window.layoutIfNeeded()
    let expanded = window.contentRect(forFrameRect: window.frame).size
    #expect(abs(expanded.width - initial.width) < 0.5)
    #expect(abs(expanded.height - initial.height) < 0.5)
    #expect(!window.styleMask.contains(.resizable))
    #expect(window.standardWindowButton(.zoomButton)?.isEnabled == false)
  }
}
