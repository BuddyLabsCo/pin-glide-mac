import Foundation
import Testing

@testable import PinGlide

@Suite("HostSettingsStore updates")
struct HostSettingsUpdateTests {
  private func makeStore() throws -> (HostSettingsStore, URL) {
    let directory = try makeTemporaryDirectory(prefix: "host-settings-update")
    return (HostSettingsStore(directory: directory), directory)
  }

  @Test("update mutates atomically and preserves unrelated fields")
  func updateAppliesMutation() throws {
    let (store, directory) = try makeStore()
    defer { removeTemporaryDirectory(directory) }

    try store.save(HostSettings(language: .chinese, popupDurationSeconds: "45"))
    try store.update { settings in
      settings.launchAtLoginInitialized = true
      settings.popupDisplay = 3
    }
    let loaded = store.load()
    #expect(loaded.state == .valid)
    #expect(loaded.settings.launchAtLoginInitialized)
    #expect(loaded.settings.language == .chinese)
    #expect(loaded.settings.popupDurationSeconds == "45")
    #expect(loaded.settings.popupDisplay == 3)
    #expect(try filePosixPermissions(store.paths.settingsFileURL) == 0o600)
  }

  @Test("update rejects invalid mutations without writing")
  func updateValidation() throws {
    let (store, directory) = try makeStore()
    defer { removeTemporaryDirectory(directory) }

    try store.save(HostSettings(popupDurationSeconds: "30"))
    let before = try Data(contentsOf: store.paths.settingsFileURL)
    #expect(throws: HostSettingsStoreError.invalidDuration("0")) {
      try store.update { $0.popupDurationSeconds = "0" }
    }
    #expect(try Data(contentsOf: store.paths.settingsFileURL) == before)
    #expect(throws: HostSettingsStoreError.invalidPopupDisplay(0)) {
      try store.update { $0.popupDisplay = 0 }
    }
    #expect(try Data(contentsOf: store.paths.settingsFileURL) == before)
  }

  @Test("update preserves corrupt and unsupported-version files read-only")
  func updateReadOnlyPreservation() throws {
    let (store, directory) = try makeStore()
    defer { removeTemporaryDirectory(directory) }

    let corrupt = Data("{broken".utf8)
    try corrupt.write(to: store.paths.settingsFileURL)
    #expect(throws: HostSettingsStoreError.readOnly(.corrupt)) {
      try store.update { $0.launchAtLoginInitialized = true }
    }
    #expect(try Data(contentsOf: store.paths.settingsFileURL) == corrupt)
    #expect(store.fileState == .corrupt)

    let future = Data(
      """
      {"version": 2, "language": "chinese", "launch_at_login_initialized": false, \
      "popup_duration_seconds": 30}
      """.utf8)
    try future.write(to: store.paths.settingsFileURL)
    #expect(throws: HostSettingsStoreError.readOnly(.unsupportedVersion(2))) {
      try store.update { $0.launchAtLoginInitialized = true }
    }
    #expect(try Data(contentsOf: store.paths.settingsFileURL) == future)
    #expect(store.fileState == .unsupportedVersion(2))
  }
}
