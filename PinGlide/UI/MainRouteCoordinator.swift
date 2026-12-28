import AppKit
import Observation
import SwiftUI

public enum MainRoute: Equatable, Hashable, Sendable {
  case welcome
  case pairing
  case addSender
  case recoverReceiver
  case devices

  public static func contentSize(for route: MainRoute) -> CGSize {
    switch route {
    case .welcome:
      return CGSize(width: 432, height: 540)
    case .pairing, .addSender, .recoverReceiver, .devices:
      return CGSize(width: 396, height: 560)
    }
  }
}

@MainActor
@Observable
public final class MainRouteCoordinator {
  public private(set) var route: MainRoute
  public let localization: LocalizationController
  public let reduceMotion: ReduceMotionObserver
  public let mainWindowController: MainWindowController
  public let settingsWindowController: SettingsWindowController
  let flow: MainFlowModel?
  public var onWindowVisibilityChange: (@MainActor () -> Void)?

  public init(
    route: MainRoute = .welcome,
    localization: LocalizationController = LocalizationController(),
    reduceMotion: ReduceMotionObserver = ReduceMotionObserver(),
    client: ReceiverCoreClient? = nil
  ) {
    self.route = route
    self.localization = localization
    self.reduceMotion = reduceMotion
    let mainFlow = client.map {
      MainFlowModel(client: $0, localization: localization, initialRoute: route)
    }
    flow = mainFlow
    let main = MainWindowController(
      rootView: AnyView(EmptyView()),
      contentSize: MainRoute.contentSize(for: route)
    )
    mainWindowController = main
    let settings = SettingsWindowController(
      localization: localization,
      reduceMotion: reduceMotion
    )
    settingsWindowController = settings
    main.onClose = { [weak self] in
      self?.flow?.mainVisibilityDidChange(false)
      self?.onWindowVisibilityChange?()
    }
    settings.onClose = { [weak self] in
      self?.onWindowVisibilityChange?()
    }
    mainFlow?.onRouteRequest = { [weak self] newRoute in
      self?.navigate(to: newRoute)
    }
    reloadMainRoot()
    mainFlow?.attach(route: route)
  }

  public var isMainVisible: Bool {
    mainWindowController.isVisible
  }

  public var isSettingsVisible: Bool {
    settingsWindowController.isVisible
  }

  public func navigate(to newRoute: MainRoute) {
    guard newRoute != route else { return }
    route = newRoute
    reloadMainRoot()
    flow?.routeDidChange(newRoute)
  }

  public func showMain(route newRoute: MainRoute? = nil) {
    if let newRoute, newRoute != route {
      route = newRoute
      reloadMainRoot()
      flow?.routeDidChange(newRoute)
    }
    mainWindowController.show()
    flow?.mainVisibilityDidChange(true)
    onWindowVisibilityChange?()
  }

  public func showSettings(tab: SettingsTab? = nil) {
    if let tab {
      settingsWindowController.selectTab(tab)
    }
    settingsWindowController.show()
    onWindowVisibilityChange?()
  }

  public func closeMain() {
    mainWindowController.close()
  }

  public func closeSettings() {
    settingsWindowController.close()
  }

  private func reloadMainRoot() {
    mainWindowController.setContentSize(MainRoute.contentSize(for: route))
    mainWindowController.setRootView(
      AnyView(
        MainRootView(
          route: route,
          localization: localization,
          reduceMotion: reduceMotion,
          flow: flow,
          onOpenSettings: { [weak self] in
            self?.showSettings()
          }
        )))
  }
}
