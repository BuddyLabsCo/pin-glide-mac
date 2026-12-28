import AppKit
import Foundation
import Testing

@testable import PinGlide

@MainActor
private final class RecordingClipboard: ClipboardPasteboard {
  var items: [NSPasteboardItem] = []
  var writeCalls = 0
  var result = true

  func write(item: NSPasteboardItem) -> Bool {
    writeCalls += 1
    items.append(item)
    return result
  }
}

@Suite("OtpClipboardWriter")
@MainActor
struct OtpClipboardWriterTests {
  private struct Harness {
    let writer: OtpClipboardWriter
    let session: SessionStateProvider
    let clipboard: RecordingClipboard
  }

  private func makeWriter(epoch: UInt64? = 3) -> Harness {
    let session = SessionStateProvider()
    if let epoch {
      session.updateUnlocked(epoch)
    }
    let clipboard = RecordingClipboard()
    let writer = OtpClipboardWriter(sessionState: session, pasteboard: clipboard)
    return Harness(writer: writer, session: session, clipboard: clipboard)
  }

  @Test("writes one NSPasteboardItem with string and both privacy marker types")
  func writesPrivacyMarkedItem() throws {
    let harness = makeWriter(epoch: 3)
    let writer = harness.writer
    let clipboard = harness.clipboard
    let otp = FakeLatestOtpHandle(code: "482913")

    #expect(writer.copyIfCurrent(otp: otp, expectedEpoch: 3))
    #expect(clipboard.writeCalls == 1)
    #expect(clipboard.items.count == 1)
    let item = try #require(clipboard.items.first)
    #expect(item.string(forType: .string) == "482913")
    #expect(item.types.contains(.string))
    #expect(item.types.contains(OtpClipboardWriter.transientType))
    #expect(item.types.contains(OtpClipboardWriter.concealedType))
    #expect(item.data(forType: OtpClipboardWriter.transientType) != nil)
    #expect(item.data(forType: OtpClipboardWriter.concealedType) != nil)
  }

  @Test("rejects locked, mismatched epoch, stale, empty, and failed writes")
  func guardsLatestOtpCopy() throws {
    let harness = makeWriter(epoch: 3)
    let writer = harness.writer
    let session = harness.session
    let clipboard = harness.clipboard
    let otp = FakeLatestOtpHandle(code: "482913")

    #expect(!writer.copyIfCurrent(otp: otp, expectedEpoch: 4))
    session.updateLocked()
    #expect(!writer.copyIfCurrent(otp: otp, expectedEpoch: 3))

    session.updateUnlocked(3)
    otp.isCurrentValue = false
    #expect(!writer.copyIfCurrent(otp: otp, expectedEpoch: 3))

    otp.isCurrentValue = true
    otp.codeValue = ""
    #expect(!writer.copyIfCurrent(otp: otp, expectedEpoch: 3))
    #expect(clipboard.writeCalls == 0)

    otp.codeValue = "482913"
    clipboard.result = false
    #expect(!writer.copyIfCurrent(otp: otp, expectedEpoch: 3))
    #expect(clipboard.writeCalls == 1)
    #expect(otp.isCurrent())
  }

  @Test("writes the full original code from a paired live popup source")
  func copiesPairedPopupCode() throws {
    let harness = makeWriter(epoch: 6)
    let writer = harness.writer
    let session = harness.session
    let clipboard = harness.clipboard
    let source = FakePopupSourceHandle(isActive: true, isPaired: true)
    let longCode = String(repeating: "9137", count: 30)

    #expect(writer.copyIfPaired(code: longCode, source: source, expectedEpoch: 6))
    #expect(clipboard.items.count == 1)
    #expect(clipboard.items.first?.string(forType: .string) == longCode)

    #expect(!writer.copyIfPaired(code: "123", source: source, expectedEpoch: 7))

    source.isPairedValue = false
    #expect(!writer.copyIfPaired(code: "123", source: source, expectedEpoch: 6))

    source.isPairedValue = true
    source.isActiveValue = false
    #expect(!writer.copyIfPaired(code: "123", source: source, expectedEpoch: 6))

    source.isActiveValue = true
    source.closedValue = .dismissed
    #expect(!writer.copyIfPaired(code: "123", source: source, expectedEpoch: 6))

    session.updateLocked()
    #expect(!writer.copyIfPaired(code: "123", source: source, expectedEpoch: 6))
    #expect(clipboard.writeCalls == 1)
  }

  @Test("copyIfValid consults the external validity predicate and current epoch")
  func validPredicate() {
    let harness = makeWriter(epoch: 1)
    let writer = harness.writer
    let clipboard = harness.clipboard
    var valid = false
    #expect(!writer.copyIfValid(code: "111111", expectedEpoch: 1) { valid })
    #expect(clipboard.writeCalls == 0)

    valid = true
    #expect(writer.copyIfValid(code: "111111", expectedEpoch: 1) { valid })
    #expect(clipboard.writeCalls == 1)
    #expect(clipboard.items.first?.string(forType: .string) == "111111")
  }
}
