import Foundation

extension SettingsWindowController {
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
