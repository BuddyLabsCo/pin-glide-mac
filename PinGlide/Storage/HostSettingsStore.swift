import Darwin
import Foundation
import os

public enum HostSettingsFileState: Equatable, Sendable {
  case missing
  case valid
  case corrupt
  case unsupportedVersion(Int)

  public var isWritable: Bool {
    switch self {
    case .missing, .valid: return true
    case .corrupt, .unsupportedVersion: return false
    }
  }
}

public struct HostSettingsLoadResult: Equatable, Sendable {
  public let settings: HostSettings
  public let state: HostSettingsFileState

  public init(settings: HostSettings, state: HostSettingsFileState) {
    self.settings = settings
    self.state = state
  }

  public var isWritable: Bool {
    state.isWritable
  }
}

public enum HostSettingsStoreError: Error, Equatable, LocalizedError, Sendable {
  case readOnly(HostSettingsFileState)
  case invalidDuration(String)
  case invalidPopupDisplay(Int32)
  case writeFailed(String)

  public var errorDescription: String? {
    switch self {
    case .readOnly(.unsupportedVersion(let version)):
      return "Settings file version \(version) is newer than supported; changes were not saved."
    case .readOnly:
      return "Settings file is unreadable; changes were not saved."
    case .invalidDuration:
      return "Enter a positive whole number of seconds."
    case .invalidPopupDisplay:
      return "Display number must be a positive integer."
    case .writeFailed(let message):
      return "Could not save settings: \(message)"
    }
  }
}

private struct POSIXWriteError: Error {
  let message: String
}

/// Atomic versioned Host `settings.json` store with corrupt/unsupported-version protection.
public final class HostSettingsStore: Sendable {
  private struct State {
    var cachedSettings = HostSettings()
    var cachedState: HostSettingsFileState = .missing
  }

  public let paths: StoragePaths
  private let state = OSAllocatedUnfairLock(initialState: State())

  public init(paths: StoragePaths) {
    self.paths = paths
  }

  public convenience init(directory: URL) {
    self.init(paths: StoragePaths(applicationSupportDirectory: directory))
  }

  public var currentSettings: HostSettings {
    state.withLock { $0.cachedSettings }
  }

  public var fileState: HostSettingsFileState {
    state.withLock { $0.cachedState }
  }

  @discardableResult
  public func load() -> HostSettingsLoadResult {
    state.withLock { state in
      let result = readFromDisk()
      state.cachedSettings = result.settings
      state.cachedState = result.state
      return result
    }
  }

  public func save(_ settings: HostSettings) throws {
    let normalized = try Self.validated(settings)
    try state.withLock { state in
      try saveLocked(normalized, state: &state)
    }
  }

  public func update(_ mutate: @escaping @Sendable (inout HostSettings) -> Void) throws {
    try state.withLock { state in
      let current = readFromDisk()
      guard current.isWritable else {
        state.cachedSettings = HostSettings()
        state.cachedState = current.state
        throw HostSettingsStoreError.readOnly(current.state)
      }
      var updated = current.settings
      mutate(&updated)
      let normalized = try Self.validated(updated)
      try saveLocked(normalized, state: &state)
    }
  }

  private static func validated(_ settings: HostSettings) throws -> HostSettings {
    guard HostSettings.isValidPopupDuration(settings.popupDurationSeconds) else {
      throw HostSettingsStoreError.invalidDuration(settings.popupDurationSeconds)
    }
    if let display = settings.popupDisplay, display <= 0 {
      throw HostSettingsStoreError.invalidPopupDisplay(display)
    }
    return HostSettings(
      language: settings.language,
      launchAtLoginInitialized: settings.launchAtLoginInitialized,
      popupDurationSeconds: settings.popupDurationSeconds,
      popupDisplay: settings.popupDisplay,
      shortcut: settings.shortcut
    )
  }

  private func saveLocked(_ normalized: HostSettings, state: inout State) throws {
    let current = readFromDisk()
    guard current.isWritable else {
      state.cachedSettings = HostSettings()
      state.cachedState = current.state
      throw HostSettingsStoreError.readOnly(current.state)
    }
    let data = HostSettingsJSON.encode(normalized)
    do {
      try writeAtomically(data)
    } catch {
      throw HostSettingsStoreError.writeFailed(String(describing: error))
    }
    state.cachedSettings = normalized
    state.cachedState = .valid
  }

  private func readFromDisk() -> HostSettingsLoadResult {
    let url = paths.settingsFileURL
    guard FileManager.default.fileExists(atPath: url.path) else {
      return HostSettingsLoadResult(settings: HostSettings(), state: .missing)
    }
    guard let data = try? Data(contentsOf: url) else {
      return HostSettingsLoadResult(settings: HostSettings(), state: .corrupt)
    }
    do {
      let settings = try HostSettingsJSON.decode(data)
      return HostSettingsLoadResult(settings: settings, state: .valid)
    } catch HostSettingsFileError.unsupportedVersion(let version) {
      return HostSettingsLoadResult(settings: HostSettings(), state: .unsupportedVersion(version))
    } catch {
      return HostSettingsLoadResult(settings: HostSettings(), state: .corrupt)
    }
  }

  private func writeAtomically(_ data: Data) throws {
    try paths.ensureDirectory()
    let destination = paths.settingsFileURL
    let directory = destination.deletingLastPathComponent()
    let tempURL = directory.appendingPathComponent(".settings.json.\(UUID().uuidString).tmp")
    let descriptor = open(tempURL.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
    guard descriptor >= 0 else {
      throw POSIXWriteError(message: "open failed: \(posixMessage())")
    }
    var fileClosed = false
    var renamed = false
    defer {
      if !fileClosed {
        close(descriptor)
      }
      if !renamed {
        try? FileManager.default.removeItem(at: tempURL)
      }
    }
    guard fchmod(descriptor, 0o600) == 0 else {
      throw POSIXWriteError(message: "chmod failed: \(posixMessage())")
    }
    try writeAll(data, to: descriptor)
    guard fsync(descriptor) == 0 else {
      throw POSIXWriteError(message: "fsync failed: \(posixMessage())")
    }
    let closeResult = close(descriptor)
    fileClosed = true
    guard closeResult == 0 else {
      throw POSIXWriteError(message: "close failed: \(posixMessage())")
    }
    guard rename(tempURL.path, destination.path) == 0 else {
      throw POSIXWriteError(message: "rename failed: \(posixMessage())")
    }
    renamed = true
    syncDirectory(directory)
  }

  private func writeAll(_ data: Data, to descriptor: Int32) throws {
    try data.withUnsafeBytes { raw in
      guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
      var offset = 0
      while offset < raw.count {
        let written = write(descriptor, base + offset, raw.count - offset)
        if written < 0 {
          if errno == EINTR { continue }
          throw POSIXWriteError(message: "write failed: \(posixMessage())")
        }
        offset += written
      }
    }
  }

  private func syncDirectory(_ directory: URL) {
    let descriptor = open(directory.path, O_RDONLY)
    guard descriptor >= 0 else { return }
    _ = fsync(descriptor)
    close(descriptor)
  }

  private func posixMessage() -> String {
    String(cString: strerror(errno))
  }
}
