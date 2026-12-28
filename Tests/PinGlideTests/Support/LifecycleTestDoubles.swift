import AppKit
import Foundation
import os

@testable import PinGlide

enum LifecycleTestError: Error {
  case coreFailure
  case loginItemFailure
}

final class CounterBox: Sendable {
  private let value = OSAllocatedUnfairLock(initialState: 0)
  var count: Int { value.withLock { $0 } }
  var isEmpty: Bool { count < 1 }
  func increment() { value.withLock { $0 += 1 } }
}

final class NotificationRecorder: Sendable {
  private let names = OSAllocatedUnfairLock<[Notification.Name]>(initialState: [])
  var recorded: [Notification.Name] { names.withLock { $0 } }
  func append(_ name: Notification.Name) { names.withLock { $0.append(name) } }
}

final class ExitRecorder: Sendable {
  private let codes = OSAllocatedUnfairLock<[Int32]>(initialState: [])
  var recorded: [Int32] { codes.withLock { $0 } }
  func append(_ code: Int32) { codes.withLock { $0.append(code) } }
}

final class OrderRecorder: Sendable {
  private let events = OSAllocatedUnfairLock<[String]>(initialState: [])
  var recorded: [String] { events.withLock { $0 } }
  func record(_ event: String) { events.withLock { $0.append(event) } }
  func reset() { events.withLock { $0.removeAll() } }
}

@MainActor
func invokeMenuItem(_ item: NSMenuItem) {
  guard let action = item.action, let target = item.target as? NSObject else { return }
  _ = target.perform(action, with: item)
}

@MainActor
final class FakeApplicationEnvironment: ApplicationEnvironment {
  struct Activity {
    let options: ProcessInfo.ActivityOptions
    let reason: String
    let token: NSObject
  }

  var activationPolicy: NSApplication.ActivationPolicy = .accessory
  private(set) var policyHistory: [NSApplication.ActivationPolicy] = []
  var mainMenu: NSMenu?
  var windowsMenu: NSMenu?
  private(set) var activateCount = 0
  private(set) var unhideCount = 0
  private(set) var terminateCount = 0
  private(set) var activities: [Activity] = []
  private(set) var endedActivities: [NSObject] = []
  var onEndActivity: (@MainActor (NSObject) -> Void)?

  @discardableResult
  func setActivationPolicy(_ policy: NSApplication.ActivationPolicy) -> Bool {
    policyHistory.append(policy)
    activationPolicy = policy
    return true
  }

  func activateApplication() {
    activateCount += 1
  }

  func unhideApplication() {
    unhideCount += 1
  }

  func beginActivity(options: ProcessInfo.ActivityOptions, reason: String) -> NSObjectProtocol {
    let activity = Activity(options: options, reason: reason, token: NSObject())
    activities.append(activity)
    return activity.token
  }

  func endActivity(_ activity: NSObjectProtocol) {
    guard let object = activity as? NSObject else { return }
    endedActivities.append(object)
    onEndActivity?(object)
  }

  func terminateApplication() {
    terminateCount += 1
  }
}

@MainActor
final class FakeStatusItemHost: StatusItemHosting {
  struct Configuration {
    let image: NSImage
    let toolTip: String
    let accessibilityTitle: String
  }

  var menu: NSMenu?
  private(set) var configuration: Configuration?
  private(set) var configureCount = 0
  private(set) var removed = false
  var onRemove: (@MainActor () -> Void)?

  var image: NSImage? { configuration?.image }
  var toolTip: String? { configuration?.toolTip }
  var accessibilityTitle: String? { configuration?.accessibilityTitle }

  func configure(image: NSImage, toolTip: String, accessibilityTitle: String) {
    configuration = Configuration(
      image: image, toolTip: toolTip, accessibilityTitle: accessibilityTitle)
    configureCount += 1
  }

  func remove() {
    removed = true
    onRemove?()
  }
}

@MainActor
final class FakeExistingInstanceActivator: ExistingInstanceActivating {
  struct Call: Equatable {
    let ownerPID: pid_t?
    let bundleIdentifier: String?
    let currentPID: pid_t
  }

  private(set) var calls: [Call] = []

  func activateExistingInstance(ownerPID: pid_t?, bundleIdentifier: String?, currentPID: pid_t) {
    calls.append(
      Call(ownerPID: ownerPID, bundleIdentifier: bundleIdentifier, currentPID: currentPID))
  }
}

final class FakeLoginItemService: LoginItemService {
  private struct State {
    var status: LoginItemStatus
    var registerCount = 0
    var unregisterCount = 0
    var openSettingsCount = 0
    var shouldThrow: Bool
    var postRegisterStatus: LoginItemStatus?
    var shouldThrowOnUnregister: Bool
    var postUnregisterStatus: LoginItemStatus?
  }

  private let lock: OSAllocatedUnfairLock<State>

  init(
    status: LoginItemStatus = .enabled,
    shouldThrow: Bool = false,
    postRegisterStatus: LoginItemStatus? = nil
  ) {
    lock = OSAllocatedUnfairLock(
      initialState: State(
        status: status, shouldThrow: shouldThrow, postRegisterStatus: postRegisterStatus,
        shouldThrowOnUnregister: false, postUnregisterStatus: nil))
  }

  var status: LoginItemStatus {
    lock.withLock { $0.status }
  }

  var registerCount: Int {
    lock.withLock { $0.registerCount }
  }

  var unregisterCount: Int {
    lock.withLock { $0.unregisterCount }
  }

  var openSettingsCount: Int {
    lock.withLock { $0.openSettingsCount }
  }

  func setStatus(_ status: LoginItemStatus) {
    lock.withLock { $0.status = status }
  }

  func setShouldThrow(_ shouldThrow: Bool) {
    lock.withLock { $0.shouldThrow = shouldThrow }
  }

  func setPostRegisterStatus(_ status: LoginItemStatus?) {
    lock.withLock { $0.postRegisterStatus = status }
  }

  func setShouldThrowOnUnregister(_ shouldThrow: Bool) {
    lock.withLock { $0.shouldThrowOnUnregister = shouldThrow }
  }

  func setPostUnregisterStatus(_ status: LoginItemStatus?) {
    lock.withLock { $0.postUnregisterStatus = status }
  }

  func register() throws {
    let shouldThrow = lock.withLock { state -> Bool in
      state.registerCount += 1
      if let post = state.postRegisterStatus {
        state.status = post
      }
      return state.shouldThrow
    }
    if shouldThrow {
      throw LifecycleTestError.loginItemFailure
    }
  }

  func unregister() throws {
    let shouldThrow = lock.withLock { state -> Bool in
      state.unregisterCount += 1
      if let post = state.postUnregisterStatus {
        state.status = post
      }
      return state.shouldThrowOnUnregister
    }
    if shouldThrow {
      throw LifecycleTestError.loginItemFailure
    }
  }

  @MainActor
  func openSystemSettingsLoginItems() {
    lock.withLock { $0.openSettingsCount += 1 }
  }
}

@MainActor
final class ManualRetryScheduler: RetryScheduling {
  struct Entry: @unchecked Sendable {
    let id: UUID
    let delay: TimeInterval
    let work: @MainActor () -> Void
  }

  private struct State: Sendable {
    var entries: [Entry] = []
    var scheduledDelays: [TimeInterval] = []
    var cancelledTokens: [UUID] = []
  }

  private let state = OSAllocatedUnfairLock(initialState: State())

  var entries: [Entry] { state.withLock { $0.entries } }
  var scheduledDelays: [TimeInterval] { state.withLock { $0.scheduledDelays } }
  var cancelledTokens: [UUID] { state.withLock { $0.cancelledTokens } }

  func schedule(after delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> UUID {
    let id = UUID()
    let entry = Entry(id: id, delay: delay, work: work)
    state.withLock { state in
      state.entries.append(entry)
      state.scheduledDelays.append(delay)
    }
    return id
  }

  nonisolated func cancel(_ token: UUID) {
    state.withLock { state in
      state.cancelledTokens.append(token)
      state.entries.removeAll { $0.id == token }
    }
  }

  func runNext() {
    let entry: Entry? = state.withLock { $0.entries.isEmpty ? nil : $0.entries.removeFirst() }
    if let entry {
      entry.work()
    }
  }
}

final class FakeNetworkPathMonitor: NetworkPathMonitoring, @unchecked Sendable {
  private struct State {
    var handler: (@Sendable (NetworkPathSnapshot) -> Void)?
    var started = false
    var cancelled = false
    var onCancel: (@Sendable () -> Void)?
  }

  private let lock = OSAllocatedUnfairLock(initialState: State())

  var isStarted: Bool {
    lock.withLock { $0.started }
  }

  var isCancelled: Bool {
    lock.withLock { $0.cancelled }
  }

  var onCancel: (@Sendable () -> Void)? {
    get { lock.withLock { $0.onCancel } }
    set { lock.withLock { $0.onCancel = newValue } }
  }

  func start(handler: @escaping @Sendable (NetworkPathSnapshot) -> Void) {
    lock.withLock { state in
      state.started = true
      state.handler = handler
    }
  }

  func cancel() {
    let callback = lock.withLock { state -> (@Sendable () -> Void)? in
      state.cancelled = true
      return state.onCancel
    }
    callback?()
  }

  func emit(_ snapshot: NetworkPathSnapshot) {
    let handler = lock.withLock { $0.handler }
    handler?(snapshot)
  }
}

final class RecordingConnectivity: ConnectivityControlling, @unchecked Sendable {
  private struct State {
    var suspended: [Bool] = []
    var improvedCount = 0
  }

  private let lock = OSAllocatedUnfairLock(initialState: State())

  var suspendedValues: [Bool] {
    lock.withLock { $0.suspended }
  }

  var improvedCount: Int {
    lock.withLock { $0.improvedCount }
  }

  func setSuspended(_ suspended: Bool) {
    lock.withLock { $0.suspended.append(suspended) }
  }

  func improved() {
    lock.withLock { $0.improvedCount += 1 }
  }
}
