import Foundation
import Testing

@testable import PinGlide

@Suite("Runtime coordinator and pairing flow integration")
@MainActor
struct RuntimePairingIntegrationTests {
  @Test("Core events update the pairing flow and menu bar chrome after coordinator creation")
  func coreEventsFanOutToFlowAndChrome() throws {
    let harness = try RuntimeHarness(
      launchMode: .explicit, sessionUnlocked: true, status: .registered)
    defer { harness.cleanup() }
    let pairing = FakePairingOperationHandle()
    harness.client.pairingOperationHandle = pairing
    let runtime = harness.start()
    let flow = try #require(runtime.coordinator.flow)

    pairing.progressValue = .waiting(seconds: 120)
    pairing.qrValue = makeTestQR(remainingSeconds: 120)
    harness.client.registration.snapshotValue = RegistrationSnapshot(
      status: .unregistered, pairings: [])
    harness.client.emit(.refresh)
    #expect(flow.progress == .waiting(seconds: 120))
    #expect(runtime.statusBarController?.settingsItem.isEnabled == false)

    harness.client.registration.snapshotValue = RegistrationSnapshot(
      status: .registered, pairings: [])
    harness.client.emit(.state(Snapshot(delivery: .ready, pairing: nil)))
    #expect(runtime.statusBarController?.settingsItem.isEnabled == true)
    #expect(runtime.mainMenuController?.settingsItem.isEnabled == true)
  }

  @Test("Pending enrollment reception starts pairing through the runtime coordinator")
  func pendingEnrollmentReception() throws {
    let harness = try RuntimeHarness(
      launchMode: .silentLogin, sessionUnlocked: true, status: .unregistered)
    defer { harness.cleanup() }
    harness.client.startReceiverResult = ReceptionStart(
      startup: .pendingEnrollment(recoveringReceiver: false), operation: nil)
    let runtime = harness.start()
    #expect(!runtime.hasCreatedCoordinator)

    runtime.handleReopen()
    let flow = try #require(runtime.coordinator.flow)
    #expect(harness.client.startedPairingStarts == [.resumePending])
    #expect(runtime.coordinator.route == .pairing)
    #expect(flow.mode == .enrollment)
  }

  @Test("Already-reconciled recovery reception opens devices instead of recovery")
  func reconciledRecoveryReception() throws {
    let harness = try RuntimeHarness(
      launchMode: .silentLogin, sessionUnlocked: true, status: .unregistered)
    defer { harness.cleanup() }
    harness.client.resumePendingHandle = FakePairingOperationHandle(
      progress: .recoveryConnected, recoveringReceiver: true, enrollmentActive: false)
    harness.client.registration.reconciledValue = true
    harness.client.startReceiverResult = ReceptionStart(
      startup: .pendingEnrollment(recoveringReceiver: true), operation: nil)
    let runtime = harness.start()

    runtime.handleReopen()
    let flow = try #require(runtime.coordinator.flow)
    #expect(harness.client.startedPairingStarts == [.resumePending])
    #expect(runtime.coordinator.route == .devices)
    #expect(flow.mode == nil)
  }

  @Test("Reopening Main preserves active enrollment and skips background completion")
  func reopenPreservesActiveEnrollmentAndSkipsBackgroundCompletion() throws {
    let harness = try RuntimeHarness(
      launchMode: .explicit, sessionUnlocked: true, status: .registered)
    defer { harness.cleanup() }
    let runtime = harness.start()
    let flow = try #require(runtime.coordinator.flow)
    flow.startEnrollment()
    let handle = try #require(harness.client.pairingOperationHandle)
    handle.progressValue = .waiting(seconds: 150)
    handle.qrValue = makeTestQR(remainingSeconds: 150)
    harness.client.emit(.refresh)
    runtime.coordinator.closeMain()
    harness.client.pairingOperationReturnsNil = true

    runtime.handleReopen()
    #expect(runtime.coordinator.route == .pairing)
    #expect(flow.operation === handle)
    #expect(flow.progress == .waiting(seconds: 150))
    #expect(handle.cancelCount == 0)

    runtime.coordinator.closeMain()
    harness.client.pairingOperationReturnsNil = false
    handle.progressValue = .completed(pairingId: "p1")
    harness.client.emit(.refresh)
    #expect(flow.mode == nil)
    runtime.handleReopen()
    #expect(runtime.coordinator.route == .devices)
    #expect(flow.mode == nil)
  }

  @Test("Main settings requests route through the runtime registration gate")
  func settingsRequestUsesRuntimeGate() throws {
    let harness = try RuntimeHarness(
      launchMode: .silentLogin, sessionUnlocked: true, status: .unregistered)
    defer { harness.cleanup() }
    let runtime = harness.start()
    runtime.handleReopen()
    let coordinator = runtime.coordinator

    coordinator.onOpenSettingsRequest?()
    #expect(!coordinator.isSettingsVisible)

    harness.client.registration.snapshotValue = RegistrationSnapshot(
      status: .registered, pairings: [])
    coordinator.onOpenSettingsRequest?()
    #expect(coordinator.isSettingsVisible)
  }
}
