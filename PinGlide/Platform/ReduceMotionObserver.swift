import AppKit
import Observation

@MainActor
@Observable
public final class ReduceMotionObserver {
  public private(set) var reduceMotion: Bool

  @ObservationIgnored private let notificationCenter: NotificationCenter
  @ObservationIgnored private let provider: @MainActor () -> Bool
  @ObservationIgnored nonisolated(unsafe) private var observer: NSObjectProtocol?

  public init(
    notificationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
    provider: @escaping @MainActor () -> Bool = {
      NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
  ) {
    self.notificationCenter = notificationCenter
    self.provider = provider
    self.reduceMotion = provider()
    observer = MainActorNotificationObserver.observe(
      center: notificationCenter,
      name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
      object: nil
    ) { [weak self] in
      self?.refresh()
    }
  }

  public func refresh() {
    reduceMotion = provider()
  }

  deinit {
    if let observer {
      notificationCenter.removeObserver(observer)
    }
  }
}
