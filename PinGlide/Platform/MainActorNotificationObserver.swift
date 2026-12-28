import Foundation

enum MainActorNotificationObserver {
  static func observe(
    center: NotificationCenter,
    name: Notification.Name,
    object: Any?,
    handler: @escaping @MainActor @Sendable () -> Void
  ) -> NSObjectProtocol {
    center.addObserver(forName: name, object: object, queue: nil) { _ in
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
}
