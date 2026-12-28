import AppKit

extension SettingsWindowController {
  public func windowWillClose(_ notification: Notification) {
    broadcastTransientCleanup()
    onClose?()
  }

  public func windowShouldZoom(_ window: NSWindow, toFrame newFrame: NSRect) -> Bool {
    false
  }
}
