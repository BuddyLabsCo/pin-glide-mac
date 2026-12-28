import Darwin
import Foundation

struct POSIXWriteFailure: Error {
  let code: Int32
}

enum POSIXFileWriter {
  static func writeAll(_ data: Data, to descriptor: Int32) throws {
    try data.withUnsafeBytes { raw in
      guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
      var offset = 0
      while offset < raw.count {
        let written = Darwin.write(descriptor, base + offset, raw.count - offset)
        if written < 0 {
          if errno == EINTR { continue }
          throw POSIXWriteFailure(code: errno)
        }
        offset += written
      }
    }
  }
}
