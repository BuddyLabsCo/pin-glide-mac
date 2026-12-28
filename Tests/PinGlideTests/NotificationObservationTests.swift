import Foundation
import Testing

@testable import PinGlide

@MainActor
private final class FlagBox {
  var value = false
}

@Suite("Notification observation")
@MainActor
struct NotificationObservationTests {
  @Test("Distributed observers register with deliverImmediately and dispatch on main")
  func distributedObserverSuspensionBehavior() {
    let center = RecordingDistributedCenter()
    let flag = FlagBox()
    let name = Notification.Name("test.pinglide.distributed")
    let token = MainActorNotificationObserver.observe(
      center: center, name: name, object: nil
    ) {
      flag.value = true
    }

    #expect(center.registrations.count == 1)
    #expect(center.registrations.first?.suspensionBehavior == .deliverImmediately)
    center.deliver(name)
    #expect(flag.value)
    center.removeObserver(token)
    #expect(center.removedObservers.count == 1)
  }

  @Test("Session lock monitor observes distributed screen notifications immediately")
  func sessionLockMonitorUsesDistributedDelivery() {
    let distributed = RecordingDistributedCenter()
    let workspace = NotificationCenter()
    let client = FakeReceiverCoreClient()
    let sessionState = SessionStateProvider()
    let order = OrderRecorder()
    let monitor = SessionLockMonitor(
      distributedCenter: distributed,
      workspaceCenter: workspace,
      sessionState: sessionState,
      client: client,
      sessionQuery: { true },
      retryScheduler: ManualRetryScheduler(),
      onClosePopupsForLock: { order.record("popup") }
    )

    monitor.start()
    let names = Set(distributed.registrations.compactMap(\.name))
    #expect(names.contains(SessionLockMonitor.screenLockedNotification))
    #expect(names.contains(SessionLockMonitor.screenUnlockedNotification))
    #expect(distributed.registrations.allSatisfy { $0.suspensionBehavior == .deliverImmediately })
    #expect(sessionState.unlockedEpoch() == 1)

    distributed.deliver(SessionLockMonitor.screenLockedNotification)
    #expect(sessionState.unlockedEpoch() == nil)
    #expect(order.recorded == ["popup"])
    #expect(client.commands.last == .sessionLocked)

    monitor.stop()
    #expect(distributed.removedObservers.count == 2)
  }

  @Test("Runtime scoped open-Main observer uses deliverImmediately")
  func runtimeOpenMainObserverSuspensionBehavior() async throws {
    let distributed = RecordingDistributedCenter()
    let harness = try RuntimeHarness(
      launchMode: .silentLogin,
      sessionUnlocked: true,
      status: .registered,
      distributedCenter: distributed
    )
    defer { harness.cleanup() }
    let runtime = harness.start()
    let scoped = InstanceScope.openMainNotificationName(
      for: harness.paths.applicationSupportDirectory)
    #expect(
      distributed.registrations.contains {
        $0.name == scoped && $0.suspensionBehavior == .deliverImmediately
      })
    let screenNames: Set<NSNotification.Name> = [
      SessionLockMonitor.screenLockedNotification, SessionLockMonitor.screenUnlockedNotification,
    ]
    let screenRegistrations = distributed.registrations.filter { registration in
      registration.name.map(screenNames.contains) ?? false
    }
    #expect(Set(screenRegistrations.compactMap(\.name)) == screenNames)
    #expect(screenRegistrations.allSatisfy { $0.suspensionBehavior == .deliverImmediately })
    #expect(!runtime.coordinator.isMainVisible)

    distributed.deliver(scoped)
    #expect(runtime.coordinator.isMainVisible)
  }
}
