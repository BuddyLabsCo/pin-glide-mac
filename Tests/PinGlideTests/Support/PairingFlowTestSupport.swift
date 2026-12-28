import Foundation
import Testing

@testable import PinGlide

@MainActor
final class TestClock {
  var now: Date

  init(_ date: Date = Date(timeIntervalSinceReferenceDate: 1_000)) {
    now = date
  }

  func advance(_ seconds: TimeInterval) {
    now = now.addingTimeInterval(seconds)
  }
}

@MainActor
func makeTestLocalization(
  language: LocalizationController.ResolvedLanguage = .english
) -> LocalizationController {
  let preference: HostLanguage = language == .chinese ? .chinese : .english
  return LocalizationController(
    preference: preference,
    bundle: .main,
    notificationCenter: NotificationCenter(),
    preferredLanguages: { [language.localeIdentifier] }
  )
}

struct TestFlowHarness {
  let client: FakeReceiverCoreClient
  let localization: LocalizationController
  let flow: MainFlowModel
}

@MainActor
func makeTestFlow(
  language: LocalizationController.ResolvedLanguage = .english,
  route: MainRoute = .welcome,
  clock: TestClock = TestClock()
) -> TestFlowHarness {
  let client = FakeReceiverCoreClient()
  let localization = makeTestLocalization(language: language)
  let flow = MainFlowModel(
    client: client,
    localization: localization,
    initialRoute: route,
    now: { clock.now }
  )
  client.eventHandler = { [weak flow] event in
    flow?.handle(event)
  }
  return TestFlowHarness(client: client, localization: localization, flow: flow)
}

func makeTestQR(
  width: Int = 25,
  remainingSeconds: UInt64 = 298,
  darkIndices: [Int] = [0, 1, 2]
) -> PairingQr {
  var modules = [UInt8](repeating: 0, count: width * width)
  for index in darkIndices where index >= 0 && index < modules.count {
    modules[index] = 1
  }
  return PairingQr(
    matrix: QrMatrix(width: UInt32(width), modules: Data(modules)),
    remainingSeconds: remainingSeconds
  )
}

@MainActor
func startVisiblePairing(
  _ mode: PairingSlotMode,
  client: FakeReceiverCoreClient,
  flow: MainFlowModel
) throws -> FakePairingOperationHandle {
  flow.mainVisibilityDidChange(true)
  switch mode {
  case .enrollment:
    flow.startEnrollment()
  case .addSender:
    flow.startAddSender()
  case .recoverReceiver:
    flow.startRecoverReceiver()
  }
  return try #require(client.pairingOperationHandle)
}
