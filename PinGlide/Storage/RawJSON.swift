import Foundation

enum RawJSONValue: Equatable {
  case object([String: RawJSONValue])
  case array([RawJSONValue])
  case string(String)
  case number(String)
  case bool(Bool)
  case null
}

enum RawJSONError: Error, Equatable {
  case invalidUTF8
  case unexpectedEnd
  case unexpectedCharacter
  case invalidNumber
  case invalidEscape
  case trailingContent
  case nestingTooDeep
}

struct RawJSONParser {
  private static let maximumDepth = 64

  private let bytes: [UInt8]
  private var index = 0

  static func parse(_ data: Data) throws -> RawJSONValue {
    var parser = RawJSONParser(bytes: Array(data))
    let value = try parser.parseValue(depth: 0)
    parser.skipWhitespace()
    guard parser.index == parser.bytes.count else { throw RawJSONError.trailingContent }
    return value
  }

  private init(bytes: [UInt8]) {
    self.bytes = bytes
  }

  private mutating func parseValue(depth: Int) throws -> RawJSONValue {
    guard depth < Self.maximumDepth else { throw RawJSONError.nestingTooDeep }
    skipWhitespace()
    guard index < bytes.count else { throw RawJSONError.unexpectedEnd }
    switch bytes[index] {
    case UInt8(ascii: "{"): return try parseObject(depth: depth)
    case UInt8(ascii: "["): return try parseArray(depth: depth)
    case UInt8(ascii: "\""): return .string(try parseString())
    case UInt8(ascii: "t"):
      try parseLiteral("true")
      return .bool(true)
    case UInt8(ascii: "f"):
      try parseLiteral("false")
      return .bool(false)
    case UInt8(ascii: "n"):
      try parseLiteral("null")
      return .null
    default: return .number(try parseNumber())
    }
  }

  private mutating func parseObject(depth: Int) throws -> RawJSONValue {
    index += 1
    var result: [String: RawJSONValue] = [:]
    skipWhitespace()
    if consume(UInt8(ascii: "}")) { return .object(result) }
    while true {
      skipWhitespace()
      guard index < bytes.count, bytes[index] == UInt8(ascii: "\"") else {
        throw RawJSONError.unexpectedCharacter
      }
      let key = try parseString()
      skipWhitespace()
      guard consume(UInt8(ascii: ":")) else { throw RawJSONError.unexpectedCharacter }
      let value = try parseValue(depth: depth + 1)
      result[key] = value
      skipWhitespace()
      if consume(UInt8(ascii: ",")) { continue }
      guard consume(UInt8(ascii: "}")) else { throw RawJSONError.unexpectedCharacter }
      return .object(result)
    }
  }

  private mutating func parseArray(depth: Int) throws -> RawJSONValue {
    index += 1
    var result: [RawJSONValue] = []
    skipWhitespace()
    if consume(UInt8(ascii: "]")) { return .array(result) }
    while true {
      result.append(try parseValue(depth: depth + 1))
      skipWhitespace()
      if consume(UInt8(ascii: ",")) { continue }
      guard consume(UInt8(ascii: "]")) else { throw RawJSONError.unexpectedCharacter }
      return .array(result)
    }
  }

  private mutating func parseString() throws -> String {
    index += 1
    var buffer = Data()
    while index < bytes.count {
      let byte = bytes[index]
      if byte == UInt8(ascii: "\"") {
        index += 1
        guard let text = String(data: buffer, encoding: .utf8) else {
          throw RawJSONError.invalidUTF8
        }
        return text
      }
      if byte == UInt8(ascii: "\\") {
        index += 1
        try appendEscape(into: &buffer)
        continue
      }
      if byte < 0x20 { throw RawJSONError.unexpectedCharacter }
      buffer.append(byte)
      index += 1
    }
    throw RawJSONError.unexpectedEnd
  }

  private mutating func appendEscape(into buffer: inout Data) throws {
    guard index < bytes.count else { throw RawJSONError.unexpectedEnd }
    let escape = bytes[index]
    index += 1
    let mapped: UInt8?
    switch escape {
    case UInt8(ascii: "\""): mapped = UInt8(ascii: "\"")
    case UInt8(ascii: "\\"): mapped = UInt8(ascii: "\\")
    case UInt8(ascii: "/"): mapped = UInt8(ascii: "/")
    case UInt8(ascii: "b"): mapped = 0x08
    case UInt8(ascii: "f"): mapped = 0x0C
    case UInt8(ascii: "n"): mapped = 0x0A
    case UInt8(ascii: "r"): mapped = 0x0D
    case UInt8(ascii: "t"): mapped = 0x09
    case UInt8(ascii: "u"):
      let scalar = try parseUnicodeEscape()
      buffer.append(contentsOf: Array(String(scalar).utf8))
      return
    default:
      throw RawJSONError.invalidEscape
    }
    guard let mapped else { throw RawJSONError.invalidEscape }
    buffer.append(mapped)
  }

  private mutating func parseUnicodeEscape() throws -> UnicodeScalar {
    let first = try parseHexSequence()
    if (0xD800...0xDBFF).contains(first) {
      guard index + 1 < bytes.count, bytes[index] == UInt8(ascii: "\\"),
        bytes[index + 1] == UInt8(ascii: "u")
      else {
        throw RawJSONError.invalidEscape
      }
      index += 2
      let second = try parseHexSequence()
      guard (0xDC00...0xDFFF).contains(second) else { throw RawJSONError.invalidEscape }
      let value = 0x10000 + ((UInt32(first) - 0xD800) << 10) + (UInt32(second) - 0xDC00)
      guard let scalar = UnicodeScalar(value) else { throw RawJSONError.invalidEscape }
      return scalar
    }
    guard let scalar = UnicodeScalar(UInt32(first)) else { throw RawJSONError.invalidEscape }
    return scalar
  }

  private mutating func parseHexSequence() throws -> UInt16 {
    guard index + 4 <= bytes.count else { throw RawJSONError.invalidEscape }
    var value: UInt16 = 0
    for _ in 0..<4 {
      let byte = bytes[index]
      index += 1
      let digit: UInt16
      switch byte {
      case UInt8(ascii: "0")...UInt8(ascii: "9"): digit = UInt16(byte - UInt8(ascii: "0"))
      case UInt8(ascii: "a")...UInt8(ascii: "f"):
        digit = UInt16(byte - UInt8(ascii: "a")) + 10
      case UInt8(ascii: "A")...UInt8(ascii: "F"):
        digit = UInt16(byte - UInt8(ascii: "A")) + 10
      default: throw RawJSONError.invalidEscape
      }
      value = value * 16 + digit
    }
    return value
  }

  private mutating func parseNumber() throws -> String {
    let start = index
    if index < bytes.count, bytes[index] == UInt8(ascii: "-") { index += 1 }
    try parseIntegerDigits()
    try parseFractionDigits()
    try parseExponentDigits()
    guard let text = String(bytes: bytes[start..<index], encoding: .utf8) else {
      throw RawJSONError.invalidNumber
    }
    return text
  }

  private mutating func parseIntegerDigits() throws {
    guard index < bytes.count else { throw RawJSONError.invalidNumber }
    if bytes[index] == UInt8(ascii: "0") {
      index += 1
      return
    }
    guard (UInt8(ascii: "1")...UInt8(ascii: "9")).contains(bytes[index]) else {
      throw RawJSONError.invalidNumber
    }
    skipDigits()
  }

  private mutating func parseFractionDigits() throws {
    guard index < bytes.count, bytes[index] == UInt8(ascii: ".") else { return }
    index += 1
    guard index < bytes.count, isDigit(bytes[index]) else {
      throw RawJSONError.invalidNumber
    }
    skipDigits()
  }

  private mutating func parseExponentDigits() throws {
    guard index < bytes.count,
      bytes[index] == UInt8(ascii: "e") || bytes[index] == UInt8(ascii: "E")
    else { return }
    index += 1
    let hasSign =
      index < bytes.count
      && (bytes[index] == UInt8(ascii: "+") || bytes[index] == UInt8(ascii: "-"))
    if hasSign { index += 1 }
    guard index < bytes.count, isDigit(bytes[index]) else {
      throw RawJSONError.invalidNumber
    }
    skipDigits()
  }

  private mutating func skipDigits() {
    while index < bytes.count, isDigit(bytes[index]) { index += 1 }
  }

  private mutating func parseLiteral(_ literal: String) throws {
    let bytesOfLiteral = Array(literal.utf8)
    guard index + bytesOfLiteral.count <= bytes.count,
      Array(bytes[index..<(index + bytesOfLiteral.count)]) == bytesOfLiteral
    else {
      throw RawJSONError.unexpectedCharacter
    }
    index += bytesOfLiteral.count
  }

  private mutating func skipWhitespace() {
    while index < bytes.count {
      switch bytes[index] {
      case 0x20, 0x09, 0x0A, 0x0D: index += 1
      default: return
      }
    }
  }

  private mutating func consume(_ byte: UInt8) -> Bool {
    guard index < bytes.count, bytes[index] == byte else { return false }
    index += 1
    return true
  }

  private func isDigit(_ byte: UInt8) -> Bool {
    (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
  }
}
