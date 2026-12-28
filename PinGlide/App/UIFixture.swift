#if DEBUG
  import AppKit
  import Foundation
  import os

  enum UIFixtureAppearance: String, Sendable {
    case light
    case dark
  }

  struct UIFixtureConfiguration: Sendable {
    let route: MainRoute
    let mode: PairingSlotMode
    let progress: PairingProgress?
    let qr: PairingQr?
    let language: LocalizationController.ResolvedLanguage
    let appearance: UIFixtureAppearance
    let reduceMotion: Bool
    let nameDraft: String?
    let nameError: SenderNameError?

    static func parse(arguments: [String]) -> UIFixtureConfiguration? {
      guard let value = arguments.first(where: { $0.hasPrefix("--ui-fixture=") }) else {
        return nil
      }
      let name = String(value.dropFirst("--ui-fixture=".count))
      let reduceMotion = arguments.contains("--ui-fixture-reduce-motion")
      return configuration(named: name, reduceMotion: reduceMotion)
    }

    private static func configuration(
      named name: String, reduceMotion: Bool
    ) -> UIFixtureConfiguration? {
      let zh = LocalizationController.ResolvedLanguage.chinese
      let en = LocalizationController.ResolvedLanguage.english
      switch name {
      case "welcome-light-zh":
        return UIFixtureConfiguration(
          route: .welcome, mode: .enrollment, progress: nil, qr: nil,
          language: zh, appearance: .light, reduceMotion: reduceMotion,
          nameDraft: nil, nameError: nil)
      case "welcome-dark-en":
        return UIFixtureConfiguration(
          route: .welcome, mode: .enrollment, progress: nil, qr: nil,
          language: en, appearance: .dark, reduceMotion: reduceMotion,
          nameDraft: nil, nameError: nil)
      case "pairing-waiting-light":
        return UIFixtureConfiguration(
          route: .pairing, mode: .enrollment, progress: .waiting(seconds: 298),
          qr: fixtureQR(remainingSeconds: 298), language: zh, appearance: .light,
          reduceMotion: reduceMotion, nameDraft: nil, nameError: nil)
      case "pairing-waiting-dark":
        return UIFixtureConfiguration(
          route: .pairing, mode: .enrollment, progress: .waiting(seconds: 298),
          qr: fixtureQR(remainingSeconds: 298), language: zh, appearance: .dark,
          reduceMotion: reduceMotion, nameDraft: nil, nameError: nil)
      case "pairing-loading-light":
        return UIFixtureConfiguration(
          route: .pairing, mode: .enrollment, progress: .connecting, qr: nil,
          language: zh, appearance: .light, reduceMotion: reduceMotion,
          nameDraft: nil, nameError: nil)
      case "pairing-completed-error-light":
        return UIFixtureConfiguration(
          route: .addSender, mode: .addSender, progress: .completed(pairingId: "pixel-9-pro"),
          qr: nil, language: zh, appearance: .light, reduceMotion: reduceMotion,
          nameDraft: "Pixel 9 Pro", nameError: .duplicate)
      case "pairing-expired-light":
        return UIFixtureConfiguration(
          route: .pairing, mode: .enrollment, progress: .finished(.expired), qr: nil,
          language: zh, appearance: .light, reduceMotion: reduceMotion,
          nameDraft: nil, nameError: nil)
      case "recovery-waiting-light":
        return UIFixtureConfiguration(
          route: .recoverReceiver, mode: .recoverReceiver, progress: .waiting(seconds: 292),
          qr: fixtureQR(remainingSeconds: 292), language: zh, appearance: .light,
          reduceMotion: reduceMotion, nameDraft: nil, nameError: nil)
      case "recovery-unavailable-dark":
        return UIFixtureConfiguration(
          route: .recoverReceiver, mode: .recoverReceiver,
          progress: .finished(.recoveryUnavailable), qr: nil, language: zh,
          appearance: .dark, reduceMotion: reduceMotion, nameDraft: nil, nameError: nil)
      default:
        return nil
      }
    }

    private static func fixtureQR(remainingSeconds: UInt64) -> PairingQr {
      let width = 25
      var modules = [UInt8](repeating: 0, count: width * width)
      func set(_ row: Int, _ column: Int, _ dark: Bool) {
        guard row >= 0, row < width, column >= 0, column < width else { return }
        modules[row * width + column] = dark ? 1 : 0
      }
      func finder(_ row: Int, _ column: Int) {
        for r in 0..<7 {
          for c in 0..<7 {
            let edge = r == 0 || r == 6 || c == 0 || c == 6
            let inner = (2...4).contains(r) && (2...4).contains(c)
            set(row + r, column + c, edge || inner)
          }
        }
      }
      finder(0, 0)
      finder(0, width - 7)
      finder(width - 7, 0)
      for index in 8..<(width - 8) {
        set(6, index, index.isMultiple(of: 2))
        set(index, 6, index.isMultiple(of: 2))
      }
      for row in 0..<width {
        for column in 0..<width {
          let inFinder =
            (row < 8 && column < 8)
            || (row < 8 && column >= width - 8)
            || (row >= width - 8 && column < 8)
          guard !inFinder, row != 6, column != 6 else { continue }
          let value = (row * 7 + column * 13 + row * column * 3) % 11
          set(row, column, value < 5)
        }
      }
      return PairingQr(
        matrix: QrMatrix(width: UInt32(width), modules: Data(modules)),
        remainingSeconds: remainingSeconds
      )
    }
  }

  final class UIFixturePairingOperationHandle: PairingOperationHandle {
    let fixture: UIFixtureConfiguration

    init(fixture: UIFixtureConfiguration) {
      self.fixture = fixture
    }

    func progress() -> PairingProgress {
      fixture.progress ?? .preparing
    }

    func qr() -> PairingQr? {
      fixture.qr
    }

    func addingSender() -> Bool {
      fixture.mode == .addSender
    }

    func recoveringReceiver() -> Bool {
      fixture.mode == .recoverReceiver
    }

    func enrollmentActive() -> Bool {
      fixture.mode == .enrollment
    }

    func deliveryStatus() -> DeliveryStatus {
      fixture.route == .welcome ? .unregistered : .ready
    }

    func cancel() {}
  }

  final class UIFixtureReceiverRegistrationHandle: ReceiverRegistrationHandle {
    let fixture: UIFixtureConfiguration

    init(fixture: UIFixtureConfiguration) {
      self.fixture = fixture
    }

    func snapshot() -> RegistrationSnapshot {
      if fixture.route == .welcome {
        return RegistrationSnapshot(status: .unregistered, pairings: [])
      }
      return RegistrationSnapshot(
        status: .registered,
        pairings: [
          SenderDevice(pairingId: "pixel-9-pro", name: "Pixel 9 Pro", needsRepair: false),
          SenderDevice(pairingId: "backup", name: "备用机", needsRepair: false),
        ]
      )
    }

    func renameSender(pairingId: String, name: String) throws -> String {
      if let error = fixture.nameError { throw error }
      return name
    }

    func deleteUnreadablePairing(pairingId: String) throws {}
    func senderLabel(pairingId: String) throws -> String? { nil }
    func pairingAction() -> PairingStart? { nil }
    func pairingUnavailable(
      delivery: DeliveryStatus, adding: Bool, progress: PairingProgress
    ) -> Bool { false }
    func reconciled() -> Bool { true }
  }

  final class UIFixtureReceiverCoreClient: ReceiverCoreClient {
    private let fixture: UIFixtureConfiguration
    private let operation: UIFixturePairingOperationHandle
    private let registration: UIFixtureReceiverRegistrationHandle
    private let handlerLock = OSAllocatedUnfairLock<
      (@MainActor @Sendable (ReceiverCoreEvent) -> Void)?
    >(initialState: nil)

    var eventHandler: (@MainActor @Sendable (ReceiverCoreEvent) -> Void)? {
      get { handlerLock.withLock { $0 } }
      set { handlerLock.withLock { $0 = newValue } }
    }

    init(fixture: UIFixtureConfiguration) {
      self.fixture = fixture
      operation = UIFixturePairingOperationHandle(fixture: fixture)
      registration = UIFixtureReceiverRegistrationHandle(fixture: fixture)
    }

    func snapshot() -> Snapshot {
      Snapshot(delivery: fixture.route == .welcome ? .unregistered : .ready, pairing: nil)
    }

    func submit(command: ReceiverCoreCommand) throws {}
    func startReceiver() throws -> ReceptionStart {
      ReceptionStart(
        startup: fixture.route == .welcome ? .unregistered : .registered, operation: nil)
    }

    func startPairing(start: PairingStart) throws -> any PairingOperationHandle { operation }
    func refreshPairing(
      previous: any PairingOperationHandle
    ) throws -> (any PairingOperationHandle)? { operation }
    func pairingOperation() -> (any PairingOperationHandle)? { nil }
    func receiverRegistration() -> any ReceiverRegistrationHandle { registration }
    func latestOtp() -> (any LatestOtpHandle)? { nil }
    func popupUndisplayable(order: UInt64) throws {}
    func settings() -> CoreSettingsSnapshot {
      CoreSettingsSnapshot(enabled: false, source: .builtIn, custom: nil)
    }
    func setExtractionEnabled(enabled: Bool) throws {}
    func setModelSource(source: ModelSource) throws {}
    func saveCustomModel(
      baseUrl: String, modelName: String, effort: String, newKey: String?
    ) throws {}
    func revealCustomKey(baseUrl: String) throws -> String { "" }
    func customModelValidBaseUrl(_ value: String) -> Bool { true }
    func customModelSameOrigin(left: String, right: String) -> Bool { true }
    func customModelCanReuseKey(model: CustomModel, address: String) -> Bool { false }
    func customModelIsConfigured(model: CustomModel) -> Bool { true }
    func stop() {}
  }
#endif
