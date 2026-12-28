import Foundation
import Testing

@testable import PinGlide

@Suite("Pairing presentation primitives")
@MainActor
struct PairingPresentationTests {
  @Test("Countdown caps at five minutes and formats tabular MM:SS")
  func countdownCapAndFormat() {
    let start = Date(timeIntervalSinceReferenceDate: 500)
    let capped = PairingCountdown(seconds: 320, startedAt: start)
    #expect(capped.totalSeconds == 300)
    #expect(capped.formatted(at: start) == "05:00")
    #expect(capped.formatted(at: start.addingTimeInterval(2.9)) == "04:58")
    #expect(capped.formatted(at: start.addingTimeInterval(299)) == "00:01")
    #expect(capped.formatted(at: start.addingTimeInterval(400)) == "00:00")
    #expect(capped.remaining(at: start.addingTimeInterval(-5)) == 300)
  }

  @Test("QrMatrixLayout maps row-major dark modules into a centered quiet-zone grid")
  func qrMatrixLayout() throws {
    var modules = [UInt8](repeating: 0, count: 25)
    for index in [0, 1, 2, 7, 24] { modules[index] = 1 }
    let matrix = QrMatrix(width: 5, modules: Data(modules))
    let layout = try #require(QrMatrixLayout(matrix: matrix))
    #expect(layout.width == 5)
    #expect(
      layout.darkModules == [
        QrGridPoint(row: 0, column: 0),
        QrGridPoint(row: 0, column: 1),
        QrGridPoint(row: 0, column: 2),
        QrGridPoint(row: 1, column: 2),
        QrGridPoint(row: 4, column: 4),
      ])

    let grid = QrMatrixLayout.moduleGridRect(in: CGRect(x: 0, y: 0, width: 160, height: 160))
    #expect(abs(grid.minX - 12) < 0.001)
    #expect(abs(grid.minY - 12) < 0.001)
    #expect(abs(grid.width - 136) < 0.001)
    #expect(abs(grid.height - 136) < 0.001)
    let rect = layout.moduleRect(row: 1, column: 2, in: CGRect(x: 0, y: 0, width: 160, height: 160))
    #expect(abs(rect.minX - (12 + 2 * 27.2)) < 0.001)
    #expect(abs(rect.minY - (12 + 27.2)) < 0.001)
    #expect(layout.darkRects(in: CGRect(x: 0, y: 0, width: 160, height: 160)).count == 5)
  }

  @Test("QrMatrixLayout rejects malformed matrices")
  func qrMatrixLayoutValidation() {
    #expect(QrMatrixLayout(matrix: QrMatrix(width: 0, modules: Data())) == nil)
    #expect(QrMatrixLayout(matrix: QrMatrix(width: 3, modules: Data([1, 0, 1]))) == nil)
    #expect(QrMatrixLayout(matrix: QrMatrix(width: 513, modules: Data())) == nil)
    #expect(
      QrMatrixLayout(matrix: QrMatrix(width: 1, modules: Data([0])))?.darkModules.isEmpty == true)
  }

  @Test("QR loading skeleton pulses in staggered 1.5s cycles and stays static under Reduce Motion")
  func skeletonTiming() {
    #expect(QRLoadingSkeletonTiming.opacity(elapsed: 0.4, delay: 0, reduceMotion: true) == 1)
    #expect(QRLoadingSkeletonTiming.opacity(elapsed: 0.1, delay: 0.25, reduceMotion: false) == 0.25)
    #expect(
      abs(QRLoadingSkeletonTiming.opacity(elapsed: 0, delay: 0, reduceMotion: false) - 0.25) < 0.02)
    #expect(
      abs(QRLoadingSkeletonTiming.opacity(elapsed: 0.75, delay: 0, reduceMotion: false) - 1) < 0.02)
    #expect(
      abs(QRLoadingSkeletonTiming.opacity(elapsed: 1.5, delay: 0, reduceMotion: false) - 0.25)
        < 0.02)
  }

  @Test("Welcome illustration loops every 6.4 seconds and freezes on the settled frame")
  func welcomeTiming() {
    let settled = WelcomeIllustrationTiming.frame(phase: 0.02, settled: true)
    #expect(settled.phoneOpacity == 1)
    #expect(settled.notificationOpacity == 1)
    #expect(settled.flightOpacity == 0)

    let early = WelcomeIllustrationTiming.frame(phase: 0.02, settled: false)
    #expect(early.phoneOpacity == 0)
    #expect(early.notificationOpacity == 0)
    #expect(early.flightOpacity == 0)

    let glide = WelcomeIllustrationTiming.frame(phase: 0.25, settled: false)
    #expect(glide.phoneOpacity == 1)
    #expect(glide.notificationOpacity == 0)
    #expect(glide.flightOpacity == 1)
    #expect(glide.flightPoint.x > 150 && glide.flightPoint.x < 220)
    #expect(glide.flightPoint.y < 60)

    let arrived = WelcomeIllustrationTiming.frame(phase: 0.6, settled: false)
    #expect(arrived.phoneOpacity == 1)
    #expect(arrived.notificationOpacity == 1)
    #expect(arrived.notificationScale == 1)
    #expect(arrived.flightOpacity == 0)

    let start = Date(timeIntervalSinceReferenceDate: 0)
    #expect(WelcomeIllustrationTiming.phase(at: start) == 0)
    #expect(abs(WelcomeIllustrationTiming.phase(at: start.addingTimeInterval(6.4)) - 0) < 0.0001)
    #expect(abs(WelcomeIllustrationTiming.phase(at: start.addingTimeInterval(1.6)) - 0.25) < 0.0001)
  }

  @Test("Welcome parabola moves from the phone to the MacBook notification card")
  func welcomeParabola() {
    let start = WelcomeIllustrationTiming.bezierPoint(distance: 0)
    let end = WelcomeIllustrationTiming.bezierPoint(distance: 1)
    let apex = WelcomeIllustrationTiming.bezierPoint(distance: 0.5)
    #expect(start == CGPoint(x: 88, y: 106))
    #expect(end == CGPoint(x: 302, y: 98))
    #expect(apex.y > 40 && apex.y < 60)
  }

  @Test("Recovery waiting and recoverable problem states show the header escape hatch")
  func recoveryEscapeHatchPlacement() throws {
    let harness = makeTestFlow(route: .recoverReceiver)
    let client = harness.client
    let flow = harness.flow
    let handle = try startVisiblePairing(.recoverReceiver, client: client, flow: flow)
    handle.progressValue = .waiting(seconds: 100)
    handle.qrValue = makeTestQR(remainingSeconds: 100)
    client.emit(.refresh)
    #expect(flow.showsHeaderEscapeHatch)

    for outcome in [
      PairingOutcome.createFailed, .expired, .canceled, .failed, .enrollmentUnavailable,
    ] {
      handle.progressValue = .finished(outcome)
      client.emit(.refresh)
      #expect(flow.showsHeaderEscapeHatch)
    }
    handle.progressValue = .finished(.recoveryUnavailable)
    client.emit(.refresh)
    #expect(flow.showsHeaderEscapeHatch == false)
  }

  @Test("Outcome normalization maps non-screen outcomes and modes map to titles and routes")
  func mappingHelpers() {
    #expect(PairingOutcome.superseded.normalizedProblemOutcome == .canceled)
    #expect(PairingOutcome.keyConfirmed(.expired).normalizedProblemOutcome == .expired)
    #expect(PairingOutcome.keyConfirmed(.canceled).normalizedProblemOutcome == .canceled)
    #expect(PairingOutcome.keyConfirmed(.completed).normalizedProblemOutcome == .failed)
    #expect(
      PairingOutcome.keyConfirmed(.expired).problemPresentation.localizationKey
        == "pairing.problem.expired")
    #expect(
      PairingOutcome.superseded.problemPresentation.localizationKey
        == "pairing.problem.canceled")

    #expect(PairingSlotMode.enrollment.titleKey == "pairing.title")
    #expect(PairingSlotMode.addSender.titleKey == "pairing.add_device_title")
    #expect(PairingSlotMode.recoverReceiver.titleKey == "pairing.recover_title")
    #expect(PairingSlotMode.enrollment.route == .pairing)
    #expect(PairingSlotMode.addSender.route == .addSender)
    #expect(PairingSlotMode.recoverReceiver.route == .recoverReceiver)
    #expect(PairingSlotMode.addSender.showsBackButton)
    #expect(PairingSlotMode.recoverReceiver.showsBackButton)
    #expect(!PairingSlotMode.enrollment.showsBackButton)
  }
}
