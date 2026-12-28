import AppKit
import Foundation

@MainActor
final class PopupStackController {
  struct Entry {
    let order: UInt64
    let source: any PopupSourceHandle
    let displayEpoch: UInt64
    let state: PopupCardState
    var assignedDisplayID: CGDirectDisplayID
    var cardHeight: CGFloat
    var expiryToken: UUID?
  }

  /// Ordered newest-first (top of stack to bottom).
  var entries: [Entry] = []

  let client: any ReceiverCoreClient
  let settingsStore: HostSettingsStore
  let localization: LocalizationController
  let reduceMotion: ReduceMotionObserver
  let sessionState: SessionStateProvider
  let clipboardWriter: OtpClipboardWriter
  let displayTopologyProvider: @MainActor () -> DisplayTopology
  let windowHost: any PopupWindowHosting
  let expiryScheduler: any PopupExpiryScheduling
  let notificationCenter: NotificationCenter
  nonisolated(unsafe) private var screenObserver: NSObjectProtocol?

  init(
    client: any ReceiverCoreClient,
    settingsStore: HostSettingsStore,
    localization: LocalizationController,
    reduceMotion: ReduceMotionObserver,
    sessionState: SessionStateProvider,
    clipboardWriter: OtpClipboardWriter,
    displayTopologyProvider: @escaping @MainActor () -> DisplayTopology = {
      DisplayTopology.current()
    },
    windowHost: any PopupWindowHosting,
    expiryScheduler: any PopupExpiryScheduling,
    notificationCenter: NotificationCenter = .default
  ) {
    self.client = client
    self.settingsStore = settingsStore
    self.localization = localization
    self.reduceMotion = reduceMotion
    self.sessionState = sessionState
    self.clipboardWriter = clipboardWriter
    self.displayTopologyProvider = displayTopologyProvider
    self.windowHost = windowHost
    self.expiryScheduler = expiryScheduler
    self.notificationCenter = notificationCenter
    screenObserver = MainActorNotificationObserver.observe(
      center: notificationCenter,
      name: NSApplication.didChangeScreenParametersNotification,
      object: nil
    ) { [weak self] in
      self?.handleScreenParametersChanged()
    }
  }

  deinit {
    if let screenObserver {
      notificationCenter.removeObserver(screenObserver)
    }
  }

  func handleOriginal(_ sms: ReceivedSms) {
    guard let epoch = sms.displayEpoch,
      sessionState.unlockedEpoch() == epoch,
      sms.source.isActive()
    else { return }
    let order = sms.original.arrival.order
    guard !entries.contains(where: { $0.order == order }) else { return }
    let topology = displayTopologyProvider()
    guard
      let target = PopupDisplayTarget.resolve(
        savedDisplay: Int(settingsStore.currentSettings.effectivePopupDisplay),
        topology: topology
      )
    else {
      hideAllUndisplayable(order: order)
      return
    }
    let animated = !reduceMotion.reduceMotion
    while entries.count >= PopupLayoutMetrics.maxVisiblePopups {
      guard let oldest = entries.last else { break }
      removeEntries([oldest.order], reason: .evicted, animated: animated)
    }
    let state = PopupCardState(received: sms, displayEpoch: epoch)
    state.onCopyCode = { [weak self] in self?.handleCopyCode(order: order) }
    state.onDismiss = { [weak self] in self?.handleUserDismiss(order: order) }
    let height = PopupCardHeightCalculator.height(
      for: sms.original.body,
      hasOtp: state.hasOtp,
      availableHeight: PopupLayoutMetrics.availableHeight(for: target.effectiveWorkArea)
    )
    entries.insert(
      Entry(
        order: order,
        source: sms.source,
        displayEpoch: epoch,
        state: state,
        assignedDisplayID: target.displayID,
        cardHeight: height,
        expiryToken: nil
      ),
      at: 0
    )
    scheduleExpiry(for: order)
    reflow(
      presenting: order,
      animated: animated,
      duration: PopupLayoutMetrics.shiftDownDuration
    )
  }

  func handlePopupUpdate(_ update: any PopupUpdateHandle) {
    guard update.isCurrent() else { return }
    let source = update.source()
    let order = source.order()
    guard let index = entries.firstIndex(where: { $0.order == order }),
      source.isActive()
    else { return }
    switch update.state() {
    case .pending:
      if !entries[index].state.isExtracting {
        entries[index].state.isExtracting = true
      }
    case .finished(let code):
      finishExtraction(at: index, code: code)
    }
  }

  private func finishExtraction(at index: Int, code: String?) {
    let state = entries[index].state
    state.isExtracting = false
    guard let code, !code.isEmpty else { return }
    guard state.otp != code else { return }
    state.otp = code
    entries[index].cardHeight = PopupCardHeightCalculator.height(
      for: state.body,
      hasOtp: true,
      availableHeight: availableHeight(forDisplayID: entries[index].assignedDisplayID)
    )
    reflow(
      presenting: nil,
      animated: !reduceMotion.reduceMotion,
      duration: PopupLayoutMetrics.otpExpandDuration
    )
  }

  func handleCopyCode(order: UInt64) {
    guard let entry = entries.first(where: { $0.order == order }),
      let otp = entry.state.otp,
      !otp.isEmpty,
      sessionState.unlockedEpoch() == entry.displayEpoch,
      clipboardWriter.copyIfPaired(
        code: otp, source: entry.source, expectedEpoch: entry.displayEpoch)
    else { return }
    let animated = !reduceMotion.reduceMotion
    removeEntries([order], reason: .dismissed, animated: animated)
    reflow(
      presenting: nil,
      animated: animated,
      duration: PopupLayoutMetrics.shiftUpDuration
    )
  }

  func handleUserDismiss(order: UInt64) {
    guard entries.contains(where: { $0.order == order }) else { return }
    let animated = !reduceMotion.reduceMotion
    removeEntries([order], reason: .dismissed, animated: animated)
    reflow(
      presenting: nil,
      animated: animated,
      duration: PopupLayoutMetrics.shiftUpDuration
    )
  }

  func handleExpired(order: UInt64) {
    guard entries.contains(where: { $0.order == order }) else { return }
    let animated = !reduceMotion.reduceMotion
    removeEntries([order], reason: .expired, animated: animated)
    reflow(
      presenting: nil,
      animated: animated,
      duration: PopupLayoutMetrics.shiftUpDuration
    )
  }

  func handleScreenParametersChanged() {
    let topology = displayTopologyProvider()
    if topology.displays.isEmpty {
      hideAllUndisplayable(order: nil)
      return
    }
    reflow(
      presenting: nil,
      animated: !reduceMotion.reduceMotion,
      duration: PopupLayoutMetrics.shiftDownDuration
    )
  }

  func closeAllForLock() {
    let visible = entries
    entries.removeAll()
    for entry in visible {
      if let token = entry.expiryToken {
        expiryScheduler.cancel(token)
      }
      entry.state.isDismissing = true
      try? client.submit(command: .popupClosed(order: entry.order, reason: .locked))
    }
    windowHost.dismissAllImmediately()
  }

  func teardown() {
    if let screenObserver {
      notificationCenter.removeObserver(screenObserver)
      self.screenObserver = nil
    }
    for entry in entries {
      if let token = entry.expiryToken {
        expiryScheduler.cancel(token)
      }
    }
    entries.removeAll()
    expiryScheduler.cancelAll()
    windowHost.dismissAllImmediately()
  }
}
