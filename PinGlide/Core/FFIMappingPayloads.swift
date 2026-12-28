import Foundation
import ReceiverCoreFFI

extension FFIMapping {
  static func modelSource(_ value: ReceiverCoreFFI.ModelSource) -> ModelSource {
    switch value {
    case .builtIn: return .builtIn
    case .custom: return .custom
    }
  }

  static func ffiModelSource(_ value: ModelSource) -> ReceiverCoreFFI.ModelSource {
    switch value {
    case .builtIn: return .builtIn
    case .custom: return .custom
    }
  }

  static func customModel(_ value: ReceiverCoreFFI.CustomModel) -> CustomModel {
    CustomModel(
      baseUrl: value.baseUrl,
      modelName: value.modelName,
      reasoningEffort: value.reasoningEffort,
      hasSavedKey: value.hasSavedKey
    )
  }

  static func ffiCustomModel(_ value: CustomModel) -> ReceiverCoreFFI.CustomModel {
    ReceiverCoreFFI.CustomModel(
      baseUrl: value.baseUrl,
      modelName: value.modelName,
      reasoningEffort: value.reasoningEffort,
      hasSavedKey: value.hasSavedKey
    )
  }

  static func settingsSnapshot(_ value: ReceiverCoreFFI.SettingsSnapshot) -> CoreSettingsSnapshot {
    CoreSettingsSnapshot(
      enabled: value.enabled,
      source: modelSource(value.source),
      custom: value.custom.map(customModel)
    )
  }

  static func qrMatrix(_ value: ReceiverCoreFFI.QrMatrix) -> QrMatrix {
    QrMatrix(width: value.width, modules: value.modules)
  }

  static func pairingQr(_ value: ReceiverCoreFFI.PairingQr?) -> PairingQr? {
    guard let value else { return nil }
    return PairingQr(
      matrix: qrMatrix(value.matrix), remainingSeconds: value.remainingSeconds)
  }

  static func arrival(_ value: ReceiverCoreFFI.Arrival) -> Arrival {
    Arrival(time: value.time, order: value.order, unlockedEpoch: value.unlockedEpoch)
  }

  static func original(_ value: ReceiverCoreFFI.Original) -> SmsOriginal {
    SmsOriginal(
      arrival: arrival(value.arrival),
      sourceTime: value.sourceTime,
      pairingId: value.pairingId,
      body: value.body
    )
  }

  static func extractionState(_ value: ReceiverCoreFFI.ExtractionState) -> ExtractionState {
    switch value {
    case .pending: return .pending
    case .finished(let code): return .finished(code: code)
    }
  }

  static func popupClose(_ value: ReceiverCoreFFI.PopupClose) -> PopupClose {
    switch value {
    case .dismissed: return .dismissed
    case .expired: return .expired
    case .evicted: return .evicted
    case .locked: return .locked
    }
  }

  static func ffiPopupClose(_ value: PopupClose) -> ReceiverCoreFFI.PopupClose {
    switch value {
    case .dismissed: return .dismissed
    case .expired: return .expired
    case .evicted: return .evicted
    case .locked: return .locked
    }
  }

  static func command(_ value: ReceiverCoreCommand) -> ReceiverCoreFFI.Command {
    switch value {
    case .cancelPairing:
      return .cancelPairing
    case .sessionLocked:
      return .sessionLocked
    case .sessionUnlocked(let epoch):
      return .sessionUnlocked(epoch: epoch)
    case .popupClosed(let order, let reason):
      return .popupClosed(order: order, reason: ffiPopupClose(reason))
    case .refresh:
      return .refresh
    }
  }
}
