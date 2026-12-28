import Foundation
import Testing

@testable import PinGlide

@Suite("Pairing background continuity and recovery")
@MainActor
struct PairingFlowContinuityTests {
  @Test("Back navigation from Add a device leaves the operation active in the background")
  func addSenderBackContinuation() throws {
    let harness = makeTestFlow(route: .addSender)
    let client = harness.client
    let flow = harness.flow
    let handle = try startVisiblePairing(.addSender, client: client, flow: flow)
    let qr = makeTestQR(remainingSeconds: 180)
    handle.progressValue = .waiting(seconds: 180)
    handle.qrValue = qr
    client.emit(.refresh)

    flow.navigateBack()
    #expect(flow.currentRoute == .devices)
    #expect(flow.mode == .addSender)
    #expect(flow.operation === handle)
    #expect(handle.cancelCount == 0)
    #expect(flow.backgroundPairingMode == .addSender)

    handle.progressValue = .confirming
    client.emit(.refresh)
    #expect(flow.progress == .confirming)
    #expect(flow.backgroundPairingMode == .addSender)
    handle.progressValue = .finished(.failed)
    client.emit(.refresh)
    #expect(flow.backgroundPairingMode == .addSender)
  }

  @Test("Recover Receiver back navigation exposes the background pairing banner state")
  func recoverBackContinuation() throws {
    let harness = makeTestFlow(route: .recoverReceiver)
    let client = harness.client
    let flow = harness.flow
    let handle = try startVisiblePairing(.recoverReceiver, client: client, flow: flow)
    handle.progressValue = .waiting(seconds: 240)
    handle.qrValue = makeTestQR(remainingSeconds: 240)
    client.emit(.refresh)

    #expect(flow.waitingHintKey == "pairing.hint.recovery")
    #expect(flow.showsHeaderEscapeHatch)
    flow.navigateBack()
    #expect(flow.currentRoute == .devices)
    #expect(flow.operation === handle)
    #expect(handle.cancelCount == 0)
    #expect(flow.backgroundPairingMode == .recoverReceiver)
  }

  @Test("Closing Main during enrollment resumes live progress when reopened")
  func closeAndReopenEnrollment() throws {
    let clock = TestClock()
    let harness = makeTestFlow(clock: clock)
    let client = harness.client
    let flow = harness.flow
    let handle = try startVisiblePairing(.enrollment, client: client, flow: flow)
    let qr = makeTestQR(remainingSeconds: 300)
    handle.progressValue = .waiting(seconds: 300)
    handle.qrValue = qr
    client.emit(.refresh)
    flow.mainVisibilityDidChange(false)

    #expect(flow.operation === handle)
    #expect(flow.currentRoute == .pairing)
    handle.progressValue = .waiting(seconds: 240)
    handle.qrValue = makeTestQR(remainingSeconds: 240, darkIndices: [5])
    client.emit(.refresh)
    #expect(flow.progress == .waiting(seconds: 240))

    flow.mainVisibilityDidChange(true)
    #expect(flow.qr == makeTestQR(remainingSeconds: 240, darkIndices: [5]))
    #expect(flow.formattedCountdown(at: clock.now) == "04:00")
  }

  @Test("Enrollment completing while Main is closed skips naming and routes to Main")
  func backgroundEnrollmentCompletion() throws {
    let harness = makeTestFlow()
    let client = harness.client
    let flow = harness.flow
    let handle = try startVisiblePairing(.enrollment, client: client, flow: flow)
    handle.progressValue = .waiting(seconds: 100)
    handle.qrValue = makeTestQR(remainingSeconds: 100)
    client.emit(.refresh)
    flow.mainVisibilityDidChange(false)
    client.registration.snapshotValue = RegistrationSnapshot(
      status: .registered,
      pairings: [SenderDevice(pairingId: "p1", name: "未命名设备", needsRepair: false)]
    )

    handle.progressValue = .completed(pairingId: "p1")
    client.emit(.refresh)

    #expect(flow.mode == nil)
    #expect(flow.progress == nil)
    #expect(flow.currentRoute == .devices)
    #expect(client.registration.renamedCalls.isEmpty)
    #expect(flow.registration.pairings.first?.name == "未命名设备")
  }

  @Test("Background completion after back navigation skips naming")
  func backgroundAddSenderCompletion() throws {
    let harness = makeTestFlow(route: .addSender)
    let client = harness.client
    let flow = harness.flow
    let handle = try startVisiblePairing(.addSender, client: client, flow: flow)
    handle.progressValue = .waiting(seconds: 90)
    handle.qrValue = makeTestQR(remainingSeconds: 90)
    client.emit(.refresh)
    flow.navigateBack()
    handle.progressValue = .completed(pairingId: "p2")
    client.emit(.refresh)

    #expect(flow.mode == nil)
    #expect(flow.progress == nil)
    #expect(flow.currentRoute == .devices)
    #expect(client.registration.renamedCalls.isEmpty)
  }

  @Test("Back navigation from the naming form quietly finalizes background completion")
  func backOnCompletedNaming() throws {
    let harness = makeTestFlow(route: .addSender)
    let client = harness.client
    let flow = harness.flow
    let handle = try startVisiblePairing(.addSender, client: client, flow: flow)
    handle.progressValue = .completed(pairingId: "p7")
    client.emit(.refresh)
    #expect(flow.progress == .completed(pairingId: "p7"))

    flow.navigateBack()
    #expect(flow.currentRoute == .devices)
    #expect(flow.mode == nil)
    #expect(flow.progress == nil)
    #expect(client.registration.renamedCalls.isEmpty)
  }

  @Test("Closing Main while the naming form is visible quietly finalizes")
  func closeOnCompletedNaming() throws {
    let harness = makeTestFlow()
    let client = harness.client
    let flow = harness.flow
    let handle = try startVisiblePairing(.enrollment, client: client, flow: flow)
    handle.progressValue = .completed(pairingId: "p3")
    client.emit(.refresh)
    #expect(flow.progress == .completed(pairingId: "p3"))
    flow.setNameDraft("Phone")

    flow.mainVisibilityDidChange(false)
    #expect(flow.mode == nil)
    #expect(flow.progress == nil)
    #expect(flow.nameDraft == "")
    #expect(flow.currentRoute == .devices)
    #expect(client.registration.renamedCalls.isEmpty)
  }

  @Test("Repeated completion refreshes keep the naming draft and error")
  func repeatedCompletionKeepsDraft() throws {
    let harness = makeTestFlow()
    let client = harness.client
    let flow = harness.flow
    let handle = try startVisiblePairing(.enrollment, client: client, flow: flow)
    handle.progressValue = .completed(pairingId: "p4")
    client.emit(.refresh)
    client.registration.setRenameHandler { _, _ in throw SenderNameError.duplicate }
    flow.setNameDraft("Pixel 9 Pro")
    flow.submitSenderName()
    #expect(flow.nameError == .duplicate)

    client.emit(.refresh)
    #expect(flow.nameDraft == "Pixel 9 Pro")
    #expect(flow.nameError == .duplicate)
  }
}
