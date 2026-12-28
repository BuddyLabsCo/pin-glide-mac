import AppKit
import Foundation
import Testing

@testable import PinGlide

@Suite("Connectivity monitor lifecycle")
@MainActor
struct ConnectivityMonitorTests {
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
    pathMonitor.emit(NetworkPathSnapshot(isSatisfied: true, interfaceTypes: [.wiredEthernet]))
    #expect(connectivity.suspendedValues == [true, false])
    #expect(connectivity.improvedCount == 4)
  }

  @Test("Connectivity monitor cleanup cancels the path monitor on release")
  func connectivityDeinitCleanup() {
    let connectivity = RecordingConnectivity()
    let workspace = NotificationCenter()
    let pathMonitor = FakeNetworkPathMonitor()
    var monitor: ConnectivityMonitor? = ConnectivityMonitor(
      connectivity: connectivity,
      workspaceCenter: workspace,
      pathMonitor: pathMonitor
    )
    monitor?.start()
    #expect(pathMonitor.isStarted)
    monitor = nil
    #expect(pathMonitor.isCancelled)
    workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
    #expect(connectivity.suspendedValues.isEmpty)
  }
}
