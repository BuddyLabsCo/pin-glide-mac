import Foundation

enum ShortcutCommitError: Error, Equatable, Sendable {
  case registrationFailed(HotKeyRegistrationError)
  case saveFailed
  case terminated
}

@MainActor
protocol GlobalHotKeyControlling: AnyObject {
  var savedShortcut: ShortcutChord? { get }
  var isRegistered: Bool { get }
  var startupConflict: HotKeyRegistrationError? { get }
  func restoreSavedShortcut()
  func pauseForRecording()
  func resumeAfterRecording()
  func applyShortcut(_ chord: ShortcutChord) -> ShortcutCommitError?
  func clearShortcut() -> ShortcutCommitError?
  func teardown()
}

/// Owns startup restore, recording pause/resume, atomic commit rollback, and copy dispatch.
@MainActor
final class GlobalHotKeyController: GlobalHotKeyControlling {
  private(set) var savedShortcut: ShortcutChord?
  private(set) var startupConflict: HotKeyRegistrationError?

  private let settingsStore: HostSettingsStore
  private let registrar: any HotKeyRegistering
  private let sessionState: any SessionEpochSource
  private let latestOtpProvider: @MainActor () -> (any LatestOtpHandle)?
  private let clipboardWriter: OtpClipboardWriter
  private let secureEventInputChecker: any SecureEventInputChecking
  private var activeToken: HotKeyRegistrationToken?
  private var isPausedForRecording = false
  private var isTerminated = false

  init(
    settingsStore: HostSettingsStore,
    registrar: any HotKeyRegistering,
    sessionState: any SessionEpochSource,
    latestOtpProvider: @escaping @MainActor () -> (any LatestOtpHandle)?,
    clipboardWriter: OtpClipboardWriter,
    secureEventInputChecker: any SecureEventInputChecking
  ) {
    self.settingsStore = settingsStore
    self.registrar = registrar
    self.sessionState = sessionState
    self.latestOtpProvider = latestOtpProvider
    self.clipboardWriter = clipboardWriter
    self.secureEventInputChecker = secureEventInputChecker
    registrar.onHotKeyPressed = { [weak self] token in
      self?.handlePressed(token: token)
    }
  }

  var isRegistered: Bool {
    activeToken != nil
  }

  func restoreSavedShortcut() {
    guard !isTerminated else { return }
    savedShortcut = settingsStore.load().settings.shortcut
    startupConflict = nil
    if let activeToken {
      registrar.unregister(activeToken)
      self.activeToken = nil
    }
    registerSavedShortcutIfNeeded()
  }

  func pauseForRecording() {
    guard !isTerminated else { return }
    isPausedForRecording = true
    if let activeToken {
      registrar.unregister(activeToken)
      self.activeToken = nil
    }
  }

  func resumeAfterRecording() {
    guard !isTerminated else { return }
    isPausedForRecording = false
    registerSavedShortcutIfNeeded()
  }

  func applyShortcut(_ chord: ShortcutChord) -> ShortcutCommitError? {
    guard !isTerminated else { return .terminated }
    if chord == savedShortcut, startupConflict == nil {
      isPausedForRecording = false
      if activeToken != nil { return nil }
      switch registrar.register(chord) {
      case .success(let token):
        activeToken = token
        return nil
      case .failure(let error):
        startupConflict = error
        return .registrationFailed(error)
      }
    }

    let previousToken = activeToken
    let candidateToken: HotKeyRegistrationToken
    switch registrar.register(chord) {
    case .success(let token):
      candidateToken = token
    case .failure(let error):
      isPausedForRecording = false
      if previousToken == nil { registerSavedShortcutIfNeeded() }
      return .registrationFailed(error)
    }

    do {
      try settingsStore.update { $0.shortcut = chord }
    } catch {
      registrar.unregister(candidateToken)
      isPausedForRecording = false
      if previousToken == nil { registerSavedShortcutIfNeeded() }
      return .saveFailed
    }

    if let previousToken {
      registrar.unregister(previousToken)
    }
    activeToken = candidateToken
    savedShortcut = chord
    startupConflict = nil
    isPausedForRecording = false
    return nil
  }

  func clearShortcut() -> ShortcutCommitError? {
    guard !isTerminated else { return .terminated }
    do {
      try settingsStore.update { $0.shortcut = nil }
    } catch {
      return .saveFailed
    }
    if let activeToken {
      registrar.unregister(activeToken)
      self.activeToken = nil
    }
    savedShortcut = nil
    startupConflict = nil
    isPausedForRecording = false
    return nil
  }

  func teardown() {
    guard !isTerminated else { return }
    isTerminated = true
    isPausedForRecording = false
    activeToken = nil
    registrar.teardown()
  }

  private func registerSavedShortcutIfNeeded() {
    guard activeToken == nil, startupConflict == nil, let savedShortcut else { return }
    switch registrar.register(savedShortcut) {
    case .success(let token):
      activeToken = token
    case .failure(let error):
      startupConflict = error
    }
  }

  private func handlePressed(token: HotKeyRegistrationToken) {
    guard !isTerminated, !isPausedForRecording, token == activeToken else { return }
    guard !secureEventInputChecker.isSecureEventInputEnabled() else { return }
    guard let epoch = sessionState.unlockedEpoch() else { return }
    guard let otp = latestOtpProvider(), otp.isCurrent() else { return }
    _ = clipboardWriter.copyIfCurrent(otp: otp, expectedEpoch: epoch)
  }
}
