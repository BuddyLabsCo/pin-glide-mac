import Foundation
import os

public protocol MainQueueScheduling: Sendable {
  func schedule(_ work: @escaping @Sendable () -> Void)
}

public struct DispatchMainQueueScheduler: MainQueueScheduling {
  public init() {}

  public func schedule(_ work: @escaping @Sendable () -> Void) {
    DispatchQueue.main.async(execute: work)
  }
}

/// Edge-triggered wake coalescer handed to Receiver Core as its foreign `EventWaker`.
///
/// `wake()` may be invoked from any Tokio worker thread and never re-enters Core. It flips
/// `drainScheduled` from false to true under a lock and schedules one main-queue turn. The
/// main-actor drain resets `drainScheduled` before calling the drain handler so events that
/// arrive while draining schedule a follow-up turn.
public final class EventWaker: @unchecked Sendable {
  private let drainScheduled = OSAllocatedUnfairLock(initialState: false)
  private let scheduler: any MainQueueScheduling
  private let drainHandler: @MainActor @Sendable () -> Void

  public init(
    scheduler: any MainQueueScheduling = DispatchMainQueueScheduler(),
    drain: @escaping @MainActor @Sendable () -> Void
  ) {
    self.scheduler = scheduler
    self.drainHandler = drain
  }

  public func wake() {
    let shouldSchedule = drainScheduled.withLock { scheduled -> Bool in
      guard !scheduled else { return false }
      scheduled = true
      return true
    }
    guard shouldSchedule else { return }
    scheduler.schedule { [self] in
      MainActor.assumeIsolated {
        performScheduledDrain()
      }
    }
  }

  @MainActor
  private func performScheduledDrain() {
    drainScheduled.withLock { $0 = false }
    drainHandler()
  }
}
