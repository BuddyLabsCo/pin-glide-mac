import AppKit
import Foundation
import os

@testable import PinGlide

final class FakeKEKKeychain: KEKKeychain {
  private struct State {
    var stored: [String: Data] = [:]
    var readOverrides: [KeychainReadResult?] = []
    var writeOverrides: [KeychainWriteResult?] = []
    var readCount = 0
    var writeCount = 0
    var createdValues: [Data] = []
  }

  private let lock = OSAllocatedUnfairLock(initialState: State())

  var readCount: Int {
    lock.withLock { $0.readCount }
  }

  var writeCount: Int {
    lock.withLock { $0.writeCount }
  }

  var createdValues: [Data] {
    lock.withLock { $0.createdValues }
  }

  func enqueueRead(_ result: KeychainReadResult?) {
    lock.withLock { $0.readOverrides.append(result) }
  }

  func enqueueWrite(_ result: KeychainWriteResult?) {
    lock.withLock { $0.writeOverrides.append(result) }
  }

  func seed(service: String, account: String, value: Data) {
    lock.withLock { state in
      state.stored["\(service)|\(account)"] = value
    }
  }

  func storedValue(service: String, account: String) -> Data? {
    lock.withLock { $0.stored["\(service)|\(account)"] }
  }

  func read(service: String, account: String) -> KeychainReadResult {
    lock.withLock { state in
      state.readCount += 1
      if !state.readOverrides.isEmpty {
        let override = state.readOverrides.removeFirst()
        if let override { return override }
      }
      if let value = state.stored["\(service)|\(account)"] {
        return .found(value)
      }
      return .notFound
    }
  }

  func create(service: String, account: String, value: Data) -> KeychainWriteResult {
    lock.withLock { state in
      state.writeCount += 1
      if !state.writeOverrides.isEmpty {
        let override = state.writeOverrides.removeFirst()
        if let override { return override }
      }
      let key = "\(service)|\(account)"
      if state.stored[key] != nil {
        return .duplicate
      }
      state.stored[key] = value
      state.createdValues.append(value)
      return .created
    }
  }
}

final class ManualMainQueueScheduler: MainQueueScheduling {
  private let pending = OSAllocatedUnfairLock<[@Sendable () -> Void]>(initialState: [])

  var pendingCount: Int {
    pending.withLock { $0.count }
  }

  func schedule(_ work: @escaping @Sendable () -> Void) {
    pending.withLock { $0.append(work) }
  }

  @MainActor
  func runNext() -> Bool {
    let work = pending.withLock { state -> (@Sendable () -> Void)? in
      guard !state.isEmpty else { return nil }
      return state.removeFirst()
    }
    guard let work else { return false }
    work()
    return true
  }

  @MainActor
  func runAll() {
    while runNext() {}
  }
}

@MainActor
final class ManualWindowTransitionScheduler: WindowTransitionScheduling {
  struct FrameCall: Equatable {
    let frame: NSRect
    let display: Bool
    let animate: Bool
  }

  let transitionDuration: TimeInterval
  private(set) var frameCalls: [FrameCall] = []
  private(set) var pending: [(delay: TimeInterval, work: @MainActor () -> Void)] = []

  init(transitionDuration: TimeInterval = 0.26) {
    self.transitionDuration = transitionDuration
  }

  var frameCallCount: Int {
    frameCalls.count
  }

  func setFrame(_ frame: NSRect, for window: NSWindow, display: Bool, animate: Bool) {
    frameCalls.append(FrameCall(frame: frame, display: display, animate: animate))
    window.setFrame(frame, display: display, animate: false)
  }

  func scheduleCompletion(after delay: TimeInterval, _ work: @escaping @MainActor () -> Void) {
    pending.append((delay: delay, work: work))
  }

  func completeNext() {
    guard !pending.isEmpty else { return }
    let item = pending.removeFirst()
    item.work()
  }

  func completePending() {
    while !pending.isEmpty {
      completeNext()
    }
  }
}

@MainActor
final class ControllableReduceMotion {
  var value: Bool

  init(_ value: Bool = false) {
    self.value = value
  }

  func makeObserver() -> ReduceMotionObserver {
    let observer = ReduceMotionObserver(notificationCenter: NotificationCenter()) { [weak self] in
      self?.value ?? false
    }
    return observer
  }
}

func makeTemporaryDirectory(prefix: String = "pinglide-tests") throws -> URL {
  let url = FileManager.default.temporaryDirectory
    .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
  try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  return url
}

func removeTemporaryDirectory(_ url: URL) {
  try? FileManager.default.removeItem(at: url)
}

func filePosixPermissions(_ url: URL) throws -> Int {
  let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
  return (attributes[.posixPermissions] as? NSNumber)?.intValue ?? -1
}
