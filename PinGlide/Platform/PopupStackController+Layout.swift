import AppKit
import Foundation

extension PopupStackController {
  func scheduleExpiry(for order: UInt64) {
    let duration = PopupExpiryDuration.parse(
      settingsStore.currentSettings.popupDurationSeconds)
    guard case .seconds = duration else { return }
    let token = expiryScheduler.schedule(duration: duration) { [weak self] in
      self?.handleExpired(order: order)
    }
    if let index = entries.firstIndex(where: { $0.order == order }) {
      entries[index].expiryToken = token
    }
  }

  func removeEntries(_ orders: [UInt64], reason: PopupClose, animated: Bool) {
    for order in orders {
      guard let index = entries.firstIndex(where: { $0.order == order }) else { continue }
      let entry = entries.remove(at: index)
      if let token = entry.expiryToken {
        expiryScheduler.cancel(token)
      }
      entry.state.isDismissing = true
      try? client.submit(command: .popupClosed(order: order, reason: reason))
      windowHost.dismiss(order: order, animated: animated)
    }
  }

  func hideAllUndisplayable(order newOrder: UInt64? = nil) {
    let visible = entries
    entries.removeAll()
    var reported = Set<UInt64>()
    for entry in visible {
      if let token = entry.expiryToken {
        expiryScheduler.cancel(token)
      }
      entry.state.isDismissing = true
      try? client.popupUndisplayable(order: entry.order)
      reported.insert(entry.order)
    }
    windowHost.dismissAllImmediately()
    if let newOrder, !reported.contains(newOrder) {
      try? client.popupUndisplayable(order: newOrder)
    }
  }

  func dismissEntry(order: UInt64, reason: PopupClose) {
    guard entries.contains(where: { $0.order == order }) else { return }
    let animated = !reduceMotion.reduceMotion
    removeEntries([order], reason: reason, animated: animated)
    reflow(
      presenting: nil,
      topology: displayTopologyProvider(),
      animated: animated,
      duration: PopupLayoutMetrics.shiftUpDuration
    )
  }

  func reflow(
    presenting newOrder: UInt64?, topology: DisplayTopology, animated: Bool,
    duration: TimeInterval
  ) {
    guard !topology.displays.isEmpty else {
      hideAllUndisplayable(order: newOrder)
      return
    }
    if let primary = PopupDisplayTarget.resolve(savedDisplay: 1, topology: topology) {
      for index in entries.indices
      where !topology.displays.contains(where: {
        $0.displayID == entries[index].assignedDisplayID
      }) {
        entries[index].assignedDisplayID = primary.displayID
      }
    }
    recomputeCardHeights(in: topology)
    var frames: [UInt64: CGRect] = [:]
    var evictedOrders: [UInt64] = []
    let grouped = Dictionary(grouping: entries.indices) {
      entries[$0].assignedDisplayID
    }
    for displayID in grouped.keys.sorted() {
      guard let indices = grouped[displayID],
        let display = topology.displays.first(where: { $0.displayID == displayID })
      else { continue }
      let items = indices.map {
        PopupStackItem(order: entries[$0].order, height: entries[$0].cardHeight)
      }
      let result = PopupStackLayout.compute(
        workArea: display.effectiveWorkArea, items: items)
      frames.merge(result.frames) { _, new in new }
      evictedOrders.append(contentsOf: result.evictedOrders)
    }
    if !evictedOrders.isEmpty {
      removeEntries(evictedOrders, reason: .evicted, animated: animated)
      let evictedSet = Set(evictedOrders)
      frames = frames.filter { !evictedSet.contains($0.key) }
    }
    if let newOrder {
      let entry = entries.first(where: { $0.order == newOrder })
      let frame = frames[newOrder]
      if let entry, let frame {
        windowHost.present(
          state: entry.state,
          cardFrame: frame,
          localization: localization,
          reduceMotion: reduceMotion,
          animated: animated
        )
      }
    }
    var otherFrames = frames
    if let newOrder {
      otherFrames.removeValue(forKey: newOrder)
    }
    if !otherFrames.isEmpty {
      windowHost.updateFrames(otherFrames, animated: animated, duration: duration)
    }
  }

  private func recomputeCardHeights(in topology: DisplayTopology) {
    for index in entries.indices {
      guard
        let display = topology.displays.first(where: {
          $0.displayID == entries[index].assignedDisplayID
        })
      else { continue }
      let available = PopupLayoutMetrics.availableHeight(for: display.effectiveWorkArea)
      let state = entries[index].state
      let bodyHeight = PopupCardHeightCalculator.bodyViewportHeight(
        for: state.body, hasOtp: state.hasOtp, availableHeight: available)
      if state.bodyHeight != bodyHeight {
        state.bodyHeight = bodyHeight
      }
      entries[index].cardHeight = PopupCardHeightCalculator.height(
        for: state.body, hasOtp: state.hasOtp, availableHeight: available)
    }
  }
}
