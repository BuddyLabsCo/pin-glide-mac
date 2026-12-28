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
  private struct State {
    var started = false
    var cancelled = false
  }

  private let monitor = NWPathMonitor()
  private let queue = DispatchQueue(label: "com.buddylabs.pinglide.network-path", qos: .utility)
  private let state = OSAllocatedUnfairLock(initialState: State())

  func start(handler: @escaping @Sendable (NetworkPathSnapshot) -> Void) {
    state.withLock { state in
      guard !state.started, !state.cancelled else { return }
      state.started = true
      monitor.pathUpdateHandler = { path in
        handler(Self.snapshot(from: path))
      }
      monitor.start(queue: queue)
    }
  }

  func cancel() {
    state.withLock { state in
      state.cancelled = true
      guard state.started else { return }
      state.started = false
      monitor.cancel()
    }
  }

  deinit {
    cancel()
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
  private let core: ConnectivityMonitorCore

  init(
    connectivity: any ConnectivityControlling,
    workspaceCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
    pathMonitor: any NetworkPathMonitoring = SystemNetworkPathMonitor()
  ) {
    core = ConnectivityMonitorCore(
      connectivity: connectivity,
      workspaceCenter: workspaceCenter,
      pathMonitor: pathMonitor
    )
  }

  func start() {
    core.start()
  }

  func stop() {
    core.stop()
  }
}

private final class ConnectivityMonitorCore: @unchecked Sendable {
  private struct ObserverToken: @unchecked Sendable {
    let value: NSObjectProtocol
  }

  private struct State {
    var previous: NetworkPathSnapshot?
    var isActive = false
    var observerTokens: [ObserverToken] = []
  }

  private let connectivity: any ConnectivityControlling
  private let workspaceCenter: NotificationCenter
  private let pathMonitor: any NetworkPathMonitoring
  private let state = OSAllocatedUnfairLock(initialState: State())

  init(
    connectivity: any ConnectivityControlling,
    workspaceCenter: NotificationCenter,
    pathMonitor: any NetworkPathMonitoring
  ) {
    self.connectivity = connectivity
    self.workspaceCenter = workspaceCenter
    self.pathMonitor = pathMonitor
  }

  deinit {
    stop()
  }

  func start() {
    let started = state.withLock { state -> Bool in
      guard !state.isActive else { return false }
      state.isActive = true
      return true
    }
    guard started else { return }
    let center = workspaceCenter
    let willToken = center.addObserver(
      forName: NSWorkspace.willSleepNotification, object: nil, queue: nil
    ) { [weak self] _ in
      self?.forwardSuspended(true)
    }
    let didToken = center.addObserver(
      forName: NSWorkspace.didWakeNotification, object: nil, queue: nil
    ) { [weak self] _ in
      self?.forwardSuspended(false)
    }
    let tokens = [ObserverToken(value: willToken), ObserverToken(value: didToken)]
    let active = state.withLock { state -> Bool in
      guard state.isActive else { return false }
      state.observerTokens = tokens
      return true
    }
    guard active else {
      for token in tokens {
        center.removeObserver(token.value)
      }
      return
    }
    pathMonitor.start { [weak self] snapshot in
      self?.handle(snapshot)
    }
    if !state.withLock({ $0.isActive }) {
      pathMonitor.cancel()
    }
  }

  func stop() {
    let (wasActive, tokens) = state.withLock { state -> (Bool, [ObserverToken]) in
      guard state.isActive else { return (false, []) }
      state.isActive = false
      let tokens = state.observerTokens
      state.observerTokens.removeAll()
      return (true, tokens)
    }
    guard wasActive else { return }
    for token in tokens {
      workspaceCenter.removeObserver(token.value)
    }
    pathMonitor.cancel()
  }

  private func forwardSuspended(_ suspended: Bool) {
    state.withLock { state in
      guard state.isActive else { return }
      connectivity.setSuspended(suspended)
    }
  }

  private func handle(_ snapshot: NetworkPathSnapshot) {
    state.withLock { state in
      guard state.isActive else { return }
      defer { state.previous = snapshot }
      guard let previous = state.previous else { return }
      let shouldImprove: Bool
      if !previous.isSatisfied && snapshot.isSatisfied {
        shouldImprove = true
      } else if previous.isSatisfied && snapshot.isSatisfied {
        shouldImprove =
          previous.interfaceTypes != snapshot.interfaceTypes
          || previous.isExpensive != snapshot.isExpensive
          || previous.isConstrained != snapshot.isConstrained
      } else {
        shouldImprove = false
      }
      if shouldImprove {
        connectivity.improved()
      }
    }
  }
}
