import AppKit
import Foundation

@testable import PinGlide

@MainActor
final class FakeHotKeyRegistrar: HotKeyRegistering {
  struct Registration: Equatable {
    let token: HotKeyRegistrationToken
    let chord: ShortcutChord
  }

  var onHotKeyPressed: (@MainActor (HotKeyRegistrationToken) -> Void)?
  private(set) var events: [String] = []
  private(set) var registrations: [Registration] = []
  private(set) var unregisteredTokens: [HotKeyRegistrationToken] = []
  private(set) var teardownCount = 0
  var failureProvider: ((ShortcutChord) -> HotKeyRegistrationError?)?
  var onRegister: (@MainActor (ShortcutChord) -> Void)?
  var onUnregister: (@MainActor (HotKeyRegistrationToken) -> Void)?
  private var nextID: UInt32 = 100

  var isRegistered: Bool {
    !registrations.isEmpty
  }

  var registeredChords: [ShortcutChord] {
    registrations.map(\.chord)
  }

  func register(_ chord: ShortcutChord) -> HotKeyRegistrationResult {
    events.append("register:\(chord.keyCode)")
    onRegister?(chord)
    if let error = failureProvider?(chord) {
      return .failure(error)
    }
    let token = HotKeyRegistrationToken(rawValue: nextID)
    nextID += 1
    registrations.append(Registration(token: token, chord: chord))
    return .success(token)
  }

  func unregister(_ token: HotKeyRegistrationToken) {
    events.append("unregister:\(token.rawValue)")
    onUnregister?(token)
    unregisteredTokens.append(token)
    registrations.removeAll { $0.token == token }
  }

  func teardown() {
    teardownCount += 1
    events.append("teardown")
    registrations.removeAll()
    onHotKeyPressed = nil
  }

  func resetEvents() {
    events.removeAll()
  }

  func simulatePress(token: HotKeyRegistrationToken? = nil) {
    guard let target = token ?? registrations.last?.token else { return }
    onHotKeyPressed?(target)
  }
}

@MainActor
final class FakeSymbolicHotKeyProvider: SymbolicHotKeyProviding {
  var hotKeys: Set<ShortcutChord> = []

  func enabledHotKeys() -> Set<ShortcutChord> {
    hotKeys
  }
}

@MainActor
final class FakeMainMenuShortcutProvider: MainMenuShortcutProviding {
  var bindings: Set<MenuShortcutBinding> = []

  func menuBindings() -> Set<MenuShortcutBinding> {
    bindings
  }
}

@MainActor
final class FakeLocalKeyEventMonitor: LocalKeyEventMonitoring {
  private(set) var startCount = 0
  private(set) var stopCount = 0
  private(set) var handler: (@MainActor (RecordedKeyEvent) -> Bool)?

  var isRunning: Bool {
    handler != nil
  }

  func start(handler: @escaping @MainActor (RecordedKeyEvent) -> Bool) {
    startCount += 1
    self.handler = handler
  }

  func stop() {
    stopCount += 1
    handler = nil
  }

  @discardableResult
  func emit(_ event: RecordedKeyEvent) -> Bool {
    handler?(event) ?? false
  }
}

@MainActor
final class FakeSecureEventInputChecker: SecureEventInputChecking {
  var isSecure = false

  func isSecureEventInputEnabled() -> Bool {
    isSecure
  }
}

@MainActor
final class RecordingClipboardPasteboard: ClipboardPasteboard {
  private(set) var items: [NSPasteboardItem] = []
  private(set) var writeCalls = 0
  var result = true

  func write(item: NSPasteboardItem) -> Bool {
    writeCalls += 1
    if result {
      items.append(item)
    }
    return result
  }
}

@MainActor
func makeDefaultShortcutServices(store: HostSettingsStore) -> ShortcutServices {
  let sessionState = SessionStateProvider()
  let controller = GlobalHotKeyController(
    settingsStore: store,
    registrar: FakeHotKeyRegistrar(),
    sessionState: sessionState,
    latestOtpProvider: { nil },
    clipboardWriter: OtpClipboardWriter(
      sessionState: sessionState, pasteboard: RecordingClipboardPasteboard()),
    secureEventInputChecker: FakeSecureEventInputChecker()
  )
  controller.restoreSavedShortcut()
  return ShortcutServices(
    hotKeyController: controller,
    eventMonitor: FakeLocalKeyEventMonitor(),
    symbolicHotKeyProvider: FakeSymbolicHotKeyProvider(),
    mainMenuShortcutProvider: FakeMainMenuShortcutProvider(),
    timerScheduler: ManualRetryScheduler()
  )
}
