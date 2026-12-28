import Foundation
import os

public enum PopupExpiryDuration: Equatable, Sendable {
  case seconds(UInt64)
  case unreachable

  public static let defaultSeconds: UInt64 = 30

  /// Parses the Host arbitrary-precision positive duration string; overflow is unreachable.
  public static func parse(_ raw: String) -> PopupExpiryDuration {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard HostSettings.isValidPopupDuration(trimmed) else {
      return .seconds(defaultSeconds)
    }
    guard let value = UInt64(trimmed), value > 0 else {
      return .unreachable
    }
    return .seconds(value)
  }
}

@MainActor
public protocol PopupExpiryScheduling: AnyObject {
  func schedule(
    duration: PopupExpiryDuration,
    onExpire: @escaping @MainActor () -> Void
  ) -> UUID?
  func cancel(_ token: UUID)
  func cancelAll()
}

public protocol PopupMonotonicClock: Sendable {
  func now() -> ContinuousClock.Instant
  func sleep(for duration: Duration) async throws
}

public struct ContinuousPopupClock: PopupMonotonicClock {
  private let clock = ContinuousClock()

  public init() {}

  public func now() -> ContinuousClock.Instant {
    clock.now
  }

  public func sleep(for duration: Duration) async throws {
    try await Task.sleep(for: duration, clock: clock)
  }
}

/// Strict bounded expiry against a monotonic continuous clock that advances across sleep.
@MainActor
public final class ContinuousPopupExpiryScheduler: PopupExpiryScheduling {
  public static let maxChunkSeconds: UInt64 = 30 * 24 * 60 * 60

  private let clock: any PopupMonotonicClock
  private let tasks = OSAllocatedUnfairLock<[UUID: Task<Void, Never>]>(initialState: [:])

  public init(clock: any PopupMonotonicClock = ContinuousPopupClock()) {
    self.clock = clock
  }

  deinit {
    let all = tasks.withLock { state -> [Task<Void, Never>] in
      let values = Array(state.values)
      state.removeAll()
      return values
    }
    for task in all {
      task.cancel()
    }
  }

  public func schedule(
    duration: PopupExpiryDuration,
    onExpire: @escaping @MainActor () -> Void
  ) -> UUID? {
    guard case .seconds(let seconds) = duration, seconds > 0 else {
      return nil
    }
    let token = UUID()
    let clock = self.clock
    let task = Task { @MainActor [weak self] in
      let completed = await Self.wait(seconds: seconds, clock: clock)
      guard completed, !Task.isCancelled else { return }
      self?.removeTask(token)
      onExpire()
    }
    tasks.withLock { $0[token] = task }
    return token
  }

  public func cancel(_ token: UUID) {
    let task = tasks.withLock { $0.removeValue(forKey: token) }
    task?.cancel()
  }

  public func cancelAll() {
    let all = tasks.withLock { state -> [Task<Void, Never>] in
      let values = Array(state.values)
      state.removeAll()
      return values
    }
    for task in all {
      task.cancel()
    }
  }

  nonisolated private func removeTask(_ token: UUID) {
    _ = tasks.withLock { $0.removeValue(forKey: token) }
  }

  static func wait(
    seconds: UInt64,
    clock: any PopupMonotonicClock
  ) async -> Bool {
    var remaining = seconds
    while remaining > 0 {
      if Task.isCancelled {
        return false
      }
      let chunk = min(remaining, maxChunkSeconds)
      let start = clock.now()
      do {
        try await clock.sleep(for: .seconds(Int64(chunk)))
      } catch {
        return false
      }
      if Task.isCancelled {
        return false
      }
      let elapsed = elapsedSecondsCeil(start.duration(to: clock.now()))
      if elapsed >= remaining {
        remaining = 0
      } else {
        remaining -= elapsed
      }
    }
    return true
  }

  static func elapsedSecondsCeil(_ elapsed: Duration) -> UInt64 {
    let components = elapsed.components
    guard components.seconds >= 0 else { return 0 }
    let whole = UInt64(components.seconds)
    guard components.attoseconds > 0 else { return whole }
    return whole == .max ? whole : whole + 1
  }
}
