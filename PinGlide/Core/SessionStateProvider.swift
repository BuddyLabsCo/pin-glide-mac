import Foundation
import os

/// Lock-free mirror of the unlocked session epoch handed to Receiver Core.
///
/// The mirror starts fail-closed (`nil`). Hosts update it before submitting `.sessionLocked`
/// or `.sessionUnlocked(epoch:)`; Core reads it from foreign callbacks without ever hopping
/// to the main actor.
public final class SessionStateProvider: SessionEpochSource, @unchecked Sendable {
  private let mirror = OSAllocatedUnfairLock<UInt64?>(initialState: nil)

  public init() {}

  public func unlockedEpoch() -> UInt64? {
    mirror.withLock { $0 }
  }

  public func updateLocked() {
    mirror.withLock { $0 = nil }
  }

  public func updateUnlocked(_ epoch: UInt64) {
    mirror.withLock { $0 = epoch }
  }

  public func submitLocked(to client: any ReceiverCoreClient) throws {
    updateLocked()
    try client.submit(command: .sessionLocked)
  }

  public func submitUnlocked(epoch: UInt64, to client: any ReceiverCoreClient) throws {
    updateUnlocked(epoch)
    try client.submit(command: .sessionUnlocked(epoch: epoch))
  }
}
