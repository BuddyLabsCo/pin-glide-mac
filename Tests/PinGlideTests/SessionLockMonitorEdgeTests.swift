import AppKit
import Foundation
import Testing

@testable import PinGlide

@Suite("Session lock monitor edge cases")
@MainActor
struct SessionLockMonitorEdgeTests {
  @Test("CGSession dictionary parsing requires console session and unlocked screen")
  func sessionDictionaryParsing() {
    #expect(SessionLockMonitor.sessionUnlocked(from: nil) == nil)
    #expect(SessionLockMonitor.sessionUnlocked(from: [:]) == false)
    #expect(
      SessionLockMonitor.sessionUnlocked(from: ["kCGSSessionOnConsoleKey": false]) == false)
    #expect(SessionLockMonitor.sessionUnlocked(from: ["kCGSSessionOnConsoleKey": true]) == true)
    #expect(
      SessionLockMonitor.sessionUnlocked(from: [
        "kCGSSessionOnConsoleKey": true,
        "CGSSessionScreenIsLocked": false,
      ]) == true)
    #expect(
      SessionLockMonitor.sessionUnlocked(from: [
        "kCGSSessionOnConsoleKey": true,
        "CGSSessionScreenIsLocked": true,
      ]) == false)
    #expect(
      SessionLockMonitor.sessionUnlocked(from: [
        "kCGSSessionOnConsoleKey": NSNumber(value: true)
      ]) == true)
  }

  @Test("Stopping and releasing the monitor cancels pending retry tokens and observers")
  func stopAndDeinitCancelRetry() {
    let fixture = SessionMonitorFixture(query: nil)
    fixture.monitor.start()
    #expect(fixture.retry.entries.count == 1)
    fixture.monitor.stop()
    #expect(fixture.retry.entries.isEmpty)
    #expect(fixture.retry.cancelledTokens.count == 1)

    let retry = ManualRetryScheduler()
    let client = FakeReceiverCoreClient()
    let sessionState = SessionStateProvider()
    let distributed = RecordingDistributedCenter()
    let workspace = NotificationCenter()
    let query = SessionQueryBox(nil)
    var monitor: SessionLockMonitor? = SessionLockMonitor(
      distributedCenter: distributed,
      workspaceCenter: workspace,
      sessionState: sessionState,
      client: client,
      sessionQuery: { query.value },
      retryScheduler: retry
    )
    monitor?.start()
    #expect(retry.entries.count == 1)
    monitor = nil
    #expect(retry.entries.isEmpty)
    #expect(retry.cancelledTokens.count == 1)
    #expect(distributed.removedObservers.count == 2)
  }
}
