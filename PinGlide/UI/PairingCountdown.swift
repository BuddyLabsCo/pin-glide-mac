import Foundation

/// Countdown anchored to Core's `PairingQr.remainingSeconds`, capped at five minutes.
struct PairingCountdown: Equatable, Sendable {
  static let maximumSeconds: UInt64 = 300

  let totalSeconds: UInt64
  let startedAt: Date

  init(seconds: UInt64, startedAt: Date) {
    totalSeconds = min(seconds, Self.maximumSeconds)
    self.startedAt = startedAt
  }

  func remaining(at date: Date) -> UInt64 {
    let elapsed = date.timeIntervalSince(startedAt)
    guard elapsed > 0 else { return totalSeconds }
    let wholeSeconds = UInt64(elapsed.rounded(.down))
    return wholeSeconds >= totalSeconds ? 0 : totalSeconds - wholeSeconds
  }

  func formatted(at date: Date) -> String {
    let remaining = Int(remaining(at: date))
    return String(format: "%02d:%02d", remaining / 60, remaining % 60)
  }
}
