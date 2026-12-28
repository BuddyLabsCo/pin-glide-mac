import Foundation

public struct ValidationError: Equatable, Hashable, Sendable {
  public let location: String?
  public let message: String

  public init(location: String?, message: String) {
    self.location = location
    self.message = message
  }
}

public enum CoreError: Error, Equatable, Hashable, LocalizedError, Sendable {
  case stopped(message: String)
  case invalidInput(message: String)
  case invalidData(message: String)
  case wouldBlock(message: String)
  case notFound(message: String)
  case io(message: String)

  public var errorDescription: String? {
    switch self {
    case .stopped(let message): return "core is stopped: \(message)"
    case .invalidInput(let message): return "invalid input: \(message)"
    case .invalidData(let message): return "invalid data: \(message)"
    case .wouldBlock(let message): return "operation would block: \(message)"
    case .notFound(let message): return "not found: \(message)"
    case .io(let message): return "I/O error: \(message)"
    }
  }
}

public enum CreateError: Error, Equatable, Hashable, LocalizedError, Sendable {
  case invalidOrigin
  case transport(connect: Bool)
  case invalidResponse
  case http(status: UInt16)
  case business(
    status: UInt16, code: String, requestId: String, detail: String,
    errors: [ValidationError]?)

  public var errorDescription: String? {
    switch self {
    case .invalidOrigin: return "expected a valid HTTPS Service origin"
    case .transport(let connect): return "Service transport failed (connect: \(connect))"
    case .invalidResponse: return "invalid response to pairing session creation"
    case .http(let status): return "Service returned HTTP \(status)"
    case .business(let status, let code, let requestId, _, _):
      return "Service returned HTTP \(status) (\(code), request \(requestId))"
    }
  }
}

public enum SenderNameError: Error, Equatable, Hashable, LocalizedError, Sendable {
  case empty
  case tooLong
  case invalidCharacter
  case duplicate
  case storage

  public var errorDescription: String? {
    switch self {
    case .empty: return "sender name cannot be empty"
    case .tooLong: return "sender name exceeds 40 characters"
    case .invalidCharacter: return "sender name contains an invalid character"
    case .duplicate: return "sender name is already used by another Pairing"
    case .storage: return "sender name storage operation failed"
    }
  }
}
