import Foundation
import Observation

/// Long-lived per-popup state so `Event.popupUpdate` mutates a live card in place.
@MainActor
@Observable
final class PopupCardState {
  let order: UInt64
  let body: String
  let senderName: String
  let source: any PopupSourceHandle
  let displayEpoch: UInt64

  var otp: String?
  var isExtracting: Bool
  var isHovered = false
  var isDismissing = false

  @ObservationIgnored var onCopyCode: (@MainActor () -> Void)?
  @ObservationIgnored var onDismiss: (@MainActor () -> Void)?

  var hasOtp: Bool {
    otp?.isEmpty == false
  }

  init(received: ReceivedSms, displayEpoch: UInt64) {
    self.order = received.original.arrival.order
    self.body = received.original.body
    self.senderName = received.senderName
    self.source = received.source
    self.displayEpoch = displayEpoch
    self.otp = received.otp.isEmpty ? nil : received.otp
    self.isExtracting = false
  }
}
