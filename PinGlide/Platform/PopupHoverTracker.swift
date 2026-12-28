import AppKit

@MainActor
struct PopupHoverTracker {
  private var cardTrackingArea: NSTrackingArea?
  private var closeButtonTrackingArea: NSTrackingArea?
  private var isInsideCard = false
  private var isInsideCloseButton = false
  private var isHoverActive = false

  mutating func updateTrackingAreas(
    in view: NSView, cardRect: CGRect, closeButtonRect: CGRect
  ) {
    if let cardTrackingArea {
      view.removeTrackingArea(cardTrackingArea)
    }
    if let closeButtonTrackingArea {
      view.removeTrackingArea(closeButtonTrackingArea)
    }
    let cardArea = makeTrackingArea(rect: cardRect, owner: view)
    let closeButtonArea = makeTrackingArea(rect: closeButtonRect, owner: view)
    view.addTrackingArea(cardArea)
    view.addTrackingArea(closeButtonArea)
    cardTrackingArea = cardArea
    closeButtonTrackingArea = closeButtonArea
  }

  mutating func dispatch(
    trackingArea: NSTrackingArea?, entered: Bool
  ) -> (handled: Bool, hovered: Bool?) {
    guard let trackingArea else { return (false, nil) }
    if trackingArea === cardTrackingArea {
      isInsideCard = entered
    } else if trackingArea === closeButtonTrackingArea {
      isInsideCloseButton = entered
    } else {
      return (false, nil)
    }
    let shouldHover = isInsideCard || (isHoverActive && isInsideCloseButton)
    guard shouldHover != isHoverActive else { return (true, nil) }
    isHoverActive = shouldHover
    return (true, shouldHover)
  }

  private func makeTrackingArea(rect: CGRect, owner: NSView) -> NSTrackingArea {
    NSTrackingArea(
      rect: rect,
      options: [.mouseEnteredAndExited, .activeAlways],
      owner: owner,
      userInfo: nil
    )
  }
}
