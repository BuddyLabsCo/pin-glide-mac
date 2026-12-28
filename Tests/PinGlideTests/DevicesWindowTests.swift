import AppKit
import Testing

@testable import PinGlide

private struct GearCase {
  let route: MainRoute
  let status: RegistrationStatus
  let expected: Bool
}

@MainActor
private func findScrollView(in view: NSView?) -> NSScrollView? {
  guard let view else { return nil }
  if let scrollView = view as? NSScrollView {
    return scrollView
  }
  for subview in view.subviews {
    if let found = findScrollView(in: subview) {
      return found
    }
  }
  return nil
}

@MainActor
private func allSubviews<T: NSView>(ofType type: T.Type, in view: NSView?) -> [T] {
  guard let view else { return [] }
  var matches: [T] = []
  if let typed = view as? T {
    matches.append(typed)
  }
  for subview in view.subviews {
    matches.append(contentsOf: allSubviews(ofType: type, in: subview))
  }
  return matches
}

@MainActor
private func clickSaveButton(in window: NSWindow, editorView: NSView) throws {
  let editorRect = editorView.convert(editorView.bounds, to: nil).insetBy(dx: -2, dy: -2)
  let buttons = allSubviews(ofType: NSView.self, in: window.contentView).filter { view in
    guard String(describing: type(of: view)) == "_FocusRingView" else { return false }
    let center = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
    return editorRect.contains(center)
  }
  let saveButton = try #require(
    buttons.max { lhs, rhs in
      lhs.convert(NSPoint(x: lhs.bounds.midX, y: lhs.bounds.midY), to: nil).x
        < rhs.convert(NSPoint(x: rhs.bounds.midX, y: rhs.bounds.midY), to: nil).x
    })
  let point = saveButton.convert(
    NSPoint(x: saveButton.bounds.midX, y: saveButton.bounds.midY), to: nil)
  let timestamp = ProcessInfo.processInfo.systemUptime
  let down = try #require(
    NSEvent.mouseEvent(
      with: .leftMouseDown,
      location: point,
      modifierFlags: [],
      timestamp: timestamp,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 1,
      clickCount: 1,
      pressure: 1
    ))
  let up = try #require(
    NSEvent.mouseEvent(
      with: .leftMouseUp,
      location: point,
      modifierFlags: [],
      timestamp: timestamp,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 2,
      clickCount: 1,
      pressure: 0
    ))
  NSApp.postEvent(up, atStart: true)
  window.sendEvent(down)
}

@MainActor
private func settleLayout(_ window: NSWindow, milliseconds: Int64) async {
  try? await Task.sleep(for: .milliseconds(milliseconds))
  window.contentView?.layoutSubtreeIfNeeded()
  window.layoutIfNeeded()
}

@Suite("Main devices fixed window and settings gear")
@MainActor
struct DevicesWindowTests {
  @Test("Fixed Main window keeps 396x540 dimensions while rows expand and show validation errors")
  func fixedWindowAroundExpansionAndError() async throws {
    let client = FakeReceiverCoreClient()
    client.registration.snapshotValue = RegistrationSnapshot(
      status: .registered,
      pairings: [
        makeSenderDevice("p1", "Pixel 9 Pro"),
        makeSenderDevice("p2", "Work Phone"),
        makeSenderDevice("p3", "Xiaomi 15 Ultra"),
        makeSenderDevice("p4", "Test Phone"),
      ]
    )
    client.registration.pairingActionValue = .addSender
    client.registration.setRenameHandler { _, _ in throw SenderNameError.duplicate }
    let coordinator = MainRouteCoordinator(
      route: .devices,
      localization: makeTestLocalization(),
      reduceMotion: ControllableReduceMotion(true).makeObserver(),
      client: client
    )
    let flow = try #require(coordinator.flow)
    coordinator.showMain()
    defer { coordinator.closeMain() }
    let window = try #require(coordinator.mainWindowController.window)
    let initialFrame = window.frame
    await settleLayout(window, milliseconds: 100)
    let scrollView = try #require(findScrollView(in: window.contentView))
    let documentView = try #require(scrollView.documentView)
    let collapsedHeight = documentView.frame.height
    #expect(abs(initialFrame.width - 396) < 0.5)
    #expect(abs(initialFrame.height - 540) < 0.5)
    #expect(!window.styleMask.contains(.resizable))
    #expect(window.standardWindowButton(.zoomButton)?.isEnabled == false)

    flow.toggleExpandedSender("p4")
    await settleLayout(window, milliseconds: 350)
    #expect(abs(window.frame.width - initialFrame.width) < 0.5)
    #expect(abs(window.frame.height - initialFrame.height) < 0.5)
    let expandedHeight = documentView.frame.height
    #expect(expandedHeight > collapsedHeight)
    let expandedOriginY = scrollView.contentView.bounds.origin.y
    #expect(expandedOriginY > 0)

    flow.setExpandedSenderDraft("Pixel 9 Pro")
    flow.saveExpandedSenderName()
    #expect(flow.deviceEditor?.renameError == .duplicate)
    await settleLayout(window, milliseconds: 350)
    #expect(abs(window.frame.width - initialFrame.width) < 0.5)
    #expect(abs(window.frame.height - initialFrame.height) < 0.5)
    #expect(documentView.frame.height > expandedHeight)
    let errorOriginY = scrollView.contentView.bounds.origin.y
    #expect(errorOriginY > expandedOriginY)
  }

  @Test("Successful Save collapses the editor and cancels the live caret request")
  func renameSuccessCancelsCaretObservers() async throws {
    let client = FakeReceiverCoreClient()
    client.registration.snapshotValue = RegistrationSnapshot(
      status: .registered,
      pairings: [
        makeSenderDevice("p1", "Pixel 9 Pro"),
        makeSenderDevice("p2", "Work Phone"),
      ]
    )
    client.registration.pairingActionValue = .addSender
    client.registration.setRenameHandler { _, name in name }
    let coordinator = MainRouteCoordinator(
      route: .devices,
      localization: makeTestLocalization(),
      reduceMotion: ControllableReduceMotion(true).makeObserver(),
      client: client
    )
    let flow = try #require(coordinator.flow)
    coordinator.showMain()
    defer { coordinator.closeMain() }
    let window = try #require(coordinator.mainWindowController.window)
    window.resignKey()
    #expect(!window.isKeyWindow)
    await settleLayout(window, milliseconds: 100)

    flow.toggleExpandedSender("p1")
    await settleLayout(window, milliseconds: 150)
    let caretViews = allSubviews(ofType: WindowCaretToEndView.self, in: window.contentView)
    let expandedCaret = try #require(caretViews.first { $0.hasPendingRequest })
    #expect(expandedCaret.activeObserverCount > 0)
    _ = window.makeFirstResponder(nil)
    expandedCaret.requestCaretToEnd(2)
    #expect(expandedCaret.hasPendingRequest)
    #expect(expandedCaret.activeObserverCount > 0)

    client.registration.snapshotValue = RegistrationSnapshot(
      status: .registered,
      pairings: [
        makeSenderDevice("p1", "Renamed Phone"),
        makeSenderDevice("p2", "Work Phone"),
      ]
    )
    flow.setExpandedSenderDraft("Renamed Phone")
    await settleLayout(window, milliseconds: 100)
    #expect(flow.deviceEditor?.draft == "Renamed Phone")
    #expect(expandedCaret.hasPendingRequest)
    #expect(expandedCaret.activeObserverCount > 0)
    try clickSaveButton(in: window, editorView: expandedCaret)
    await settleLayout(window, milliseconds: 150)

    #expect(client.registration.renamedCalls.count == 1)
    #expect(client.registration.renamedCalls.first?.pairingId == "p1")
    #expect(client.registration.renamedCalls.first?.name == "Renamed Phone")
    #expect(flow.deviceEditor == nil)
    #expect(!(window.firstResponder is NSTextView))
    #expect(expandedCaret.activeObserverCount == 0)
    let remainingCaretViews = allSubviews(ofType: WindowCaretToEndView.self, in: window.contentView)
    #expect(!remainingCaretViews.isEmpty)
    #expect(remainingCaretViews.allSatisfy { !$0.hasPendingRequest && $0.activeObserverCount == 0 })
  }

  @Test("Settings gear shows only on devices for a non-unregistered Receiver")
  func settingsGearVisibility() {
    let cases: [GearCase] = [
      GearCase(route: .devices, status: .registered, expected: true),
      GearCase(route: .devices, status: .revoked, expected: true),
      GearCase(route: .devices, status: .missingCredential, expected: true),
      GearCase(route: .devices, status: .malformed, expected: true),
      GearCase(route: .devices, status: .unavailable, expected: true),
      GearCase(route: .devices, status: .unregistered, expected: false),
      GearCase(route: .welcome, status: .registered, expected: false),
      GearCase(route: .pairing, status: .registered, expected: false),
      GearCase(route: .addSender, status: .registered, expected: false),
      GearCase(route: .recoverReceiver, status: .registered, expected: false),
    ]
    let reduceMotion = ControllableReduceMotion(true).makeObserver()
    for testCase in cases {
      let harness = makeDevicesTestFlow(status: testCase.status)
      let view = MainRootView(
        route: testCase.route,
        localization: harness.localization,
        reduceMotion: reduceMotion,
        flow: harness.flow
      )
      #expect(view.showsSettingsGear == testCase.expected)
    }
  }
}
