import Foundation
import os

@testable import PinGlide

final class FakeLatestOtpHandle: LatestOtpHandle {
  struct State {
    var code: String
    var order: UInt64
    var current: Bool
  }

  private let lock: OSAllocatedUnfairLock<State>

  init(code: String = "123456", order: UInt64 = 1, isCurrent: Bool = true) {
    lock = OSAllocatedUnfairLock(initialState: State(code: code, order: order, current: isCurrent))
  }

  var codeValue: String {
    get { lock.withLock { $0.code } }
    set { lock.withLock { $0.code = newValue } }
  }

  var isCurrentValue: Bool {
    get { lock.withLock { $0.current } }
    set { lock.withLock { $0.current = newValue } }
  }

  func code() -> String {
    lock.withLock { $0.code }
  }

  func order() -> UInt64 {
    lock.withLock { $0.order }
  }

  func isCurrent() -> Bool {
    lock.withLock { $0.current }
  }
}

final class FakePopupSourceHandle: PopupSourceHandle {
  struct State {
    var order: UInt64
    var active: Bool
    var paired: Bool
    var closed: PopupClose?
  }

  private let lock: OSAllocatedUnfairLock<State>

  init(
    order: UInt64 = 1, isActive: Bool = true, isPaired: Bool = true, closed: PopupClose? = nil
  ) {
    lock = OSAllocatedUnfairLock(
      initialState: State(order: order, active: isActive, paired: isPaired, closed: closed))
  }

  var isPairedValue: Bool {
    get { lock.withLock { $0.paired } }
    set { lock.withLock { $0.paired = newValue } }
  }

  var isActiveValue: Bool {
    get { lock.withLock { $0.active } }
    set { lock.withLock { $0.active = newValue } }
  }

  var closedValue: PopupClose? {
    get { lock.withLock { $0.closed } }
    set { lock.withLock { $0.closed = newValue } }
  }

  func order() -> UInt64 {
    lock.withLock { $0.order }
  }

  func isActive() -> Bool {
    lock.withLock { $0.active }
  }

  func isPaired() -> Bool {
    lock.withLock { $0.paired }
  }

  func closed() -> PopupClose? {
    lock.withLock { $0.closed }
  }
}

final class FakePopupUpdateHandle: PopupUpdateHandle {
  private struct State {
    var current: Bool
    var extraction: ExtractionState
  }

  private let lock: OSAllocatedUnfairLock<State>
  let sourceValue: any PopupSourceHandle

  init(
    isCurrent: Bool = true,
    source: any PopupSourceHandle = FakePopupSourceHandle(),
    state: ExtractionState = .pending
  ) {
    lock = OSAllocatedUnfairLock(initialState: State(current: isCurrent, extraction: state))
    sourceValue = source
  }

  var isCurrentValue: Bool {
    get { lock.withLock { $0.current } }
    set { lock.withLock { $0.current = newValue } }
  }

  var stateValue: ExtractionState {
    get { lock.withLock { $0.extraction } }
    set { lock.withLock { $0.extraction = newValue } }
  }

  func isCurrent() -> Bool {
    lock.withLock { $0.current }
  }

  func source() -> any PopupSourceHandle {
    sourceValue
  }

  func state() -> ExtractionState {
    lock.withLock { $0.extraction }
  }
}

final class FakePairingOperationHandle: PairingOperationHandle {
  struct State {
    var progress: PairingProgress = .preparing
    var qr: PairingQr?
    var adding: Bool = false
    var recovering: Bool = false
    var enrolling: Bool = true
    var delivery: DeliveryStatus = .unregistered
    var cancelCount = 0
  }

  private let lock: OSAllocatedUnfairLock<State>

  init(
    progress: PairingProgress = .preparing,
    qr: PairingQr? = nil,
    addingSender: Bool = false,
    recoveringReceiver: Bool = false,
    enrollmentActive: Bool = true,
    deliveryStatus: DeliveryStatus = .unregistered
  ) {
    lock = OSAllocatedUnfairLock(
      initialState: State(
        progress: progress,
        qr: qr,
        adding: addingSender,
        recovering: recoveringReceiver,
        enrolling: enrollmentActive,
        delivery: deliveryStatus
      ))
  }

  var progressValue: PairingProgress {
    get { lock.withLock { $0.progress } }
    set { lock.withLock { $0.progress = newValue } }
  }

  var qrValue: PairingQr? {
    get { lock.withLock { $0.qr } }
    set { lock.withLock { $0.qr = newValue } }
  }

  var cancelCount: Int {
    lock.withLock { $0.cancelCount }
  }

  func progress() -> PairingProgress {
    lock.withLock { $0.progress }
  }

  func qr() -> PairingQr? {
    lock.withLock { $0.qr }
  }

  func addingSender() -> Bool {
    lock.withLock { $0.adding }
  }

  func recoveringReceiver() -> Bool {
    lock.withLock { $0.recovering }
  }

  func enrollmentActive() -> Bool {
    lock.withLock { $0.enrolling }
  }

  func deliveryStatus() -> DeliveryStatus {
    lock.withLock { $0.delivery }
  }

  func cancel() {
    lock.withLock { $0.cancelCount += 1 }
  }
}

final class FakeReceiverRegistrationHandle: ReceiverRegistrationHandle {
  struct State {
    var snapshot = RegistrationSnapshot(status: .unregistered, pairings: [])
    var renameHandler: @Sendable (String, String) throws -> String = { _, name in name }
    var deleteHandler: @Sendable (String) throws -> Void = { _ in }
    var senderLabelHandler: @Sendable (String) throws -> String? = { _ in nil }
    var pairingAction: PairingStart?
    var pairingUnavailable: Bool = false
    var reconciled: Bool = false
    var renamed: [(pairingId: String, name: String)] = []
    var deleted: [String] = []
  }

  private let lock: OSAllocatedUnfairLock<State>

  init() {
    lock = OSAllocatedUnfairLock(initialState: State())
  }

  var snapshotValue: RegistrationSnapshot {
    get { lock.withLock { $0.snapshot } }
    set { lock.withLock { $0.snapshot = newValue } }
  }

  var pairingActionValue: PairingStart? {
    get { lock.withLock { $0.pairingAction } }
    set { lock.withLock { $0.pairingAction = newValue } }
  }

  var reconciledValue: Bool {
    get { lock.withLock { $0.reconciled } }
    set { lock.withLock { $0.reconciled = newValue } }
  }

  var renamedCalls: [(pairingId: String, name: String)] {
    lock.withLock { $0.renamed }
  }

  var deletedCalls: [String] {
    lock.withLock { $0.deleted }
  }

  func setRenameHandler(_ handler: @escaping @Sendable (String, String) throws -> String) {
    lock.withLock { $0.renameHandler = handler }
  }

  func setDeleteHandler(_ handler: @escaping @Sendable (String) throws -> Void) {
    lock.withLock { $0.deleteHandler = handler }
  }

  func setSenderLabelHandler(_ handler: @escaping @Sendable (String) throws -> String?) {
    lock.withLock { $0.senderLabelHandler = handler }
  }

  func snapshot() -> RegistrationSnapshot {
    lock.withLock { $0.snapshot }
  }

  func renameSender(pairingId: String, name: String) throws -> String {
    let handler = lock.withLock { state -> (@Sendable (String, String) throws -> String) in
      state.renamed.append((pairingId: pairingId, name: name))
      return state.renameHandler
    }
    return try handler(pairingId, name)
  }

  func deleteUnreadablePairing(pairingId: String) throws {
    let handler = lock.withLock { state -> (@Sendable (String) throws -> Void) in
      state.deleted.append(pairingId)
      return state.deleteHandler
    }
    try handler(pairingId)
  }

  func senderLabel(pairingId: String) throws -> String? {
    let handler = lock.withLock { $0.senderLabelHandler }
    return try handler(pairingId)
  }

  func pairingAction() -> PairingStart? {
    lock.withLock { $0.pairingAction }
  }

  func pairingUnavailable(
    delivery: DeliveryStatus, adding: Bool, progress: PairingProgress
  ) -> Bool {
    lock.withLock { $0.pairingUnavailable }
  }

  func reconciled() -> Bool {
    lock.withLock { $0.reconciled }
  }
}
