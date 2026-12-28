import AppKit
import Foundation

@testable import PinGlide

func makeTestTopology(count: Int = 4) -> DisplayTopology {
  let descriptors = (0..<count).map { index in
    let originX = CGFloat(index) * 1_440
    return DisplayDescriptor(
      displayID: CGDirectDisplayID(index + 1),
      frame: CGRect(x: originX, y: 0, width: 1_440, height: 900),
      visibleFrame: CGRect(x: originX, y: 25, width: 1_440, height: 850)
    )
  }
  return DisplayTopology(descriptors: descriptors)
}

@MainActor
final class SpyDisplayOverlayPresenter: DisplayOverlayPresenting {
  private(set) var showCalls: [[DisplayTopology.Entry]] = []
  private(set) var dismissCount = 0
  private(set) var activeOverlayCount = 0

  func show(displays: [DisplayTopology.Entry]) {
    showCalls.append(displays)
    activeOverlayCount = displays.count
  }

  func dismissAll() {
    dismissCount += 1
    activeOverlayCount = 0
  }
}

@MainActor
final class SpyDisplayPickerPresenter: DisplayPickerPresenting {
  struct Presentation {
    let request: DisplayPickerRequest
    let onSelect: @MainActor (Int32) -> Void
    let onDismiss: @MainActor () -> Void

    var anchorRect: CGRect { request.anchorRect }
    var visibleFrame: CGRect? { request.screenVisibleFrame }
    var options: [DisplayPickerOption] { request.options }
    var selectedDisplay: Int32 { request.selectedDisplay }
  }

  private(set) var presentations: [Presentation] = []
  private(set) var dismissCount = 0
  private(set) var isPresented = false
  private var currentOnDismiss: (@MainActor () -> Void)?

  func present(
    _ request: DisplayPickerRequest,
    onSelect: @escaping @MainActor (Int32) -> Void,
    onDismiss: @escaping @MainActor () -> Void
  ) {
    presentations.append(
      Presentation(request: request, onSelect: onSelect, onDismiss: onDismiss))
    currentOnDismiss = onDismiss
    isPresented = true
  }

  func dismiss() {
    guard isPresented else { return }
    isPresented = false
    dismissCount += 1
    let callback = currentOnDismiss
    currentOnDismiss = nil
    callback?()
  }

  func simulateSelect(_ number: Int32) {
    guard isPresented, let current = presentations.last else { return }
    let callback = current.onSelect
    dismiss()
    callback(number)
  }

  func simulateOutsideDismiss() {
    dismiss()
  }
}

@MainActor
final class GeneralSettingsTopologyBox {
  var topology: DisplayTopology

  init(_ topology: DisplayTopology) {
    self.topology = topology
  }
}

@MainActor
final class GeneralSettingsFixture {
  let directory: URL
  let store: HostSettingsStore
  let localization: LocalizationController
  let localizationCenter = NotificationCenter()
  let loginService: FakeLoginItemService
  let overlay = SpyDisplayOverlayPresenter()
  let picker = SpyDisplayPickerPresenter()
  let notifications = NotificationCenter()
  let topologyBox: GeneralSettingsTopologyBox
  let hotKeyRegistrar: FakeHotKeyRegistrar
  let symbolicHotKeys: FakeSymbolicHotKeyProvider
  let mainMenuShortcuts: FakeMainMenuShortcutProvider
  let localKeyMonitor: FakeLocalKeyEventMonitor
  let secureEventInput: FakeSecureEventInputChecker
  let clipboard: RecordingClipboardPasteboard
  let shortcutScheduler: ManualRetryScheduler
  let sessionState: SessionStateProvider
  let hotKeyController: GlobalHotKeyController
  let model: GeneralSettingsModel

  init(
    settings: HostSettings? = nil,
    rawSettingsData: Data? = nil,
    loginStatus: LoginItemStatus = .notRegistered,
    topology: DisplayTopology = makeTestTopology(count: 4),
    preferredLanguages: [String] = ["en-US"],
    keyEquivalentResolver: (@MainActor (UInt32) -> String?)? = nil
  ) throws {
    directory = try makeTemporaryDirectory(prefix: "pinglide-general-settings")
    store = HostSettingsStore(directory: directory)
    if let rawSettingsData {
      try store.paths.ensureDirectory()
      try rawSettingsData.write(to: store.paths.settingsFileURL)
    } else if let settings {
      try store.save(settings)
    }
    localization = LocalizationController(
      preference: settings?.language ?? .system,
      bundle: .main,
      notificationCenter: localizationCenter,
      preferredLanguages: { preferredLanguages }
    )
    loginService = FakeLoginItemService(status: loginStatus)
    topologyBox = GeneralSettingsTopologyBox(topology)
    hotKeyRegistrar = FakeHotKeyRegistrar()
    symbolicHotKeys = FakeSymbolicHotKeyProvider()
    mainMenuShortcuts = FakeMainMenuShortcutProvider()
    localKeyMonitor = FakeLocalKeyEventMonitor()
    secureEventInput = FakeSecureEventInputChecker()
    clipboard = RecordingClipboardPasteboard()
    shortcutScheduler = ManualRetryScheduler()
    sessionState = SessionStateProvider()
    hotKeyController = GlobalHotKeyController(
      settingsStore: store,
      registrar: hotKeyRegistrar,
      sessionState: sessionState,
      latestOtpProvider: { nil },
      clipboardWriter: OtpClipboardWriter(sessionState: sessionState, pasteboard: clipboard),
      secureEventInputChecker: secureEventInput
    )
    hotKeyController.restoreSavedShortcut()
    model = GeneralSettingsModel(
      settingsStore: store,
      localization: localization,
      loginItemService: loginService,
      displayTopologyProvider: { [topologyBox] in topologyBox.topology },
      overlayPresenter: overlay,
      pickerPresenter: picker,
      shortcuts: ShortcutServices(
        hotKeyController: hotKeyController,
        eventMonitor: localKeyMonitor,
        symbolicHotKeyProvider: symbolicHotKeys,
        mainMenuShortcutProvider: mainMenuShortcuts,
        keyEquivalentResolver: { keyCode in
          keyEquivalentResolver?(keyCode) ?? ShortcutFormatter.keyEquivalent(forKeyCode: keyCode)
        },
        timerScheduler: shortcutScheduler
      ),
      notificationCenter: notifications
    )
  }

  func cleanup() {
    removeTemporaryDirectory(directory)
  }

  func rawSettingsFileData() throws -> Data {
    try Data(contentsOf: store.paths.settingsFileURL)
  }

  func overwriteSettingsFile(with data: Data) throws {
    try store.paths.ensureDirectory()
    try data.write(to: store.paths.settingsFileURL)
  }
}
