import Foundation

public enum BuildVariant: Equatable, Sendable {
  case release
  case debug

  public static var current: BuildVariant {
    #if DEBUG
      return .debug
    #else
      return .release
    #endif
  }
}

public struct StoragePaths: Equatable, Sendable {
  public let applicationSupportDirectory: URL

  public var settingsFileURL: URL {
    applicationSupportDirectory.appendingPathComponent("settings.json")
  }

  public var instanceLockFileURL: URL {
    applicationSupportDirectory.appendingPathComponent("instance.lock")
  }

  public init(applicationSupportDirectory: URL) {
    self.applicationSupportDirectory = applicationSupportDirectory
  }

  public static func `default`(
    homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
    variant: BuildVariant = .current
  ) -> StoragePaths {
    let directoryName = variant == .debug ? "Pin Glide Dev" : "Pin Glide"
    let directory =
      homeDirectory
      .appendingPathComponent("Library", isDirectory: true)
      .appendingPathComponent("Application Support", isDirectory: true)
      .appendingPathComponent(directoryName, isDirectory: true)
    return StoragePaths(applicationSupportDirectory: directory)
  }

  public func ensureDirectory() throws {
    let fileManager = FileManager.default
    let path = applicationSupportDirectory.path
    try fileManager.createDirectory(
      at: applicationSupportDirectory,
      withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700]
    )
    try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path)
  }
}
