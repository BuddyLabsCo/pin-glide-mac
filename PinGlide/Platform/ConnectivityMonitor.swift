import AppKit
import Foundation
import Network
import os

enum NetworkInterfaceKind: Hashable, Sendable {
  case wifi
  case wiredEthernet
  case cellular
  case loopback
  case other
}

struct NetworkPathSnapshot: Equatable, Sendable {
  let isSatisfied: Bool
  let interfaceTypes: Set<NetworkInterfaceKind>
  let isExpensive: Bool
  let isConstrained: Bool

  init(
    isSatisfied: Bool,
    interfaceTypes: Set<NetworkInterfaceKind> = [],
    isExpensive: Bool = false,
    isConstrained: Bool = false
  ) {
    self.isSatisfied = isSatisfied
    self.interfaceTypes = interfaceTypes
    self.isExpensive = isExpensive
    self.isConstrained = isConstrained
  }
}

protocol NetworkPathMonitoring: AnyObject, Sendable {
  func start(handler: @escaping @Sendable (NetworkPathSnapshot) -> Void)
  func cancel()
}

final class SystemNetworkPathMonitor: NetworkPathMonitoring, @unchecked Sendable {
  private let monitor = NWPathMonitor()
  private let started = OSAllocatedUnfairLock(initialState: false)

  func start(handler: @escaping @Sendable (NetworkPathSnapshot) -> Void) {
    let shouldStart = started.withLock { started -> Bool in
      guard !started else { return false }
      started = true
      return true
    }
    guard shouldStart else { return }
    monitor.pathUpdateHandler = { path in
      handler(Self.snapshot(from: path))
    }
    monitor.start(
      queue: DispatchQueue(label: "com.buddylabs.pinglide.network-path", qos: .utility))
  }

  func cancel() {
    monitor.cancel()
  }

  static func snapshot(from path: NWPath) -> NetworkPathSnapshot {
    var interfaceTypes = Set<NetworkInterfaceKind>()
    if path.usesInterfaceType(.wifi) { interfaceTypes.insert(.wifi) }
    if path.usesInterfaceType(.wiredEthernet) { interfaceTypes.insert(.wiredEthernet) }
    if path.usesInterfaceType(.cellular) { interfaceTypes.insert(.cellular) }
    if path.usesInterfaceType(.loopback) { interfaceTypes.insert(.loopback) }
    if path.usesInterfaceType(.other) { interfaceTypes.insert(.other) }
    return NetworkPathSnapshot(
      isSatisfied: path.status == .satisfied,
      interfaceTypes: interfaceTypes,
      isExpensive: path.isExpensive,
      isConstrained: path.isConstrained
    )
  }
}

final class ConnectivityMonitor: @unchecked Sendable {
  private struct State {
    var previous: NetworkPathSnapshot?
  }

  private let connectivity: any ConnectivityControlling
  private let workspaceCenter: NotificationCenter
  private let pathMonitor: any NetworkPathMonitoring
  private let state = OSAllocatedUnfairLock(initialState: State())
  private var observerTokens: [NSObjectProtocol] = []
  private var isStarted = false

  init(
    connectivity: any ConnectivityControlling,
    workspaceCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
    pathMonitor: any NetworkPathMonitoring = SystemNetworkPathMonitor()
  ) {
    self.connectivity = connectivity
    self.workspaceCenter = workspaceCenter
    self.pathMonitor = pathMonitor
  }

  func start() {
    guard !isStarted else { return }
    isStarted = true
    let center = workspaceCenter
    observerTokens.append(
      center.addObserver(
        forName: NSWorkspace.willSleepNotification, object: nil, queue: nil
      ) { [weak self] _ in
        self?.connectivity.setSuspended(true)
      })
    observerTokens.append(
      center.addObserver(
        forName: NSWorkspace.didWakeNotification, object: nil, queue: nil
      ) { [weak self] _ in
        self?.connectivity.setSuspended(false)
      })
    pathMonitor.start { [weak self] snapshot in
      self?.handle(snapshot)
    }
  }

  func stop() {
    guard isStarted else { return }
    isStarted = false
    for token in observerTokens {
      workspaceCenter.removeObserver(token)
    }
    observerTokens.removeAll()
    pathMonitor.cancel()
  }

  private func handle(_ snapshot: NetworkPathSnapshot) {
    let shouldImprove = state.withLock { state -> Bool in
      defer { state.previous = snapshot }
      guard let previous = state.previous else { return false }
      if !previous.isSatisfied && snapshot.isSatisfied { return true }
      guard previous.isSatisfied, snapshot.isSatisfied else { return false }
      return previous.interfaceTypes != snapshot.interfaceTypes
        || previous.isExpensive != snapshot.isExpensive
        || previous.isConstrained != snapshot.isConstrained
    }
    if shouldImprove {
      connectivity.improved()
    }
  }
}
