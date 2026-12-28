import AppKit
import Foundation
import os

@testable import PinGlide

@MainActor
final class FakePopupWindowHost: PopupWindowHosting {
  struct Presentation {
    let order: UInt64
    let state: PopupCardState
    let cardFrame: CGRect
    let animated: Bool
  }

  struct FrameUpdate: Equatable {
    let frames: [UInt64: CGRect]
    let animated: Bool
    let duration: TimeInterval
  }

  struct Dismissal: Equatable {
    let order: UInt64
    let animated: Bool
  }

  private(set) var presentations: [Presentation] = []
  private(set) var frameUpdates: [FrameUpdate] = []
  private(set) var dismissals: [Dismissal] = []
  private(set) var dismissAllCount = 0
  private(set) var activeOrders: [UInt64] = []
  private(set) var frames: [UInt64: CGRect] = [:]
  private(set) var latestStates: [UInt64: PopupCardState] = [:]

  var visibleOrders: [UInt64] {
    activeOrders
  }

  func present(
    state: PopupCardState,
    cardFrame: CGRect,
    localization: LocalizationController,
    reduceMotion: ReduceMotionObserver,
    animated: Bool
  ) {
    let order = state.order
    presentations.append(
      Presentation(order: order, state: state, cardFrame: cardFrame, animated: animated))
    latestStates[order] = state
    frames[order] = cardFrame
    activeOrders.removeAll { $0 == order }
    activeOrders.append(order)
  }

  func updateFrames(
    _ frames: [UInt64: CGRect], animated: Bool, duration: TimeInterval
  ) {
    frameUpdates.append(
      FrameUpdate(frames: frames, animated: animated, duration: duration))
    for (order, frame) in frames {
      self.frames[order] = frame
    }
  }

  func dismiss(order: UInt64, animated: Bool) {
    dismissals.append(Dismissal(order: order, animated: animated))
    activeOrders.removeAll { $0 == order }
    frames.removeValue(forKey: order)
  }

  func dismissAllImmediately() {
    dismissAllCount += 1
    activeOrders.removeAll()
    frames.removeAll()
  }

  func state(for order: UInt64) -> PopupCardState? {
    latestStates[order]
  }

  func frame(for order: UInt64) -> CGRect? {
    frames[order]
  }
}

@MainActor
final class ManualPopupExpiryScheduler: PopupExpiryScheduling {
  struct Entry: @unchecked Sendable {
    let id: UUID
    let duration: PopupExpiryDuration
    let onExpire: @MainActor () -> Void
  }

  private(set) var entries: [Entry] = []
  private(set) var allScheduledDurations: [PopupExpiryDuration] = []
  private(set) var cancelledTokens: [UUID] = []

  var scheduledDurations: [PopupExpiryDuration] {
    entries.map(\.duration)
  }

  func schedule(
    duration: PopupExpiryDuration,
    onExpire: @escaping @MainActor () -> Void
  ) -> UUID? {
    allScheduledDurations.append(duration)
    guard case .seconds = duration else { return nil }
    let entry = Entry(id: UUID(), duration: duration, onExpire: onExpire)
    entries.append(entry)
    return entry.id
  }

  func cancel(_ token: UUID) {
    cancelledTokens.append(token)
    entries.removeAll { $0.id == token }
  }

  func cancelAll() {
    cancelledTokens.append(contentsOf: entries.map(\.id))
    entries.removeAll()
  }

  @discardableResult
  func fireNext() -> Bool {
    guard !entries.isEmpty else { return false }
    let entry = entries.removeFirst()
    entry.onExpire()
    return true
  }

  func fireAll() {
    let all = entries
    entries.removeAll()
    for entry in all {
      entry.onExpire()
    }
  }
}

final class FakePopupClock: PopupMonotonicClock, @unchecked Sendable {
  private struct State {
    var current: ContinuousClock.Instant
    var sleeps: [Duration] = []
    var overshoot: Duration
  }

  private let state: OSAllocatedUnfairLock<State>

  init(overshoot: Duration = .zero) {
    state = OSAllocatedUnfairLock(
      initialState: State(current: ContinuousClock().now, overshoot: overshoot))
  }

  var sleeps: [Duration] {
    state.withLock { $0.sleeps }
  }

  func now() -> ContinuousClock.Instant {
    state.withLock { $0.current }
  }

  func sleep(for duration: Duration) async throws {
    if Task.isCancelled {
      throw CancellationError()
    }
    state.withLock { state in
      state.sleeps.append(duration)
      state.current = state.current.advanced(by: duration + state.overshoot)
    }
  }
}

@MainActor
final class PopupTopologyBox {
  var topology: DisplayTopology

  init(_ topology: DisplayTopology) {
    self.topology = topology
  }
}

@MainActor
final class PopupStackHarness {
  let directory: URL
  let paths: StoragePaths
  let settingsStore: HostSettingsStore
  let sessionState = SessionStateProvider()
  let localization: LocalizationController
  let reduceMotionControl: ControllableReduceMotion
  let reduceMotion: ReduceMotionObserver
  let client = FakeReceiverCoreClient()
  let clipboard = RecordingClipboardPasteboard()
  let host = FakePopupWindowHost()
  let scheduler = ManualPopupExpiryScheduler()
  let notificationCenter = NotificationCenter()
  let topologyBox: PopupTopologyBox
  let controller: PopupStackController

  init(
    topology: DisplayTopology = makeTestTopology(count: 2),
    duration: String = "30",
    popupDisplay: Int32? = nil,
    unlockedEpoch: UInt64? = 1,
    reduceMotionEnabled: Bool = false
  ) throws {
    directory = try makeTemporaryDirectory(prefix: "pinglide-popups")
    paths = StoragePaths(applicationSupportDirectory: directory)
    settingsStore = HostSettingsStore(paths: paths)
    try settingsStore.save(
      HostSettings(popupDurationSeconds: duration, popupDisplay: popupDisplay))
    if let unlockedEpoch {
      sessionState.updateUnlocked(unlockedEpoch)
    }
    localization = LocalizationController(
      preference: .english,
      bundle: .main,
      notificationCenter: NotificationCenter(),
      preferredLanguages: { ["en-US"] }
    )
    reduceMotionControl = ControllableReduceMotion(reduceMotionEnabled)
    reduceMotion = reduceMotionControl.makeObserver()
    topologyBox = PopupTopologyBox(topology)
    controller = PopupStackController(
      client: client,
      settingsStore: settingsStore,
      localization: localization,
      reduceMotion: reduceMotion,
      sessionState: sessionState,
      clipboardWriter: OtpClipboardWriter(
        sessionState: sessionState, pasteboard: clipboard),
      displayTopologyProvider: { [topologyBox] in topologyBox.topology },
      windowHost: host,
      expiryScheduler: scheduler,
      notificationCenter: notificationCenter
    )
  }

  func cleanup() {
    controller.teardown()
    removeTemporaryDirectory(directory)
  }
}

func makeReceivedSms(
  order: UInt64,
  body: String = "Test SMS verification code: 482913.",
  senderName: String = "Pixel 9 Pro",
  otp: String = "",
  source: FakePopupSourceHandle? = nil,
  displayEpoch: UInt64? = 1,
  arrivalEpoch: UInt64? = nil,
  time: Date = Date(timeIntervalSince1970: 1_000)
) -> ReceivedSms {
  let resolvedSource = source ?? FakePopupSourceHandle(order: order)
  let arrival = Arrival(time: time, order: order, unlockedEpoch: arrivalEpoch)
  let original = SmsOriginal(
    arrival: arrival, sourceTime: time, pairingId: "pairing-1", body: body)
  return ReceivedSms(
    original: original,
    senderName: senderName,
    source: resolvedSource,
    displayEpoch: displayEpoch,
    otp: otp
  )
}
