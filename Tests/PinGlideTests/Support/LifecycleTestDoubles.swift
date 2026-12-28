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
    var shouldThrow: Bool
  }

  private let lock: OSAllocatedUnfairLock<State>

  init(status: LoginItemStatus = .enabled, shouldThrow: Bool = false) {
    lock = OSAllocatedUnfairLock(initialState: State(status: status, shouldThrow: shouldThrow))
  }

  var status: LoginItemStatus {
    lock.withLock { $0.status }
  }

  var registerCount: Int {
    lock.withLock { $0.registerCount }
  }

  func setStatus(_ status: LoginItemStatus) {
    lock.withLock { $0.status = status }
  }

  func setShouldThrow(_ shouldThrow: Bool) {
    lock.withLock { $0.shouldThrow = shouldThrow }
  }

  func register() throws {
    let shouldThrow = lock.withLock { state -> Bool in
      state.registerCount += 1
      return state.shouldThrow
    }
    if shouldThrow {
      throw LifecycleTestError.loginItemFailure
    }
  }
}

@MainActor
final class ManualRetryScheduler: RetryScheduling {
  struct Entry {
    let id: UUID
    let delay: TimeInterval
    let work: @MainActor () -> Void
  }

  private(set) var entries: [Entry] = []
  private(set) var scheduledDelays: [TimeInterval] = []
  private(set) var cancelledTokens: [UUID] = []

  func schedule(after delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> UUID {
    let id = UUID()
    entries.append(Entry(id: id, delay: delay, work: work))
    scheduledDelays.append(delay)
    return id
  }

  func cancel(_ token: UUID) {
    cancelledTokens.append(token)
    entries.removeAll { $0.id == token }
  }

  func runNext() {
    entries.removeFirst().work()
  }
}

final class FakeNetworkPathMonitor: NetworkPathMonitoring, @unchecked Sendable {
  private struct State {
    var handler: (@Sendable (NetworkPathSnapshot) -> Void)?
    var started = false
    var cancelled = false
  }

  private let lock = OSAllocatedUnfairLock(initialState: State())

  var isStarted: Bool {
    lock.withLock { $0.started }
  }

  var isCancelled: Bool {
    lock.withLock { $0.cancelled }
  }

  func start(handler: @escaping @Sendable (NetworkPathSnapshot) -> Void) {
    lock.withLock { state in
      state.started = true
      state.handler = handler
    }
  }

  func cancel() {
    lock.withLock { $0.cancelled = true }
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

@MainActor
final class RuntimeHarness {
  let directory: URL
  let paths: StoragePaths
  let settingsStore: HostSettingsStore
  let localizationCenter = NotificationCenter()
  let localization: LocalizationController
  let environment = FakeApplicationEnvironment()
  let statusHost = FakeStatusItemHost()
  let client = FakeReceiverCoreClient()
  let connectivity = RecordingConnectivity()
  let sessionState = SessionStateProvider()
  let retryScheduler = ManualRetryScheduler()
  let pathMonitor = FakeNetworkPathMonitor()
  let distributedCenter = NotificationCenter()
  let workspaceCenter = NotificationCenter()
  let activator = FakeExistingInstanceActivator()
  let loginItemService = FakeLoginItemService()
  let teardownCounter = CounterBox()
  let makeCoreCounter = CounterBox()
  let notifications = NotificationRecorder()
  let exits = ExitRecorder()

  var sessionUnlocked: Bool? = true
  var launchMode: LaunchMode = .silentLogin
  var currentPID: pid_t = 4_000
  var onClosePopupsCount = 0
  var onTeardownHookCount = 0
  var shouldFailCore = false
  var onMakeCore: (@MainActor () -> Void)?
  var coreTeardownRecorder: OrderRecorder?
  var loginItemExecutor: @Sendable (@escaping @Sendable () -> Void) -> Void = { work in
    work()
  }
  private(set) var runtime: AppRuntimeController?

  init(
    launchMode: LaunchMode = .silentLogin,
    sessionUnlocked: Bool? = true,
    status: RegistrationStatus = .registered,
    localizationPreference: HostLanguage = .english
  ) throws {
    directory = try makeTemporaryDirectory(prefix: "pinglide-lifecycle")
    paths = StoragePaths(applicationSupportDirectory: directory)
    settingsStore = HostSettingsStore(paths: paths)
    localization = LocalizationController(
      preference: localizationPreference,
      bundle: .main,
      notificationCenter: localizationCenter,
      preferredLanguages: {
        [localizationPreference == .chinese ? "zh-Hans-CN" : "en-US"]
      }
    )
    self.launchMode = launchMode
    self.sessionUnlocked = sessionUnlocked
    client.registration.snapshotValue = RegistrationSnapshot(status: status, pairings: [])
  }

  @discardableResult
  func start() -> AppRuntimeController {
    let controller = makeRuntime()
    runtime = controller
    controller.start()
    return controller
  }

  func makeRuntime() -> AppRuntimeController {
    let teardownRecorder = coreTeardownRecorder
    let dependencies = AppRuntimeController.Dependencies(
      paths: paths,
      environment: environment,
      localization: localization,
      reduceMotion: ReduceMotionObserver(notificationCenter: NotificationCenter()) { false },
      settingsStore: settingsStore,
      loginItemService: loginItemService,
      loginItemExecutor: loginItemExecutor,
      launchMode: launchMode,
      currentPID: currentPID,
      bundleIdentifier: "com.buddylabs.pinglide.test",
      instanceActivator: activator,
      postOpenMainNotification: { [notifications] name in
        notifications.append(name)
      },
      distributedCenter: distributedCenter,
      workspaceCenter: workspaceCenter,
      sessionQuery: { [weak self] in self?.sessionUnlocked },
      retryScheduler: retryScheduler,
      networkPathMonitor: pathMonitor,
      makeCore: { [self] in
        onMakeCore?()
        makeCoreCounter.increment()
        if shouldFailCore { throw LifecycleTestError.coreFailure }
        return CoreRuntime(
          client: client,
          connectivity: connectivity,
          sessionState: sessionState,
          teardown: { [teardownCounter] in
            teardownCounter.increment()
            teardownRecorder?.record("protectorTeardown")
          }
        )
      },
      makeStatusItemHost: { [statusHost] in statusHost },
      onClosePopupsForLock: { [self] in onClosePopupsCount += 1 },
      onTeardownHotkeysAndPanels: { [self] in onTeardownHookCount += 1 },
      exitProcess: { [exits] code in exits.append(code) }
    )
    return AppRuntimeController(dependencies: dependencies)
  }

  func cleanup() {
    runtime?.terminate()
    runtime = nil
    removeTemporaryDirectory(directory)
  }
}

@MainActor
final class SecondaryEnvironment {
  let environment: FakeApplicationEnvironment
  let activator: FakeExistingInstanceActivator
  let statusHost: FakeStatusItemHost
  let client: FakeReceiverCoreClient
  let connectivity: RecordingConnectivity
  let exits: ExitRecorder
  let notifications: NotificationRecorder
  let coreCreations: CounterBox
  let runtime: AppRuntimeController

  init(
    paths: StoragePaths,
    launchMode: LaunchMode = .explicit,
    currentPID: pid_t = 9_000,
    sessionUnlocked: Bool? = true
  ) {
    let environment = FakeApplicationEnvironment()
    let activator = FakeExistingInstanceActivator()
    let statusHost = FakeStatusItemHost()
    let client = FakeReceiverCoreClient()
    let connectivity = RecordingConnectivity()
    let exits = ExitRecorder()
    let notifications = NotificationRecorder()
    let coreCreations = CounterBox()
    let store = HostSettingsStore(paths: paths)
    let localization = LocalizationController(
      preference: .english,
      bundle: .main,
      notificationCenter: NotificationCenter(),
      preferredLanguages: { ["en-US"] }
    )
    let dependencies = AppRuntimeController.Dependencies(
      paths: paths,
      environment: environment,
      localization: localization,
      reduceMotion: ReduceMotionObserver(notificationCenter: NotificationCenter()) { false },
      settingsStore: store,
      loginItemService: FakeLoginItemService(),
      loginItemExecutor: { work in work() },
      launchMode: launchMode,
      currentPID: currentPID,
      bundleIdentifier: "com.buddylabs.pinglide.test",
      instanceActivator: activator,
      postOpenMainNotification: { name in notifications.append(name) },
      distributedCenter: NotificationCenter(),
      workspaceCenter: NotificationCenter(),
      sessionQuery: { sessionUnlocked },
      retryScheduler: ManualRetryScheduler(),
      networkPathMonitor: FakeNetworkPathMonitor(),
      makeCore: {
        coreCreations.increment()
        return CoreRuntime(
          client: client,
          connectivity: connectivity,
          sessionState: SessionStateProvider(),
          teardown: {}
        )
      },
      makeStatusItemHost: { statusHost },
      onClosePopupsForLock: {},
      onTeardownHotkeysAndPanels: {},
      exitProcess: { code in exits.append(code) }
    )
    self.environment = environment
    self.activator = activator
    self.statusHost = statusHost
    self.client = client
    self.connectivity = connectivity
    self.exits = exits
    self.notifications = notifications
    self.coreCreations = coreCreations
    self.runtime = AppRuntimeController(dependencies: dependencies)
  }

  func start() {
    runtime.start()
  }

  func cleanup() {
    runtime.terminate()
  }
}
