import Foundation
import ReceiverCoreFFI

enum ServiceOrigin {
  static func normalized(_ value: String) throws -> String {
    try Service(origin: value).origin()
  }

  static func isValid(_ value: String) -> Bool {
    (try? normalized(value)) != nil
  }
}
