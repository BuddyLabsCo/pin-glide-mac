import Foundation
import ServiceManagement

public enum LoginItemStatus: Equatable, Sendable {
  case notRegistered
  case enabled
  case requiresApproval
  case notFound
}

protocol LoginItemService: Sendable {
  var status: LoginItemStatus { get }
  func register() throws
  func unregister() throws
  @MainActor func openSystemSettingsLoginItems()
}

struct SystemLoginItemService: LoginItemService {
  var status: LoginItemStatus {
    switch SMAppService.mainApp.status {
    case .enabled: return .enabled
    case .requiresApproval: return .requiresApproval
    case .notFound: return .notFound
    case .notRegistered: return .notRegistered
    @unknown default: return .notRegistered
    }
  }

  func register() throws {
    try SMAppService.mainApp.register()
  }

  func unregister() throws {
    try SMAppService.mainApp.unregister()
  }

  @MainActor
  func openSystemSettingsLoginItems() {
    SMAppService.openSystemSettingsLoginItems()
  }
}

extension LoginItemService {
  /// Calls `register()` and returns the authoritative post-call status.
  func registerAndInspectStatus() -> LoginItemStatus {
    do {
      try register()
    } catch {
      // SMAppService reports already-registered and user-denied as errors;
      // the post-call status below is authoritative.
    }
    return status
  }
}

final class LoginItemAutoRegistrar: Sendable {
  private let store: HostSettingsStore
  private let service: any LoginItemService

  init(store: HostSettingsStore, service: any LoginItemService = SystemLoginItemService()) {
    self.store = store
    self.service = service
  }

  func schedule(
    executor: @escaping @Sendable (@escaping @Sendable () -> Void) -> Void = { work in
      DispatchQueue.global(qos: .utility).async(execute: work)
    }
  ) {
    executor { [self] in
      registerIfNeeded()
    }
  }

  func registerIfNeeded() {
    let result = store.load()
    guard result.state == .missing || result.state == .valid else { return }
    guard !result.settings.launchAtLoginInitialized else { return }
    let status = service.registerAndInspectStatus()
    guard status == .enabled || status == .requiresApproval else { return }
    try? store.update { $0.launchAtLoginInitialized = true }
  }
}
