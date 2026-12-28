import AppKit
import Carbon
import Foundation

extension ShortcutModifiers {
  static let none = ShortcutModifiers(control: false, option: false, shift: false, command: false)

  var isEmpty: Bool {
    !control && !option && !shift && !command
  }

  var isShiftOnly: Bool {
    shift && !control && !option && !command
  }

  var carbonFlags: UInt32 {
    var flags: UInt32 = 0
    if control { flags |= UInt32(controlKey) }
    if option { flags |= UInt32(optionKey) }
    if shift { flags |= UInt32(shiftKey) }
    if command { flags |= UInt32(cmdKey) }
    return flags
  }

  init(carbonFlags: UInt32) {
    control = carbonFlags & UInt32(controlKey) != 0
    option = carbonFlags & UInt32(optionKey) != 0
    shift = carbonFlags & UInt32(shiftKey) != 0
    command = carbonFlags & UInt32(cmdKey) != 0
  }

  init(nsFlags: NSEvent.ModifierFlags) {
    control = nsFlags.contains(.control)
    option = nsFlags.contains(.option)
    shift = nsFlags.contains(.shift)
    command = nsFlags.contains(.command)
  }
}

enum HotKeyRegistrationError: Error, Equatable, Sendable {
  case conflict
  case macosDeclined
  case systemFailure(OSStatus)

  static let conflictStatus = OSStatus(-9_878)
  static let macosDeclinedStatus = OSStatus(-9_868)

  init(status: OSStatus) {
    switch status {
    case Self.conflictStatus: self = .conflict
    case Self.macosDeclinedStatus: self = .macosDeclined
    default: self = .systemFailure(status)
    }
  }

  var localizedErrorKey: String {
    switch self {
    case .macosDeclined: return "shortcut.error.macos_declined"
    case .conflict, .systemFailure: return "shortcut.error.system_conflict"
    }
  }
}

struct HotKeyRegistrationToken: Hashable, Sendable {
  let rawValue: UInt32
}

typealias HotKeyRegistrationResult = Result<
  HotKeyRegistrationToken, HotKeyRegistrationError
>

@MainActor
protocol HotKeyRegistering: AnyObject {
  var onHotKeyPressed: (@MainActor (HotKeyRegistrationToken) -> Void)? { get set }
  func register(_ chord: ShortcutChord) -> HotKeyRegistrationResult
  func unregister(_ token: HotKeyRegistrationToken)
  func teardown()
}

@MainActor
protocol SecureEventInputChecking: AnyObject {
  func isSecureEventInputEnabled() -> Bool
}

@MainActor
final class SystemSecureEventInputChecker: SecureEventInputChecking {
  func isSecureEventInputEnabled() -> Bool {
    IsSecureEventInputEnabled()
  }
}

/// Permission-free Carbon `RegisterEventHotKey` adapter; event delivery stays on the main thread.
@MainActor
final class CarbonHotKeyRegistrar: HotKeyRegistering {
  nonisolated static let signature: OSType = 0x5047_484B

  var onHotKeyPressed: (@MainActor (HotKeyRegistrationToken) -> Void)?
  nonisolated(unsafe) private var eventHandler: EventHandlerRef?
  nonisolated(unsafe) private var registrations: [UInt32: EventHotKeyRef] = [:]
  private var nextID: UInt32 = 1

  private struct PendingCleanup: @unchecked Sendable {
    let hotKeys: [EventHotKeyRef]
    let handler: EventHandlerRef?

    func run() {
      for ref in hotKeys {
        _ = UnregisterEventHotKey(ref)
      }
      if let handler {
        _ = RemoveEventHandler(handler)
      }
    }
  }

  deinit {
    let cleanup = PendingCleanup(
      hotKeys: Array(registrations.values), handler: eventHandler)
    if Thread.isMainThread {
      cleanup.run()
    } else {
      DispatchQueue.main.async {
        cleanup.run()
      }
    }
  }

  func register(_ chord: ShortcutChord) -> HotKeyRegistrationResult {
    guard installHandlerIfNeeded() else {
      return .failure(.systemFailure(OSStatus(eventInternalErr)))
    }
    let id = nextID
    nextID = nextID == UInt32.max ? 1 : nextID + 1
    var hotKeyRef: EventHotKeyRef?
    let status = RegisterEventHotKey(
      chord.keyCode,
      chord.modifiers.carbonFlags,
      EventHotKeyID(signature: Self.signature, id: id),
      GetApplicationEventTarget(),
      0,
      &hotKeyRef
    )
    guard status == noErr, let hotKeyRef else {
      return .failure(HotKeyRegistrationError(status: status == noErr ? -1 : status))
    }
    registrations[id] = hotKeyRef
    return .success(HotKeyRegistrationToken(rawValue: id))
  }

  func unregister(_ token: HotKeyRegistrationToken) {
    guard let ref = registrations.removeValue(forKey: token.rawValue) else { return }
    _ = UnregisterEventHotKey(ref)
  }

  func teardown() {
    for ref in registrations.values {
      _ = UnregisterEventHotKey(ref)
    }
    registrations.removeAll()
    if let eventHandler {
      _ = RemoveEventHandler(eventHandler)
      self.eventHandler = nil
    }
    onHotKeyPressed = nil
  }

  func handleHotKey(id: UInt32) {
    guard registrations[id] != nil else { return }
    onHotKeyPressed?(HotKeyRegistrationToken(rawValue: id))
  }

  private func installHandlerIfNeeded() -> Bool {
    if eventHandler != nil { return true }
    var spec = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    let status = InstallEventHandler(
      GetApplicationEventTarget(),
      carbonHotKeyHandler,
      1,
      &spec,
      Unmanaged.passUnretained(self).toOpaque(),
      &eventHandler
    )
    return status == noErr && eventHandler != nil
  }
}

private func carbonHotKeyHandler(
  _: EventHandlerCallRef?,
  _ event: EventRef?,
  _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
  guard let event, let userData else { return OSStatus(eventNotHandledErr) }
  var hotKeyID = EventHotKeyID()
  let status = GetEventParameter(
    event,
    EventParamName(kEventParamDirectObject),
    EventParamType(typeEventHotKeyID),
    nil,
    MemoryLayout<EventHotKeyID>.size,
    nil,
    &hotKeyID
  )
  guard status == noErr, hotKeyID.signature == CarbonHotKeyRegistrar.signature else {
    return OSStatus(eventNotHandledErr)
  }
  let registrar = Unmanaged<CarbonHotKeyRegistrar>.fromOpaque(userData).takeUnretainedValue()
  let id = hotKeyID.id
  if Thread.isMainThread {
    MainActor.assumeIsolated {
      registrar.handleHotKey(id: id)
    }
  } else {
    DispatchQueue.main.async {
      MainActor.assumeIsolated {
        registrar.handleHotKey(id: id)
      }
    }
  }
  return noErr
}
