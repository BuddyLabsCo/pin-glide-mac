import AppKit
import Foundation

@MainActor
protocol ApplicationEnvironment: AnyObject {
  var activationPolicy: NSApplication.ActivationPolicy { get }
  @discardableResult func setActivationPolicy(_ policy: NSApplication.ActivationPolicy) -> Bool
  var mainMenu: NSMenu? { get set }
  var windowsMenu: NSMenu? { get set }
  func activateApplication()
  func unhideApplication()
  func beginActivity(options: ProcessInfo.ActivityOptions, reason: String) -> NSObjectProtocol
  func endActivity(_ activity: NSObjectProtocol)
  func terminateApplication()
}

@MainActor
final class SystemApplicationEnvironment: ApplicationEnvironment {
  var activationPolicy: NSApplication.ActivationPolicy {
    NSApp.activationPolicy()
  }

  @discardableResult
  func setActivationPolicy(_ policy: NSApplication.ActivationPolicy) -> Bool {
    NSApp.setActivationPolicy(policy)
  }

  var mainMenu: NSMenu? {
    get { NSApp.mainMenu }
    set { NSApp.mainMenu = newValue }
  }

  var windowsMenu: NSMenu? {
    get { NSApp.windowsMenu }
    set { NSApp.windowsMenu = newValue }
  }

  func activateApplication() {
    NSApp.activate()
  }

  func unhideApplication() {
    NSApp.unhide(nil)
  }

  func beginActivity(options: ProcessInfo.ActivityOptions, reason: String) -> NSObjectProtocol {
    ProcessInfo.processInfo.beginActivity(options: options, reason: reason)
  }

  func endActivity(_ activity: NSObjectProtocol) {
    ProcessInfo.processInfo.endActivity(activity)
  }

  func terminateApplication() {
    NSApp.terminate(nil)
  }
}

@MainActor
final class ActivationPolicyController {
  private let environment: any ApplicationEnvironment
  private(set) var currentPolicy: NSApplication.ActivationPolicy

  init(environment: any ApplicationEnvironment) {
    self.environment = environment
    environment.setActivationPolicy(.accessory)
    currentPolicy = .accessory
  }

  func setStandardWindowsVisible(_ visible: Bool) {
    let policy: NSApplication.ActivationPolicy = visible ? .regular : .accessory
    currentPolicy = policy
    guard environment.activationPolicy != policy else { return }
    environment.setActivationPolicy(policy)
  }

  func prepareToPresentWindow() {
    if environment.activationPolicy != .regular {
      environment.setActivationPolicy(.regular)
    }
    currentPolicy = .regular
    environment.unhideApplication()
    environment.activateApplication()
  }
}
