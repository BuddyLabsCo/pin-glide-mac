import AppKit
import Carbon
import Foundation
import Observation

@MainActor
struct ShortcutServices {
  let hotKeyController: any GlobalHotKeyControlling
  let eventMonitor: any LocalKeyEventMonitoring
  let symbolicHotKeyProvider: any SymbolicHotKeyProviding
  let mainMenuShortcutProvider: any MainMenuShortcutProviding
  var keyEquivalentResolver: @MainActor (UInt32) -> String? = {
    ShortcutFormatter.keyEquivalent(forKeyCode: $0)
  }
  var timerScheduler: any RetryScheduling = TaskRetryScheduler()
}

/// Option A+ simultaneous chord recorder with 4-step validation and 500 ms heuristics.
@MainActor
@Observable
final class ShortcutRecorderModel {
  enum Feedback: Equatable, Sendable {
    case error(String)
    case info(String)

    var key: String {
      switch self {
      case .error(let key), .info(let key): return key
      }
    }

    var isError: Bool {
      if case .error = self { return true }
      return false
    }
  }

  private(set) var savedShortcut: ShortcutChord?
  private(set) var isRecording = false
  private(set) var heldModifiers: ShortcutModifiers = .none
  private(set) var pendingCommonChord: ShortcutChord?
  private(set) var feedback: Feedback?

  @ObservationIgnored private let hotKeyController: any GlobalHotKeyControlling
  @ObservationIgnored private let validator: ShortcutValidator
  @ObservationIgnored private let eventMonitor: any LocalKeyEventMonitoring
  @ObservationIgnored private let timerScheduler: any RetryScheduling
  @ObservationIgnored private var hadModifiers = false
  @ObservationIgnored private var sawKeyDownSinceModifiers = false
  @ObservationIgnored private var sawKeyUpSinceModifiers = false
  @ObservationIgnored nonisolated(unsafe) private var heuristicToken: UUID?

  init(services: ShortcutServices) {
    hotKeyController = services.hotKeyController
    eventMonitor = services.eventMonitor
    timerScheduler = services.timerScheduler
    validator = ShortcutValidator(
      symbolicHotKeyProvider: services.symbolicHotKeyProvider,
      mainMenuShortcutProvider: services.mainMenuShortcutProvider,
      keyEquivalentResolver: services.keyEquivalentResolver
    )
    savedShortcut = services.hotKeyController.savedShortcut
  }

  deinit {
    if let heuristicToken {
      timerScheduler.cancel(heuristicToken)
    }
  }

  func toggleRecording() {
    if isRecording {
      cancelRecording()
    } else {
      startRecording()
    }
  }

  func cancelRecording() {
    guard isRecording else { return }
    disarm(resumeHotKey: true)
    restoreIdleFeedback()
  }

  func cancelInteraction() {
    let hadPendingCommon = pendingCommonChord != nil
    pendingCommonChord = nil
    if isRecording {
      cancelRecording()
    } else if hadPendingCommon {
      restoreIdleFeedback()
    }
  }

  func refreshExternalState() {
    savedShortcut = hotKeyController.savedShortcut
    if let conflict = hotKeyController.startupConflict {
      feedback = .error(conflict.localizedErrorKey)
    } else if !isRecording, pendingCommonChord == nil {
      feedback = nil
    }
  }

  func confirmCommon() {
    guard let chord = pendingCommonChord else { return }
    pendingCommonChord = nil
    commit(chord)
  }

  func cancelCommon() {
    pendingCommonChord = nil
    restoreIdleFeedback()
  }

  func clear() {
    if isRecording {
      cancelRecording()
    }
    pendingCommonChord = nil
    cancelHeuristicTimer()
    if let failure = hotKeyController.clearShortcut() {
      recordFailure(failure)
    } else {
      savedShortcut = hotKeyController.savedShortcut
      feedback = nil
    }
  }

  func handle(_ event: RecordedKeyEvent) -> Bool {
    guard isRecording else { return false }
    switch event {
    case .flagsChanged(let modifiers, _):
      handleFlagsChanged(modifiers)
      return false
    case .keyDown(let keyCode, let modifiers, let hasFunctionFlag, let isRepeat):
      return handleKeyDown(
        keyCode: keyCode, modifiers: modifiers, hasFunctionFlag: hasFunctionFlag,
        isRepeat: isRepeat)
    case .keyUp(let keyCode, _):
      return handleKeyUp(keyCode: keyCode)
    case .systemMediaKey:
      cancelHeuristicTimer()
      feedback = .info("shortcut.hint.modifiers_only")
      return true
    }
  }
}

extension ShortcutRecorderModel {
  private func startRecording() {
    pendingCommonChord = nil
    feedback = nil
    heldModifiers = .none
    resetKeyTracking()
    isRecording = true
    hotKeyController.pauseForRecording()
    eventMonitor.start { [weak self] event in
      self?.handle(event) ?? false
    }
  }

  private func disarm(resumeHotKey: Bool) {
    cancelHeuristicTimer()
    if isRecording {
      isRecording = false
      eventMonitor.stop()
    }
    heldModifiers = .none
    resetKeyTracking()
    if resumeHotKey {
      hotKeyController.resumeAfterRecording()
    }
  }

  private func resetKeyTracking() {
    hadModifiers = false
    sawKeyDownSinceModifiers = false
    sawKeyUpSinceModifiers = false
  }

  private func handleFlagsChanged(_ modifiers: ShortcutModifiers) {
    heldModifiers = modifiers
    if !modifiers.isEmpty {
      if !hadModifiers {
        cancelHeuristicTimer()
        hadModifiers = true
        sawKeyDownSinceModifiers = false
        sawKeyUpSinceModifiers = false
      }
      return
    }
    if hadModifiers, !sawKeyDownSinceModifiers, !sawKeyUpSinceModifiers {
      hadModifiers = false
      scheduleHeuristic(feedback: .info("shortcut.hint.modifiers_only"))
    } else {
      resetKeyTracking()
    }
  }

  private func handleKeyDown(
    keyCode: UInt32, modifiers: ShortcutModifiers, hasFunctionFlag: Bool, isRepeat: Bool
  ) -> Bool {
    if isRepeat { return true }
    cancelHeuristicTimer()
    if keyCode == UInt32(kVK_Escape), modifiers.isEmpty {
      cancelRecording()
      return true
    }
    sawKeyDownSinceModifiers = true
    if !modifiers.isEmpty {
      hadModifiers = true
    }
    let outcome = validator.validate(
      keyCode: keyCode, modifiers: modifiers, hasFunctionFlag: hasFunctionFlag)
    switch outcome {
    case .rejected(.invalidChord):
      feedback = .info("shortcut.hint.modifiers_only")
    case .rejected(.menuConflict):
      disarm(resumeHotKey: true)
      feedback = .error("shortcut.error.menu_conflict")
    case .rejected(.systemConflict):
      disarm(resumeHotKey: true)
      feedback = .error("shortcut.error.system_conflict")
    case .requiresCommonConfirmation(let chord):
      disarm(resumeHotKey: true)
      pendingCommonChord = chord
      feedback = nil
    case .valid(let chord):
      disarm(resumeHotKey: false)
      commit(chord)
    }
    return true
  }

  private func handleKeyUp(keyCode: UInt32) -> Bool {
    if ShortcutValidator.isModifierKeyCode(keyCode) { return true }
    if hadModifiers, !sawKeyDownSinceModifiers {
      sawKeyUpSinceModifiers = true
      scheduleHeuristic(feedback: .error("shortcut.hint.orphaned_keyup"))
    }
    return true
  }

  private func scheduleHeuristic(feedback: Feedback) {
    cancelHeuristicTimer()
    heuristicToken = timerScheduler.schedule(after: 0.5) { [weak self] in
      guard let self, self.isRecording else { return }
      self.heuristicToken = nil
      self.feedback = feedback
    }
  }

  private func cancelHeuristicTimer() {
    if let heuristicToken {
      timerScheduler.cancel(heuristicToken)
      self.heuristicToken = nil
    }
  }

  private func commit(_ chord: ShortcutChord) {
    pendingCommonChord = nil
    if let failure = hotKeyController.applyShortcut(chord) {
      recordFailure(failure)
    } else {
      savedShortcut = hotKeyController.savedShortcut
      feedback = nil
    }
  }

  private func recordFailure(_ failure: ShortcutCommitError) {
    savedShortcut = hotKeyController.savedShortcut
    switch failure {
    case .registrationFailed(let error):
      feedback = .error(error.localizedErrorKey)
    case .saveFailed:
      feedback = .error("settings.error.save_failed")
    case .terminated:
      break
    }
  }

  private func restoreIdleFeedback() {
    feedback = hotKeyController.startupConflict.map { .error($0.localizedErrorKey) }
  }
}
