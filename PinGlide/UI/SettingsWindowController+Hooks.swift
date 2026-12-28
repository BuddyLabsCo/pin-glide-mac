import Foundation
import SwiftUI

extension SettingsWindowController {
  public convenience init(
    tab: SettingsTab = .general,
    localization: LocalizationController = LocalizationController(),
    reduceMotion: ReduceMotionObserver = ReduceMotionObserver(),
    scheduler: any WindowTransitionScheduling = SystemWindowTransitionScheduler(),
    contentWidth: CGFloat = 484,
    initialContentHeight: CGFloat? = nil,
    maximumWindowHeightProvider: (@MainActor () -> CGFloat)? = nil,
    generalSettings: GeneralSettingsModel? = nil,
    aiExtractionSettings: AIExtractionSettingsModel? = nil
  ) {
    self.init(
      tab: tab,
      localization: localization,
      reduceMotion: reduceMotion,
      scheduler: scheduler,
      contentWidth: contentWidth,
      initialContentHeight: initialContentHeight,
      maximumWindowHeightProvider: maximumWindowHeightProvider,
      contentBuilder: { tab in
        AnyView(
          SettingsRootView(
            tab: tab,
            generalSettings: generalSettings,
            aiExtractionSettings: aiExtractionSettings
          )
        )
      }
    )
    if let generalSettings {
      addTransientCleanupHook { [weak generalSettings] in
        generalSettings?.handleTransientCleanup()
      }
      addMoveCleanupHook { [weak generalSettings] in
        generalSettings?.dismissDisplayPicker()
      }
      addBecomeKeyHook { [weak generalSettings] in
        generalSettings?.refreshExternalState()
      }
    }
    if let aiExtractionSettings {
      addDepartureCleanupHook { [weak aiExtractionSettings] in
        aiExtractionSettings?.handleDepartureCleanup()
      }
    }
  }

  @discardableResult
  public func addTransientCleanupHook(_ action: @escaping @MainActor () -> Void) -> UUID {
    let id = UUID()
    cleanupHooks.append((id: id, action: action))
    return id
  }

  public func removeTransientCleanupHook(_ id: UUID) {
    cleanupHooks.removeAll { $0.id == id }
  }

  public func broadcastTransientCleanup() {
    let hooks = cleanupHooks
    for hook in hooks {
      hook.action()
    }
  }

  @discardableResult
  public func addDepartureCleanupHook(_ action: @escaping @MainActor () -> Void) -> UUID {
    let id = UUID()
    departureCleanupHooks.append((id: id, action: action))
    return id
  }

  public func removeDepartureCleanupHook(_ id: UUID) {
    departureCleanupHooks.removeAll { $0.id == id }
  }

  public func broadcastDepartureCleanup() {
    let hooks = departureCleanupHooks
    for hook in hooks {
      hook.action()
    }
  }

  @discardableResult
  public func addMoveCleanupHook(_ action: @escaping @MainActor () -> Void) -> UUID {
    let id = UUID()
    moveCleanupHooks.append((id: id, action: action))
    return id
  }

  public func removeMoveCleanupHook(_ id: UUID) {
    moveCleanupHooks.removeAll { $0.id == id }
  }

  public func broadcastMoveCleanup() {
    let hooks = moveCleanupHooks
    for hook in hooks {
      hook.action()
    }
  }

  @discardableResult
  public func addBecomeKeyHook(_ action: @escaping @MainActor () -> Void) -> UUID {
    let id = UUID()
    becomeKeyHooks.append((id: id, action: action))
    return id
  }

  public func removeBecomeKeyHook(_ id: UUID) {
    becomeKeyHooks.removeAll { $0.id == id }
  }

  public func broadcastBecomeKey() {
    let hooks = becomeKeyHooks
    for hook in hooks {
      hook.action()
    }
  }
}
