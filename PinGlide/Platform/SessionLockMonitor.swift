import AppKit
import CoreGraphics
import Foundation
import os

@MainActor
protocol RetryScheduling: AnyObject, Sendable {
  func schedule(after delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> UUID
  nonisolated func cancel(_ token: UUID)
}

@MainActor
final class TaskRetryScheduler: RetryScheduling {
  private struct State {
    var tasks: [UUID: Task<Void, Never>] = [:]
  }

  private let state = OSAllocatedUnfairLock(initialState: State())

  func schedule(after delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> UUID {
    let id = UUID()
    let delaySeconds = max(0, delay)
    let task = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(delaySeconds))
      guard !Task.isCancelled else { return }
      self?.removeTask(id)
      work()
    }
    state.withLock { $0.tasks[id] = task }
    return id
  }

  nonisolated func cancel(_ token: UUID) {
    let task = state.withLock { $0.tasks.removeValue(forKey: token) }
    task?.cancel()
  }

  nonisolated private func removeTask(_ id: UUID) {
    _ = state.withLock { $0.tasks.removeValue(forKey: id) }
  }

  deinit {
    let tasks = state.withLock { state -> [Task<Void, Never>] in
      let all = Array(state.tasks.values)
      state.tasks.removeAll()
      return all
    }
    for task in tasks {
      task.cancel()
    }
  }
}

@MainActor
final class SessionLockMonitor {
  static let screenLockedNotification = Notification.Name("com.apple.screenIsLocked")
  static let screenUnlockedNotification = Notification.Name("com.apple.screenIsUnlocked")

  private let distributedCenter: NotificationCenter
  private let workspaceCenter: NotificationCenter
  private let sessionState: SessionStateProvider
  private let client: any ReceiverCoreClient
  private let sessionQuery: @MainActor () -> Bool?
  private let retryScheduler: any RetryScheduling
  private let retryDelay: TimeInterval
  private let onClosePopupsForLock: @MainActor () -> Void

  nonisolated(unsafe) private var observerTokens:
    [(center: NotificationCenter, token: NSObjectProtocol)] = []
  nonisolated(unsafe) private var retryToken: UUID?
  private var currentEpoch: UInt64?
  private var nextEpoch: UInt64 = 1
  private var lockedSubmitted = false
  private var hasInitialConfirmation = false
  private var isStarted = false
  private var isStopped = false

  init(
    distributedCenter: NotificationCenter = DistributedNotificationCenter.default(),
    workspaceCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
    sessionState: SessionStateProvider,
    client: any ReceiverCoreClient,
    sessionQuery: @escaping @MainActor () -> Bool? = SessionLockMonitor.currentSessionUnlocked,
    retryScheduler: any RetryScheduling = TaskRetryScheduler(),
    retryDelay: TimeInterval = 1,
    onClosePopupsForLock: @escaping @MainActor () -> Void = {}
  ) {
    self.distributedCenter = distributedCenter
    self.workspaceCenter = workspaceCenter
    self.sessionState = sessionState
    self.client = client
    self.sessionQuery = sessionQuery
    self.retryScheduler = retryScheduler
    self.retryDelay = retryDelay
    self.onClosePopupsForLock = onClosePopupsForLock
  }

  deinit {
    for entry in observerTokens {
      entry.center.removeObserver(entry.token)
    }
    if let retryToken {
      retryScheduler.cancel(retryToken)
    }
  }

  static func currentSessionUnlocked() -> Bool? {
    sessionUnlocked(from: CGSessionCopyCurrentDictionary() as? [String: Any])
  }

  static func sessionUnlocked(from dictionary: [String: Any]?) -> Bool? {
    guard let dictionary else { return nil }
    let onConsole = boolValue(dictionary["kCGSSessionOnConsoleKey"])
    let screenLocked = boolValue(dictionary["CGSSessionScreenIsLocked"])
    return onConsole && !screenLocked
  }

  private static func boolValue(_ value: Any?) -> Bool {
    if let number = value as? NSNumber { return number.boolValue }
    if let bool = value as? Bool { return bool }
    return false
  }

  func start() {
    guard !isStarted, !isStopped else { return }
    isStarted = true
    observe(distributedCenter, Self.screenLockedNotification) { [weak self] in
      self?.handleLockSignal()
    }
    observe(distributedCenter, Self.screenUnlockedNotification) { [weak self] in
      self?.reconcile()
    }
    observe(workspaceCenter, NSWorkspace.sessionDidResignActiveNotification) { [weak self] in
      self?.handleLockSignal()
    }
    observe(workspaceCenter, NSWorkspace.sessionDidBecomeActiveNotification) { [weak self] in
      self?.reconcile()
    }
    observe(workspaceCenter, NSWorkspace.screensDidWakeNotification) { [weak self] in
      self?.reconcile()
    }
    reconcile()
  }

  func stop() {
    guard !isStopped else { return }
    isStopped = true
    for entry in observerTokens {
      entry.center.removeObserver(entry.token)
    }
    observerTokens.removeAll()
    cancelRetry()
  }

  private func observe(
    _ center: NotificationCenter,
    _ name: Notification.Name,
    handler: @escaping @MainActor @Sendable () -> Void
  ) {
    let token = MainActorNotificationObserver.observe(
      center: center, name: name, object: nil, handler: handler)
    observerTokens.append((center, token))
  }

  private func handleLockSignal() {
    guard !isStopped else { return }
    hasInitialConfirmation = true
    cancelRetry()
    transitionToLocked()
  }

  private func reconcile() {
    guard !isStopped else { return }
    switch sessionQuery() {
    case .some(true):
      hasInitialConfirmation = true
      cancelRetry()
      transitionToUnlocked()
    case .some(false):
      hasInitialConfirmation = true
      cancelRetry()
      transitionToLocked()
    case .none:
      if hasInitialConfirmation {
        transitionToLocked()
      } else {
        scheduleRetry()
      }
    }
  }

  private func transitionToLocked() {
    guard !isStopped else { return }
    if currentEpoch == nil && lockedSubmitted { return }
    currentEpoch = nil
    lockedSubmitted = true
    sessionState.updateLocked()
    onClosePopupsForLock()
    try? client.submit(command: .sessionLocked)
  }

  private func transitionToUnlocked() {
    guard !isStopped else { return }
    guard currentEpoch == nil else { return }
    let epoch = nextEpoch
    nextEpoch += 1
    currentEpoch = epoch
    lockedSubmitted = false
    sessionState.updateUnlocked(epoch)
    try? client.submit(command: .sessionUnlocked(epoch: epoch))
  }

  private func scheduleRetry() {
    guard retryToken == nil else { return }
    retryToken = retryScheduler.schedule(after: retryDelay) { [weak self] in
      guard let self, !self.isStopped else { return }
      self.retryToken = nil
      self.reconcile()
    }
  }

  private func cancelRetry() {
    guard let retryToken else { return }
    retryScheduler.cancel(retryToken)
    self.retryToken = nil
  }
}
