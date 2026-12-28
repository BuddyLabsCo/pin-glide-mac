import AppKit
import Foundation
import Testing

@testable import PinGlide

@MainActor
private final class SessionQueryBox {
  var value: Bool?
  init(_ value: Bool?) {
    self.value = value
  }
}

@MainActor
private final class PopupCloseCounter {
  var count = 0
  var isEmpty: Bool { count < 1 }
  func increment() {
    count += 1
  }
}

private func mirrorDescription(_ value: UInt64?) -> String {
  value.map(String.init) ?? "nil"
}

@MainActor
private final class SessionMonitorFixture {
  let client: FakeReceiverCoreClient
  let sessionState: SessionStateProvider
  let distributed: NotificationCenter
  let workspace: NotificationCenter
  let retry: ManualRetryScheduler
  let query: SessionQueryBox
  let popups: PopupCloseCounter
  let order: OrderRecorder
  let monitor: SessionLockMonitor

  init(query: Bool?) {
    let client = FakeReceiverCoreClient()
    let sessionState = SessionStateProvider()
    let distributed = NotificationCenter()
    let workspace = NotificationCenter()
    let retry = ManualRetryScheduler()
    let queryBox = SessionQueryBox(query)
    let popups = PopupCloseCounter()
    let order = OrderRecorder()
    client.onSubmit = { command in
      let mirror = mirrorDescription(sessionState.unlockedEpoch())
      switch command {
      case .sessionLocked:
        order.record("lock:\(mirror)")
      case .sessionUnlocked(let epoch):
        order.record("unlock:\(epoch):\(mirror)")
      default:
        order.record("other")
      }
    }
    self.client = client
    self.sessionState = sessionState
    self.distributed = distributed
    self.workspace = workspace
    self.retry = retry
    self.query = queryBox
    self.popups = popups
    self.order = order
    self.monitor = SessionLockMonitor(
      distributedCenter: distributed,
      workspaceCenter: workspace,
      sessionState: sessionState,
      client: client,
      sessionQuery: { queryBox.value },
      retryScheduler: retry,
      onClosePopupsForLock: {
        order.record("popup:\(mirrorDescription(sessionState.unlockedEpoch()))")
        popups.increment()
      }
    )
  }
}

@Suite("Session lock monitor and connectivity forwarding")
@MainActor
struct SessionLockAndConnectivityTests {
  @Test("Starts fail-closed and retries every second until initial confirmation")
  func failClosedInitialRetry() {
    let fixture = SessionMonitorFixture(query: nil)
    #expect(fixture.sessionState.unlockedEpoch() == nil)
    fixture.monitor.start()
    #expect(fixture.sessionState.unlockedEpoch() == nil)
    #expect(fixture.client.commands.isEmpty)
    #expect(fixture.popups.isEmpty)
    #expect(fixture.retry.entries.count == 1)
    #expect(fixture.retry.scheduledDelays == [1])

    fixture.retry.runNext()
    #expect(fixture.retry.entries.count == 1)
    #expect(fixture.retry.scheduledDelays == [1, 1])
    #expect(fixture.client.commands.isEmpty)
    #expect(fixture.sessionState.unlockedEpoch() == nil)

    fixture.query.value = true
    fixture.retry.runNext()
    #expect(fixture.sessionState.unlockedEpoch() == 1)
    #expect(fixture.client.commands == [.sessionUnlocked(epoch: 1)])
    #expect(fixture.retry.entries.isEmpty)
    fixture.monitor.stop()
  }

  @Test("Startup locked state clears popups after mirror update and before Core command")
  func startupLockedOrdering() {
    let fixture = SessionMonitorFixture(query: false)
    fixture.monitor.start()
    #expect(fixture.order.recorded == ["popup:nil", "lock:nil"])
    #expect(fixture.sessionState.unlockedEpoch() == nil)
    #expect(fixture.client.commands == [.sessionLocked])
    #expect(fixture.popups.count == 1)
    fixture.monitor.stop()
  }

  @Test("Lock signals dedupe, ignore screensDidSleep, and allocate monotonic epochs")
  func lockUnlockLifecycle() {
    let fixture = SessionMonitorFixture(query: true)
    let client = fixture.client
    let sessionState = fixture.sessionState
    let order = fixture.order
    let popups = fixture.popups
    let workspace = fixture.workspace
    let distributed = fixture.distributed

    fixture.monitor.start()
    #expect(order.recorded == ["unlock:1:1"])
    #expect(sessionState.unlockedEpoch() == 1)
    #expect(client.commands == [.sessionUnlocked(epoch: 1)])

    order.reset()
    workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
    #expect(sessionState.unlockedEpoch() == 1)
    #expect(order.recorded.isEmpty)
    #expect(popups.isEmpty)

    workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
    #expect(sessionState.unlockedEpoch() == 1)
    #expect(order.recorded.isEmpty)
    #expect(client.commands.count == 1)

    distributed.post(name: SessionLockMonitor.screenLockedNotification, object: nil)
    #expect(sessionState.unlockedEpoch() == nil)
    #expect(order.recorded == ["popup:nil", "lock:nil"])
    #expect(popups.count == 1)
    let commandsAfterLock = client.commands.count

    distributed.post(name: SessionLockMonitor.screenLockedNotification, object: nil)
    workspace.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
    #expect(popups.count == 1)
    #expect(client.commands.count == commandsAfterLock)
    #expect(order.recorded == ["popup:nil", "lock:nil"])

    fixture.query.value = false
    workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
    #expect(sessionState.unlockedEpoch() == nil)
    #expect(client.commands.count == commandsAfterLock)
    #expect(popups.count == 1)

    order.reset()
    fixture.query.value = true
    workspace.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
    #expect(sessionState.unlockedEpoch() == 2)
    #expect(order.recorded == ["unlock:2:2"])
    #expect(client.commands.last == .sessionUnlocked(epoch: 2))

    order.reset()
    workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
    #expect(order.recorded.isEmpty)
    #expect(sessionState.unlockedEpoch() == 2)

    workspace.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
    #expect(sessionState.unlockedEpoch() == nil)
    #expect(order.recorded == ["popup:nil", "lock:nil"])
    #expect(popups.count == 2)

    order.reset()
    fixture.query.value = true
    distributed.post(name: SessionLockMonitor.screenUnlockedNotification, object: nil)
    #expect(sessionState.unlockedEpoch() == 3)
    #expect(order.recorded == ["unlock:3:3"])

    order.reset()
    fixture.query.value = nil
    workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
    #expect(sessionState.unlockedEpoch() == nil)
    #expect(order.recorded == ["popup:nil", "lock:nil"])
    fixture.monitor.stop()
  }

  @Test("Sleep and wake forward suspension and NWPathMonitor deduplicates improvements")
  func connectivityForwarding() {
    let connectivity = RecordingConnectivity()
    let workspace = NotificationCenter()
    let pathMonitor = FakeNetworkPathMonitor()
    let monitor = ConnectivityMonitor(
      connectivity: connectivity,
      workspaceCenter: workspace,
      pathMonitor: pathMonitor
    )
    monitor.start()
    #expect(pathMonitor.isStarted)

    workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
    workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
    #expect(connectivity.suspendedValues == [true, false])

    let satisfiedWifi = NetworkPathSnapshot(isSatisfied: true, interfaceTypes: [.wifi])
    pathMonitor.emit(satisfiedWifi)
    #expect(connectivity.improvedCount == 0)
    pathMonitor.emit(satisfiedWifi)
    #expect(connectivity.improvedCount == 0)

    let expensiveWifi = NetworkPathSnapshot(
      isSatisfied: true, interfaceTypes: [.wifi], isExpensive: true)
    pathMonitor.emit(expensiveWifi)
    #expect(connectivity.improvedCount == 1)
    pathMonitor.emit(expensiveWifi)
    #expect(connectivity.improvedCount == 1)

    let cellular = NetworkPathSnapshot(
      isSatisfied: true, interfaceTypes: [.cellular], isExpensive: true)
    pathMonitor.emit(cellular)
    #expect(connectivity.improvedCount == 2)

    let constrained = NetworkPathSnapshot(
      isSatisfied: true, interfaceTypes: [.cellular], isExpensive: true, isConstrained: true)
    pathMonitor.emit(constrained)
    #expect(connectivity.improvedCount == 3)

    let unsatisfied = NetworkPathSnapshot(isSatisfied: false)
    pathMonitor.emit(unsatisfied)
    #expect(connectivity.improvedCount == 3)
    pathMonitor.emit(unsatisfied)
    #expect(connectivity.improvedCount == 3)

    pathMonitor.emit(constrained)
    #expect(connectivity.improvedCount == 4)

    monitor.stop()
    #expect(pathMonitor.isCancelled)
    workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
    #expect(connectivity.suspendedValues == [true, false])
  }
}
