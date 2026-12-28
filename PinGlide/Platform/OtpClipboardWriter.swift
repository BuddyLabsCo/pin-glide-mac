import AppKit
import Foundation

@MainActor
public protocol ClipboardPasteboard: AnyObject {
  func write(item: NSPasteboardItem) -> Bool
}

@MainActor
public final class SystemClipboardPasteboard: ClipboardPasteboard {
  public init() {}

  public func write(item: NSPasteboardItem) -> Bool {
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    return pasteboard.writeObjects([item])
  }
}

/// Race-guarded OTP copy that writes exactly one privacy-marked `NSPasteboardItem`.
@MainActor
public final class OtpClipboardWriter {
  public static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
  public static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

  private let sessionState: any SessionEpochSource
  private let pasteboard: any ClipboardPasteboard

  public init(
    sessionState: any SessionEpochSource,
    pasteboard: any ClipboardPasteboard = SystemClipboardPasteboard()
  ) {
    self.sessionState = sessionState
    self.pasteboard = pasteboard
  }

  @discardableResult
  public func copyIfCurrent(
    otp: any LatestOtpHandle, expectedEpoch: UInt64
  ) -> Bool {
    guard sessionState.unlockedEpoch() == expectedEpoch, otp.isCurrent() else {
      return false
    }
    let code = otp.code()
    guard !code.isEmpty, sessionState.unlockedEpoch() == expectedEpoch else {
      return false
    }
    return write(code: code, expectedEpoch: expectedEpoch)
  }

  @discardableResult
  public func copyIfPaired(
    code: String, source: any PopupSourceHandle, expectedEpoch: UInt64
  ) -> Bool {
    guard sessionState.unlockedEpoch() == expectedEpoch, source.isPaired(),
      source.isActive(), source.closed() == nil
    else {
      return false
    }
    return write(code: code, expectedEpoch: expectedEpoch)
  }

  @discardableResult
  public func copyIfValid(
    code: String, expectedEpoch: UInt64, isValid: () -> Bool
  ) -> Bool {
    guard sessionState.unlockedEpoch() == expectedEpoch, isValid() else {
      return false
    }
    return write(code: code, expectedEpoch: expectedEpoch)
  }

  private func write(code: String, expectedEpoch: UInt64) -> Bool {
    guard !code.isEmpty, sessionState.unlockedEpoch() == expectedEpoch else {
      return false
    }
    let item = NSPasteboardItem()
    item.setString(code, forType: .string)
    item.setData(Data(), forType: Self.transientType)
    item.setData(Data(), forType: Self.concealedType)
    return pasteboard.write(item: item)
  }
}
