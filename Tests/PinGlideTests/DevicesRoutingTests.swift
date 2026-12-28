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

@Suite("Main devices registration routing")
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

  @Test("Unavailable enables Retry even without a cached pairing action")
  func unavailablePrimaryActionIsEnabled() {
    let harness = makeDevicesTestFlow(status: .unavailable, action: nil)
    #expect(harness.flow.isDevicesPrimaryActionEnabled)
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
}
