import AppKit

extension SettingsWindowController {
  public func windowWillClose(_ notification: Notification) {
    isClosing = true
    broadcastTransientCleanup()
    onClose?()
  }

  public func windowDidBecomeKey(_ notification: Notification) {
    if isShowingSettingsWindow {
      didNotifyBecomeKeyDuringShow = true
    }
    broadcastBecomeKey()
  }

  public func windowDidResignKey(_ notification: Notification) {
    broadcastTransientCleanup()
  }

  public func windowWillMove(_ notification: Notification) {
    broadcastTransientCleanup()
  }

  public func windowShouldZoom(_ window: NSWindow, toFrame newFrame: NSRect) -> Bool {
    false
  }
}
