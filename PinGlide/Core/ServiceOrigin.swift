import Foundation
import ReceiverCoreFFI

public enum ServiceOrigin {
  public static let infoPlistKey = "PinGlideServiceURL"

  public static func normalized(_ value: String) throws -> String {
    try Service(origin: value).origin()
  }

  public static func isValid(_ value: String) -> Bool {
    (try? normalized(value)) != nil
  }

  /// Resolves the baked-in Service origin exclusively from the supplied Info.plist dictionary.
  public static func configuredOrigin(infoDictionary: [String: Any]?) -> String? {
    guard let raw = infoDictionary?[infoPlistKey] as? String else { return nil }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }

  public static func configuredOriginFromBundle(_ bundle: Bundle = .main) -> String? {
    configuredOrigin(infoDictionary: bundle.infoDictionary)
  }

  public static func makeService(origin: String?) throws -> Service? {
    guard let origin, !origin.isEmpty else { return nil }
    do {
      return try Service(origin: origin)
    } catch let error as ReceiverCoreFFI.CreateError {
      throw CoreErrorMapping.map(error)
    }
  }
}
