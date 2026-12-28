import Foundation

enum MainActorNotificationObserver {
  static func observe(
    center: NotificationCenter,
    name: Notification.Name,
    object: Any?,
    handler: @escaping @MainActor @Sendable () -> Void
  ) -> NSObjectProtocol {
    if let distributed = center as? DistributedNotificationCenter {
      let observer = SelectorNotificationObserver(handler: handler)
      distributed.addObserver(
        observer,
        selector: #selector(SelectorNotificationObserver.handleNotification(_:)),
        name: name,
        object: object as? String,
        suspensionBehavior: .deliverImmediately
      )
      return observer
    }
    return center.addObserver(forName: name, object: object, queue: nil) { _ in
      runOnMain(handler)
    }
  }

  static func runOnMain(_ handler: @escaping @MainActor @Sendable () -> Void) {
    if Thread.isMainThread {
      MainActor.assumeIsolated {
        handler()
      }
    } else {
      Task { @MainActor in
        handler()
      }
    }
  }
}

private final class SelectorNotificationObserver: NSObject {
  private let handler: @MainActor @Sendable () -> Void

  init(handler: @escaping @MainActor @Sendable () -> Void) {
    self.handler = handler
  }

  @objc func handleNotification(_ notification: NSNotification?) {
    MainActorNotificationObserver.runOnMain(handler)
  }
}
