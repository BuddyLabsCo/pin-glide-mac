import AppKit
import Foundation
import Testing

@testable import PinGlide

@Suite("Hosted application bootstrap")
struct AppHostTests {
  @Test("Test hosting boots the no-op TestingAppDelegate")
  @MainActor
  func testHostUsesTestingAppDelegate() {
    #expect(ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil)
    #expect(NSApp.delegate is TestingAppDelegate)
  }

  @Test("AppDelegate forwards reopen and termination to the runtime")
  @MainActor
  func appDelegateWindowReopenContract() async throws {
    let harness = try RuntimeHarness(
      launchMode: .silentLogin, sessionUnlocked: true, status: .registered)
    defer { harness.cleanup() }
    let runtime = harness.start()
    let delegate = AppDelegate(runtime: runtime)
    #expect(!runtime.coordinator.isMainVisible)
    #expect(!delegate.applicationShouldTerminateAfterLastWindowClosed(NSApp))
    #expect(delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false))
    #expect(runtime.coordinator.isMainVisible)
    #expect(harness.environment.activationPolicy == .regular)

    delegate.applicationWillTerminate(
      Notification(name: NSApplication.willTerminateNotification))
    #expect(harness.client.stopCount == 1)
  }

  @Test("Bundle metadata matches the macOS host contract")
  func bundleMetadata() throws {
    let info = try #require(Bundle.main.infoDictionary)
    #expect(info["LSMinimumSystemVersion"] as? String == "14.0")
    #expect(info["LSArchitecturePriority"] as? [String] == ["arm64"])
    #expect(info["LSUIElement"] as? Bool == true)
    #expect(info["NSSupportsSuddenTermination"] as? Bool == false)
    #expect(info["NSSupportsAutomaticTermination"] as? Bool == false)

    let bundleIdentifier = try #require(Bundle.main.bundleIdentifier)
    #expect(
      bundleIdentifier == "com.buddylabs.pinglide"
        || bundleIdentifier == "com.buddylabs.pinglide.dev"
    )

    let serviceURL = try #require(info["PinGlideServiceURL"] as? String)
    #expect(serviceURL.isEmpty || ServiceOrigin.isValid(serviceURL))
  }

  @Test("InfoPlist.xcstrings localizes Pin Glide as 鹊信")
  func localizedDisplayName() throws {
    let englishPath = try #require(Bundle.main.path(forResource: "en", ofType: "lproj"))
    let englishBundle = try #require(Bundle(path: englishPath))
    #expect(
      englishBundle.localizedString(forKey: "CFBundleDisplayName", value: nil, table: "InfoPlist")
        == "Pin Glide"
    )

    let chinesePath = try #require(Bundle.main.path(forResource: "zh-Hans", ofType: "lproj"))
    let chineseBundle = try #require(Bundle(path: chinesePath))
    #expect(
      chineseBundle.localizedString(forKey: "CFBundleDisplayName", value: nil, table: "InfoPlist")
        == "鹊信"
    )
  }

  @Test("Startup routes active and pending pairing operations before default screens")
  @MainActor
  func startupRouteSelection() {
    let unregistered = RegistrationSnapshot(status: .unregistered, pairings: [])
    let registered = RegistrationSnapshot(status: .registered, pairings: [])
    let enrollment = FakePairingOperationHandle()
    let addSender = FakePairingOperationHandle(addingSender: true, enrollmentActive: false)
    let recovering = FakePairingOperationHandle(
      recoveringReceiver: true, enrollmentActive: false)

    #expect(
      AppDelegate.initialRoute(
        registration: unregistered, operation: enrollment, reception: nil) == .pairing)
    #expect(
      AppDelegate.initialRoute(
        registration: unregistered, operation: addSender, reception: nil) == .addSender)
    #expect(
      AppDelegate.initialRoute(
        registration: unregistered,
        operation: nil,
        reception: ReceptionStart(startup: .registered, operation: recovering)
      ) == .recoverReceiver)
    #expect(
      AppDelegate.initialRoute(
        registration: unregistered,
        operation: nil,
        reception: ReceptionStart(
          startup: .pendingEnrollment(recoveringReceiver: false), operation: nil)
      ) == .pairing)
    #expect(
      AppDelegate.initialRoute(
        registration: registered,
        operation: nil,
        reception: ReceptionStart(
          startup: .pendingEnrollment(recoveringReceiver: true), operation: nil)
      ) == .recoverReceiver)
    #expect(
      AppDelegate.initialRoute(registration: unregistered, operation: nil, reception: nil)
        == .welcome)
    #expect(
      AppDelegate.initialRoute(registration: registered, operation: nil, reception: nil)
        == .devices)
  }

  @Test("ServiceOrigin accepts HTTPS origins only")
  func serviceOriginValidation() throws {
    #expect(
      try ServiceOrigin.normalized("https://service.example.com/")
        == "https://service.example.com"
    )
    #expect(
      try ServiceOrigin.normalized("https://service.example.com:8443")
        == "https://service.example.com:8443"
    )
    #expect(
      try ServiceOrigin.normalized("https://[::1]:8443")
        == "https://[::1]:8443"
    )
    for invalid in [
      "http://service.example.com",
      "http://127.0.0.1:8080",
      "https://service.example.com/v2",
      "https://service.example.com/?x=1",
      "https://user:pass@service.example.com",
      "not-a-url",
      "",
    ] {
      #expect(!ServiceOrigin.isValid(invalid), "expected invalid origin: \(invalid)")
    }
  }
}
