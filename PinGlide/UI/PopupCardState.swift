import Foundation
import Observation

/// Long-lived per-popup state so `Event.popupUpdate` mutates a live card in place.
@MainActor
@Observable
final class PopupCardState {
  let order: UInt64
  let body: String
  let senderName: String

  var otp: String?
  var isExtracting: Bool
  var isHovered = false
  var isDismissing = false
  var bodyHeight: CGFloat

  @ObservationIgnored var onCopyCode: (@MainActor () -> Void)?
  @ObservationIgnored var onDismiss: (@MainActor () -> Void)?

  var hasOtp: Bool {
    otp?.isEmpty == false
  }

  init(received: ReceivedSms) {
    let resolvedOtp = received.otp.isEmpty ? nil : received.otp
    self.order = received.original.arrival.order
    self.body = received.original.body
    self.senderName = received.senderName
    self.otp = resolvedOtp
    self.isExtracting = false
    self.bodyHeight =
      PopupCardHeightCalculator.heights(
        for: received.original.body,
        hasOtp: resolvedOtp != nil,
        availableHeight: PopupLayoutMetrics.maxCardHeight
      ).body
  }
}
