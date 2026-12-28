import Foundation
import Testing

@testable import PinGlide

@Suite("HostSettingsStore")
struct HostSettingsStoreTests {
  private func makeStore() throws -> (HostSettingsStore, URL) {
    let directory = try makeTemporaryDirectory(prefix: "host-settings")
    return (HostSettingsStore(directory: directory), directory)
  }

  @Test("missing settings.json yields defaults without touching disk")
  func missingFileDefaults() throws {
    let (store, directory) = try makeStore()
    defer { removeTemporaryDirectory(directory) }

    let result = store.load()
    #expect(result.state == .missing)
    #expect(result.settings == HostSettings())
    #expect(result.settings.language == .system)
    #expect(result.settings.launchAtLoginInitialized == false)
    #expect(result.settings.popupDurationSeconds == "30")
    #expect(result.settings.popupDisplay == nil)
    #expect(result.settings.shortcut == nil)
    #expect(result.isWritable)
    #expect(!FileManager.default.fileExists(atPath: store.paths.settingsFileURL.path))
  }

  @Test("round-trips all fields with 0700 directory, 0600 atomic file, and verbatim big integer")
  func roundTripAndPermissions() throws {
    let (store, directory) = try makeStore()
    defer { removeTemporaryDirectory(directory) }

    let bigDuration = "12345678901234567890123456789012345678901234567890"
    let settings = HostSettings(
      language: .chinese,
      launchAtLoginInitialized: true,
      popupDurationSeconds: bigDuration,
      popupDisplay: 7,
      shortcut: ShortcutChord(
        keyCode: 9,
        modifiers: ShortcutModifiers(control: true, option: true, shift: false, command: true)
      )
    )
    try store.save(settings)

    let json = try String(contentsOf: store.paths.settingsFileURL, encoding: .utf8)
    #expect(json.contains("\"version\": 1"))
    #expect(json.contains("\"language\": \"chinese\""))
    #expect(json.contains("\"launch_at_login_initialized\": true"))
    #expect(json.contains("\"popup_duration_seconds\": \(bigDuration)"))
    #expect(!json.contains("\"popup_duration_seconds\": \""))
    #expect(json.contains("\"popup_display\": 7"))
    #expect(json.contains("\"key_code\": 9"))
    #expect(json.contains("\"control\": true"))
    #expect(json.contains("\"command\": true"))
    #expect(try filePosixPermissions(directory) == 0o700)
    #expect(try filePosixPermissions(store.paths.settingsFileURL) == 0o600)
    #expect(
      try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["settings.json"])

    let reloaded = HostSettingsStore(directory: directory).load()
    #expect(reloaded.state == .valid)
    #expect(reloaded.settings == settings)
    #expect(reloaded.settings.popupDurationSeconds == bigDuration)
  }

  @Test("popup_display is omitted when 1 and preserves disconnected display numbers")
  func popupDisplayEncoding() throws {
    let (store, directory) = try makeStore()
    defer { removeTemporaryDirectory(directory) }

    try store.save(HostSettings(popupDisplay: 1))
    var json = try String(contentsOf: store.paths.settingsFileURL, encoding: .utf8)
    #expect(!json.contains("popup_display"))
    #expect(store.load().settings.effectivePopupDisplay == 1)

    try store.save(HostSettings(popupDisplay: 9))
    json = try String(contentsOf: store.paths.settingsFileURL, encoding: .utf8)
    #expect(json.contains("\"popup_display\": 9"))
    let loaded = store.load().settings
    #expect(loaded.popupDisplay == 9)
    #expect(loaded.effectivePopupDisplay == 9)

    let manual = Data("{\"version\": 1, \"popup_display\": 1}".utf8)
    try manual.write(to: store.paths.settingsFileURL)
    #expect(store.load().settings.popupDisplay == nil)
  }

  @Test("nil shortcut is omitted from JSON")
  func nilShortcutOmitted() throws {
    let (store, directory) = try makeStore()
    defer { removeTemporaryDirectory(directory) }
    try store.save(HostSettings())
    let json = try String(contentsOf: store.paths.settingsFileURL, encoding: .utf8)
    #expect(!json.contains("shortcut"))
    #expect(store.load().settings.shortcut == nil)
  }

  @Test("corrupt JSON is never overwritten and falls back to in-memory defaults")
  func corruptPreservation() throws {
    let (store, directory) = try makeStore()
    defer { removeTemporaryDirectory(directory) }

    let garbage = Data("{\"version\": 1, \"language\": \"english\", broken".utf8)
    try garbage.write(to: store.paths.settingsFileURL)
    let loaded = store.load()
    #expect(loaded.state == .corrupt)
    #expect(loaded.settings == HostSettings())
    #expect(!loaded.isWritable)

    #expect(throws: HostSettingsStoreError.readOnly(.corrupt)) {
      try store.save(HostSettings(language: .chinese))
    }
    #expect(try Data(contentsOf: store.paths.settingsFileURL) == garbage)
    #expect(store.fileState == .corrupt)
    #expect(store.currentSettings == HostSettings())
  }

  @Test("version > 1 is preserved untouched and refuses writes")
  func unsupportedVersionPreservation() throws {
    let (store, directory) = try makeStore()
    defer { removeTemporaryDirectory(directory) }

    let future = Data(
      """
      {"version": 2, "language": "chinese", "launch_at_login_initialized": true, \
      "popup_duration_seconds": 45}
      """.utf8)
    try future.write(to: store.paths.settingsFileURL)

    let loaded = store.load()
    #expect(loaded.state == .unsupportedVersion(2))
    #expect(loaded.settings == HostSettings())
    #expect(!loaded.isWritable)

    #expect(throws: HostSettingsStoreError.readOnly(.unsupportedVersion(2))) {
      try store.save(HostSettings(language: .english))
    }
    #expect(try Data(contentsOf: store.paths.settingsFileURL) == future)
    #expect(store.fileState == .unsupportedVersion(2))
  }

  @Test("malformed version 1 fields are rejected as corrupt")
  func malformedFields() throws {
    let directory = try makeTemporaryDirectory(prefix: "host-settings-corrupt")
    defer { removeTemporaryDirectory(directory) }

    let documents = [
      "[]",
      "",
      "{\"version\": 1, \"popup_duration_seconds\": 0}",
      "{\"version\": 1, \"popup_duration_seconds\": 30.5}",
      "{\"version\": 1, \"popup_duration_seconds\": \"30\"}",
      "{\"version\": 1, \"language\": \"french\"}",
      "{\"version\": 1, \"launch_at_login_initialized\": 1}",
      "{\"version\": 1, \"popup_display\": 0}",
      "{\"version\": 1, \"shortcut\": {\"key_code\": -1, \"modifiers\": {}}}",
      "{\"version\": 1, \"shortcut\": {\"key_code\": 9, \"modifiers\": {\"command\": 1}}}",
      "{\"version\": 0}",
      "{\"version\": 1, \"extra\": 1.}",
      "{\"version\": 1, \"extra\": 1e}",
      "{\"version\": 1, \"extra\": 1e+}",
      "{\"version\": 1, \"extra\": " + String(repeating: "[", count: 80)
        + String(repeating: "]", count: 80) + "}",
    ]
    for document in documents {
      let url = directory.appendingPathComponent("settings.json")
      let data = Data(document.utf8)
      try data.write(to: url)
      let store = HostSettingsStore(directory: directory)
      let result = store.load()
      #expect(result.state == .corrupt, "expected corrupt for \(document)")
      #expect(result.settings == HostSettings())
      #expect(try Data(contentsOf: url) == data)
    }
  }

  @Test("invalid durations are rejected before touching disk")
  func invalidDurationRejected() throws {
    let (store, directory) = try makeStore()
    defer { removeTemporaryDirectory(directory) }

    for invalid in ["0", "01", "-1", "1.0", "1e2", "abc", ""] {
      #expect(throws: HostSettingsStoreError.invalidDuration(invalid)) {
        try store.save(HostSettings(popupDurationSeconds: invalid))
      }
    }
    #expect(!FileManager.default.fileExists(atPath: store.paths.settingsFileURL.path))
  }

  @Test("unreadable file discovered at write time blocks overwrite")
  func externalCorruptionBeforeWrite() throws {
    let (store, directory) = try makeStore()
    defer { removeTemporaryDirectory(directory) }

    try store.save(HostSettings(language: .english))
    let corrupt = Data("not json".utf8)
    try corrupt.write(to: store.paths.settingsFileURL)

    #expect(throws: HostSettingsStoreError.readOnly(.corrupt)) {
      try store.save(HostSettings(language: .chinese))
    }
    #expect(try Data(contentsOf: store.paths.settingsFileURL) == corrupt)
    #expect(store.currentSettings == HostSettings())
    #expect(store.fileState == .corrupt)
  }

  @Test("invalid popup display values are rejected and display 1 is normalized away")
  func popupDisplayValidation() throws {
    let (store, directory) = try makeStore()
    defer { removeTemporaryDirectory(directory) }

    for invalid: Int32 in [0, -1] {
      #expect(throws: HostSettingsStoreError.invalidPopupDisplay(invalid)) {
        try store.save(HostSettings(popupDisplay: invalid))
      }
    }
    #expect(!FileManager.default.fileExists(atPath: store.paths.settingsFileURL.path))

    var settings = HostSettings(popupDisplay: 5)
    settings.popupDisplay = 1
    try store.save(settings)
    #expect(store.currentSettings.popupDisplay == nil)
    let loaded = store.load()
    #expect(loaded.state == .valid)
    #expect(loaded.settings.popupDisplay == nil)
    let json = try String(contentsOf: store.paths.settingsFileURL, encoding: .utf8)
    #expect(!json.contains("popup_display"))
  }

  @Test("saves replace existing files atomically without leaving temp files")
  func atomicReplacement() throws {
    let (store, directory) = try makeStore()
    defer { removeTemporaryDirectory(directory) }

    try store.save(HostSettings(language: .english, popupDurationSeconds: "10"))
    try store.save(HostSettings(language: .chinese, popupDurationSeconds: "20"))
    let json = try String(contentsOf: store.paths.settingsFileURL, encoding: .utf8)
    #expect(json.contains("\"language\": \"chinese\""))
    #expect(json.contains("\"popup_duration_seconds\": 20"))
    #expect(try filePosixPermissions(store.paths.settingsFileURL) == 0o600)
    #expect(try filePosixPermissions(directory) == 0o700)
    #expect(
      try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["settings.json"])
  }

  @Test("serialized writes stay readable and leave no staging files")
  func concurrentWrites() async throws {
    let (store, directory) = try makeStore()
    defer { removeTemporaryDirectory(directory) }

    try await withThrowingTaskGroup(of: Void.self) { group in
      for index in 1...8 {
        group.addTask {
          try store.save(HostSettings(popupDurationSeconds: "\(index)"))
        }
      }
      try await group.waitForAll()
    }
    let result = store.load()
    #expect(result.state == .valid)
    #expect((1...8).map(String.init).contains(result.settings.popupDurationSeconds))
    #expect(
      try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["settings.json"])
    #expect(try filePosixPermissions(store.paths.settingsFileURL) == 0o600)
  }
}
