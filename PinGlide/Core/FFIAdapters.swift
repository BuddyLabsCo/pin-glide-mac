import Foundation
import ReceiverCoreFFI

final class SecretProtectorBridge: ReceiverCoreFFI.SecretProtector, @unchecked Sendable {
  private let protector: any SecretProtector

  init(_ protector: any SecretProtector) {
    self.protector = protector
  }

  func protect(plaintext: Data) throws -> Data {
    do {
      return try protector.protect(plaintext: plaintext)
    } catch let error as CoreError {
      throw CoreErrorMapping.map(error)
    } catch {
      throw ReceiverCoreFFI.CoreError.Io(message: String(describing: error))
    }
  }

  func unprotect(ciphertext: Data) throws -> Data {
    do {
      return try protector.unprotect(ciphertext: ciphertext)
    } catch let error as CoreError {
      throw CoreErrorMapping.map(error)
    } catch {
      throw ReceiverCoreFFI.CoreError.Io(message: String(describing: error))
    }
  }
}

extension EventWaker: ReceiverCoreFFI.EventWaker {}
extension SessionStateProvider: ReceiverCoreFFI.SessionStateProvider {}

final class FFIConnectivityController: ConnectivityControlling, @unchecked Sendable {
  let source = ConnectivitySource()

  func setSuspended(_ suspended: Bool) {
    source.setSuspended(suspended: suspended)
  }

  func improved() {
    source.improved()
  }
}

final class LivePairingOperationHandle: PairingOperationHandle, @unchecked Sendable {
  let raw: ReceiverCoreFFI.PairingOperation

  init(raw: ReceiverCoreFFI.PairingOperation) {
    self.raw = raw
  }

  func progress() -> PairingProgress {
    FFIMapping.pairingProgress(raw.progress())
  }

  func qr() -> PairingQr? {
    FFIMapping.pairingQr(raw.qr())
  }

  func addingSender() -> Bool {
    raw.addingSender()
  }

  func recoveringReceiver() -> Bool {
    raw.recoveringReceiver()
  }

  func enrollmentActive() -> Bool {
    raw.enrollmentActive()
  }

  func deliveryStatus() -> DeliveryStatus {
    FFIMapping.deliveryStatus(raw.deliveryStatus())
  }

  func cancel() {
    raw.cancel()
  }
}

final class LiveReceiverRegistrationHandle: ReceiverRegistrationHandle, @unchecked Sendable {
  private let raw: ReceiverCoreFFI.ReceiverRegistration

  init(raw: ReceiverCoreFFI.ReceiverRegistration) {
    self.raw = raw
  }

  func snapshot() -> RegistrationSnapshot {
    FFIMapping.registrationSnapshot(raw.snapshot())
  }

  func renameSender(pairingId: String, name: String) throws -> String {
    do {
      return try raw.renameSender(pairingId: pairingId, name: name)
    } catch let error as ReceiverCoreFFI.SenderNameError {
      throw CoreErrorMapping.map(error)
    } catch let error as ReceiverCoreFFI.CoreError {
      throw CoreErrorMapping.map(error)
    }
  }

  func deleteUnreadablePairing(pairingId: String) throws {
    do {
      try raw.deleteUnreadablePairing(pairingId: pairingId)
    } catch let error as ReceiverCoreFFI.CoreError {
      throw CoreErrorMapping.map(error)
    }
  }

  func senderLabel(pairingId: String) throws -> String? {
    do {
      return try raw.senderLabel(pairingId: pairingId)
    } catch let error as ReceiverCoreFFI.CoreError {
      throw CoreErrorMapping.map(error)
    }
  }

  func pairingAction() -> PairingStart? {
    raw.pairingAction().map(FFIMapping.pairingStart)
  }

  func pairingUnavailable(
    delivery: DeliveryStatus, adding: Bool, progress: PairingProgress
  ) -> Bool {
    raw.pairingUnavailable(
      delivery: FFIMapping.ffiDeliveryStatus(delivery),
      adding: adding,
      progress: FFIMapping.ffiPairingProgress(progress)
    )
  }

  func reconciled() -> Bool {
    raw.reconciled()
  }
}

final class LivePopupSourceHandle: PopupSourceHandle, @unchecked Sendable {
  private let raw: ReceiverCoreFFI.PopupSource

  init(raw: ReceiverCoreFFI.PopupSource) {
    self.raw = raw
  }

  func order() -> UInt64 {
    raw.order()
  }

  func isActive() -> Bool {
    raw.isActive()
  }

  func isPaired() -> Bool {
    raw.isPaired()
  }

  func closed() -> PopupClose? {
    raw.closed().map(FFIMapping.popupClose)
  }
}

final class LiveLatestOtpHandle: LatestOtpHandle, @unchecked Sendable {
  private let raw: ReceiverCoreFFI.LatestOtp

  init(raw: ReceiverCoreFFI.LatestOtp) {
    self.raw = raw
  }

  func code() -> String {
    raw.code()
  }

  func order() -> UInt64 {
    raw.order()
  }

  func isCurrent() -> Bool {
    raw.isCurrent()
  }
}

final class LivePopupUpdateHandle: PopupUpdateHandle, @unchecked Sendable {
  private let raw: ReceiverCoreFFI.PopupUpdate

  init(raw: ReceiverCoreFFI.PopupUpdate) {
    self.raw = raw
  }

  func isCurrent() -> Bool {
    raw.isCurrent()
  }

  func source() -> any PopupSourceHandle {
    LivePopupSourceHandle(raw: raw.source())
  }

  func state() -> ExtractionState {
    FFIMapping.extractionState(raw.state())
  }
}

extension ReceiverCoreEvent {
  init(ffiEvent: ReceiverCoreFFI.Event) {
    switch ffiEvent {
    case .refresh:
      self = .refresh
    case .state(let snapshot):
      self = .state(FFIMapping.snapshot(snapshot))
    case .original(let message):
      self = .original(
        ReceivedSms(
          original: FFIMapping.original(message.original),
          senderName: message.senderName,
          source: LivePopupSourceHandle(raw: message.source),
          displayEpoch: message.displayEpoch,
          otp: message.otp
        ))
    case .popupUpdate(let update):
      self = .popupUpdate(LivePopupUpdateHandle(raw: update))
    }
  }
}
