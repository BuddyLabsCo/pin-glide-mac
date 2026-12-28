import AppKit
import Carbon
import Foundation
import Testing

@testable import PinGlide

@MainActor
private final class DrainBox {
  var count = 0
  var waker: EventWaker?
}

private final class MutableFlag {
  var value: Bool
  init(_ value: Bool) {
    self.value = value
  }
}

@Suite("Core bridge primitives")
struct CoreBridgeTests {
  @Test("ServiceOrigin resolves PinGlideServiceURL only from the supplied Info.plist")
  func serviceOriginInfoPlistResolution() throws {
    #expect(ServiceOrigin.configuredOrigin(infoDictionary: nil) == nil)
    #expect(ServiceOrigin.configuredOrigin(infoDictionary: ["PinGlideServiceURL": ""]) == nil)
    #expect(ServiceOrigin.configuredOrigin(infoDictionary: ["PinGlideServiceURL": " \n\t"]) == nil)
    #expect(
      ServiceOrigin.configuredOrigin(
        infoDictionary: ["PinGlideServiceURL": " https://service.example.com/ "])
        == "https://service.example.com/")
    #expect(
      ServiceOrigin.configuredOrigin(
        infoDictionary: ["PINGLIDE_SERVICE_URL": "https://ignored.example.com"]) == nil)
    #expect(ServiceOrigin.configuredOrigin(infoDictionary: ["PinGlideServiceURL": 42]) == nil)

    let bundled = ServiceOrigin.configuredOriginFromBundle(.main)
    #expect(bundled == nil || ServiceOrigin.isValid(bundled ?? ""))
    #expect(
      try ServiceOrigin.normalized("https://service.example.com/") == "https://service.example.com")
    #expect(ServiceOrigin.isValid("https://service.example.com"))
    #expect(!ServiceOrigin.isValid("http://service.example.com"))
    #expect(throws: CreateError.invalidOrigin) {
      _ = try ServiceOrigin.normalized("http://service.example.com")
    }
  }

  @Test("EventWaker coalesces concurrent wakes and resets before draining")
  @MainActor
  func eventWakerCoalescesAndResets() {
    let scheduler = ManualMainQueueScheduler()
    let box = DrainBox()
    let waker = EventWaker(scheduler: scheduler) {
      box.count += 1
      if box.count == 1 {
        box.waker?.wake()
      }
    }
    box.waker = waker

    DispatchQueue.concurrentPerform(iterations: 16) { _ in
      waker.wake()
    }
    #expect(box.count < 1)
    #expect(scheduler.pendingCount == 1)

    #expect(scheduler.runNext())
    #expect(box.count == 1)
    #expect(scheduler.pendingCount == 1)

    #expect(scheduler.runNext())
    #expect(box.count == 2)
    #expect(!scheduler.runNext())

    waker.wake()
    #expect(scheduler.pendingCount == 1)
    scheduler.runAll()
    #expect(box.count == 3)
  }

  @Test("SessionStateProvider updates its lock-free mirror before submitting commands")
  func sessionStateMirrorOrdering() throws {
    let provider = SessionStateProvider()
    #expect(provider.unlockedEpoch() == nil)

    let client = FakeReceiverCoreClient()
    try provider.submitUnlocked(epoch: 4, to: client)
    #expect(provider.unlockedEpoch() == 4)
    #expect(client.commands == [.sessionUnlocked(epoch: 4)])

    try provider.submitLocked(to: client)
    #expect(provider.unlockedEpoch() == nil)
    #expect(client.commands.last == .sessionLocked)

    client.submitError = .stopped(message: "stopped")
    #expect(throws: CoreError.stopped(message: "stopped")) {
      try provider.submitUnlocked(epoch: 9, to: client)
    }
    #expect(provider.unlockedEpoch() == 9)
    #expect(throws: CoreError.stopped(message: "stopped")) {
      try provider.submitLocked(to: client)
    }
    #expect(provider.unlockedEpoch() == nil)
  }

  @Test("StoragePaths isolate Release and Debug per-user directories")
  func storagePathIsolation() {
    let home = URL(fileURLWithPath: "/Users/tester", isDirectory: true)
    let release = StoragePaths.default(homeDirectory: home, variant: .release)
    let debug = StoragePaths.default(homeDirectory: home, variant: .debug)
    #expect(
      release.applicationSupportDirectory.path
        == "/Users/tester/Library/Application Support/Pin Glide")
    #expect(
      debug.applicationSupportDirectory.path
        == "/Users/tester/Library/Application Support/Pin Glide Dev")
    #expect(release.settingsFileURL.lastPathComponent == "settings.json")
    #expect(BuildVariant.current == .debug)
  }

  @Test("ShortcutFormatter renders canonical Apple modifier order without separators")
  @MainActor
  func shortcutFormatter() {
    let chord = ShortcutChord(
      keyCode: UInt32(kVK_ANSI_V),
      modifiers: ShortcutModifiers(control: true, option: true, shift: true, command: true)
    )
    #expect(chord.canonicalLabel == "⌃⌥⇧⌘V")
    let commandOnly = ShortcutChord(
      keyCode: UInt32(kVK_ANSI_C),
      modifiers: ShortcutModifiers(control: false, option: false, shift: false, command: true)
    )
    #expect(commandOnly.canonicalLabel == "⌘C")
    #expect(!chord.canonicalLabel.contains(" "))
    #expect(!chord.canonicalLabel.contains("+"))
  }

  @Test("ShortcutFormatter maps F1-F20, navigation, and keypad virtual key codes")
  @MainActor
  func shortcutFormatterSpecialKeys() {
    let functionKeys: [(UInt32, String)] = [
      (UInt32(kVK_F1), "F1"), (UInt32(kVK_F2), "F2"), (UInt32(kVK_F3), "F3"),
      (UInt32(kVK_F4), "F4"), (UInt32(kVK_F5), "F5"), (UInt32(kVK_F6), "F6"),
      (UInt32(kVK_F7), "F7"), (UInt32(kVK_F8), "F8"), (UInt32(kVK_F9), "F9"),
      (UInt32(kVK_F10), "F10"), (UInt32(kVK_F11), "F11"), (UInt32(kVK_F12), "F12"),
      (UInt32(kVK_F13), "F13"), (UInt32(kVK_F14), "F14"), (UInt32(kVK_F15), "F15"),
      (UInt32(kVK_F16), "F16"), (UInt32(kVK_F17), "F17"), (UInt32(kVK_F18), "F18"),
      (UInt32(kVK_F19), "F19"), (UInt32(kVK_F20), "F20"),
    ]
    for (keyCode, glyph) in functionKeys {
      #expect(ShortcutFormatter.keyGlyph(forKeyCode: keyCode) == glyph)
    }
    let navigationKeys: [(UInt32, String)] = [
      (UInt32(kVK_PageUp), "⇞"), (UInt32(kVK_PageDown), "⇟"),
      (UInt32(kVK_Home), "↖"), (UInt32(kVK_End), "↘"),
      (UInt32(kVK_LeftArrow), "←"), (UInt32(kVK_RightArrow), "→"),
      (UInt32(kVK_DownArrow), "↓"), (UInt32(kVK_UpArrow), "↑"),
      (UInt32(kVK_ForwardDelete), "⌦"), (UInt32(kVK_Delete), "⌫"),
    ]
    for (keyCode, glyph) in navigationKeys {
      #expect(ShortcutFormatter.keyGlyph(forKeyCode: keyCode) == glyph)
    }
    let keypadKeys: [(UInt32, String)] = [
      (UInt32(kVK_ANSI_KeypadDecimal), "."), (UInt32(kVK_ANSI_KeypadMultiply), "*"),
      (UInt32(kVK_ANSI_KeypadPlus), "+"), (UInt32(kVK_ANSI_KeypadDivide), "/"),
      (UInt32(kVK_ANSI_KeypadMinus), "-"), (UInt32(kVK_ANSI_KeypadEquals), "="),
      (UInt32(kVK_ANSI_Keypad0), "0"), (UInt32(kVK_ANSI_Keypad9), "9"),
    ]
    for (keyCode, glyph) in keypadKeys {
      #expect(ShortcutFormatter.keyGlyph(forKeyCode: keyCode) == glyph)
    }
    #expect(ShortcutFormatter.keyGlyph(forKeyCode: UInt32(UInt16.max) + 1) == "Key65536")
    #expect(ShortcutFormatter.keyGlyph(forKeyCode: UInt32.max) == "Key\(UInt32.max)")
  }

  @Test("Vibrancy fallback surface applies the requested continuous corner radius")
  @MainActor
  func surfaceFactoryCornerRadius() throws {
    let fallback = PinGlideSurfaceFactory.makeBackgroundView(material: .hud, cornerRadius: 22)
    let effectView = try #require(fallback as? NSVisualEffectView)
    #expect(effectView.wantsLayer)
    #expect(effectView.layer?.cornerRadius == 22)
    #expect(effectView.layer?.masksToBounds == true)
    if #available(macOS 26.0, *) {
      let glass = try #require(
        PinGlideSurfaceFactory.makeBackgroundView(
          material: .liquidGlassPopup, cornerRadius: 22) as? NSGlassEffectView)
      #expect(glass.cornerRadius == 22)
    }
  }

  @Test("ReduceMotionObserver refreshes on accessibility change notifications")
  @MainActor
  func reduceMotionObserverRefresh() {
    let center = NotificationCenter()
    let flag = MutableFlag(false)
    let observer = ReduceMotionObserver(notificationCenter: center) {
      flag.value
    }
    #expect(observer.reduceMotion == false)
    flag.value = true
    center.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    #expect(observer.reduceMotion == true)
  }
}
