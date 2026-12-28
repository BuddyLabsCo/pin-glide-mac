import AppKit
import Carbon
import CryptoKit
import Darwin
import Foundation
import os

enum LaunchMode: Equatable, Sendable {
  case explicit
  case silentLogin
}

enum LaunchModeDetector {
  static func detect(
    arguments: [String] = CommandLine.arguments,
    isLoginItemAppleEvent: Bool? = nil
  ) -> LaunchMode {
    let loginEvent = isLoginItemAppleEvent ?? detectLoginItemAppleEvent()
    if loginEvent || arguments.contains("--startup") {
      return .silentLogin
    }
    return .explicit
  }

  static func detectLoginItemAppleEvent() -> Bool {
    guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
    return isLoginItemOpenEvent(event)
  }

  static func isLoginItemOpenEvent(_ event: NSAppleEventDescriptor) -> Bool {
    guard event.eventClass == AEEventClass(kCoreEventClass),
      event.eventID == AEEventID(kAEOpenApplication),
      let propertyData = event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))
    else {
      return false
    }
    return propertyData.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
  }
}

enum SingleInstanceLockError: Error, Equatable {
  case openFailed(Int32)
  case lockFailed(Int32)
  case writeFailed(Int32)
}

final class SingleInstanceLock: @unchecked Sendable {
  enum AcquireResult {
    case acquired(SingleInstanceLock)
    case alreadyLocked(ownerPID: pid_t?)
  }

  private struct DescriptorBox {
    var descriptor: Int32?
  }

  let fileURL: URL
  private let box = OSAllocatedUnfairLock(initialState: DescriptorBox(descriptor: nil))

  private init(fileURL: URL, descriptor: Int32) {
    self.fileURL = fileURL
    box.withLock { $0.descriptor = descriptor }
  }

  deinit {
    release()
  }

  func release() {
    let descriptor = box.withLock { box -> Int32? in
      let current = box.descriptor
      box.descriptor = nil
      return current
    }
    if let descriptor {
      close(descriptor)
    }
  }

  static func acquire(at fileURL: URL) throws -> AcquireResult {
    try FileManager.default.createDirectory(
      at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    let descriptor = open(fileURL.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
    guard descriptor >= 0 else { throw SingleInstanceLockError.openFailed(errno) }
    if flock(descriptor, LOCK_EX | LOCK_NB) == 0 {
      _ = fchmod(descriptor, 0o600)
      guard ftruncate(descriptor, 0) == 0, lseek(descriptor, 0, SEEK_SET) >= 0 else {
        let code = errno
        close(descriptor)
        throw SingleInstanceLockError.writeFailed(code)
      }
      do {
        try writeAll(Data("\(getpid())\n".utf8), to: descriptor)
      } catch {
        close(descriptor)
        throw error
      }
      return .acquired(SingleInstanceLock(fileURL: fileURL, descriptor: descriptor))
    }
    let lockError = errno
    if lockError == EWOULDBLOCK || lockError == EAGAIN {
      _ = lseek(descriptor, 0, SEEK_SET)
      var buffer = [UInt8](repeating: 0, count: 64)
      let count = read(descriptor, &buffer, buffer.count)
      close(descriptor)
      let text =
        (count > 0 ? String(bytes: buffer[0..<count], encoding: .utf8) ?? "" : "")
        .trimmingCharacters(in: .whitespacesAndNewlines)
      let owner = pid_t(text).flatMap { $0 > 0 ? $0 : nil }
      return .alreadyLocked(ownerPID: owner)
    }
    close(descriptor)
    throw SingleInstanceLockError.lockFailed(lockError)
  }

  private static func writeAll(_ data: Data, to descriptor: Int32) throws {
    try data.withUnsafeBytes { raw in
      guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
      var offset = 0
      while offset < raw.count {
        let written = Darwin.write(descriptor, base + offset, raw.count - offset)
        if written < 0 {
          if errno == EINTR { continue }
          throw SingleInstanceLockError.writeFailed(errno)
        }
        offset += written
      }
    }
  }
}

enum InstanceScope {
  static func openMainNotificationName(for directory: URL) -> Notification.Name {
    let canonical = directory.standardizedFileURL.resolvingSymlinksInPath().path
    let digest = SHA256.hash(data: Data(canonical.utf8))
      .map { String(format: "%02x", $0) }
      .joined()
    return Notification.Name("com.buddylabs.pinglide.openMain.\(digest)")
  }
}

@MainActor
protocol ExistingInstanceActivating: AnyObject {
  func activateExistingInstance(ownerPID: pid_t?, bundleIdentifier: String?, currentPID: pid_t)
}

@MainActor
final class SystemExistingInstanceActivator: ExistingInstanceActivating {
  func activateExistingInstance(ownerPID: pid_t?, bundleIdentifier: String?, currentPID: pid_t) {
    let target: NSRunningApplication?
    let ownerApp = ownerPID.flatMap { pid -> NSRunningApplication? in
      guard pid > 0, pid != currentPID else { return nil }
      return NSRunningApplication(processIdentifier: pid)
    }
    if let ownerApp {
      target = ownerApp
    } else if let identifier = bundleIdentifier ?? Bundle.main.bundleIdentifier {
      target = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
        .first { $0.processIdentifier != currentPID }
    } else {
      target = nil
    }
    guard let target else { return }
    NSApp.yieldActivation(to: target)
    target.activate()
  }
}
