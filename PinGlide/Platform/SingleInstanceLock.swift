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

final class SingleInstanceLock: Sendable {
  enum AcquireResult {
    case acquired(SingleInstanceLock)
    case alreadyLocked(ownerPID: pid_t?)
  }

  private struct DescriptorBox: Sendable {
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
    let directory = fileURL.deletingLastPathComponent()
    try FileManager.default.createDirectory(
      at: directory,
      withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700]
    )
    try? FileManager.default.setAttributes(
      [.posixPermissions: 0o700], ofItemAtPath: directory.path)
    let descriptor = open(fileURL.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
    guard descriptor >= 0 else { throw SingleInstanceLockError.openFailed(errno) }
    var lockResult: Int32
    repeat {
      lockResult = flock(descriptor, LOCK_EX | LOCK_NB)
    } while lockResult != 0 && errno == EINTR
    if lockResult == 0 {
      guard fchmod(descriptor, 0o600) == 0 else {
        let code = errno
        close(descriptor)
        throw SingleInstanceLockError.writeFailed(code)
      }
      guard ftruncate(descriptor, 0) == 0, lseek(descriptor, 0, SEEK_SET) >= 0 else {
        let code = errno
        close(descriptor)
        throw SingleInstanceLockError.writeFailed(code)
      }
      do {
        try POSIXFileWriter.writeAll(Data("\(getpid())\n".utf8), to: descriptor)
      } catch let failure as POSIXWriteFailure {
        close(descriptor)
        throw SingleInstanceLockError.writeFailed(failure.code)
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
      var count: Int
      repeat {
        count = read(descriptor, &buffer, buffer.count)
      } while count < 0 && errno == EINTR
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
    let expectedBundleIdentifier = bundleIdentifier ?? Bundle.main.bundleIdentifier
    let target =
      Self.ownerApplication(
        ownerPID: ownerPID,
        currentPID: currentPID,
        expectedBundleIdentifier: expectedBundleIdentifier
      )
      ?? expectedBundleIdentifier.flatMap { identifier in
        NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
          .first { $0.processIdentifier != currentPID }
      }
    guard let target else { return }
    NSApp.yieldActivation(to: target)
    target.activate()
  }

  static func ownerApplication(
    ownerPID: pid_t?,
    currentPID: pid_t,
    expectedBundleIdentifier: String?
  ) -> NSRunningApplication? {
    guard let ownerPID, ownerPID > 0, ownerPID != currentPID,
      let app = NSRunningApplication(processIdentifier: ownerPID)
    else {
      return nil
    }
    guard matchesBundleIdentifier(app.bundleIdentifier, expected: expectedBundleIdentifier) else {
      return nil
    }
    return app
  }

  static func matchesBundleIdentifier(_ candidate: String?, expected: String?) -> Bool {
    guard let expected else { return true }
    return candidate == expected
  }
}
