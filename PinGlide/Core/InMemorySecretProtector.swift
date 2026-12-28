#if DEBUG
  import Foundation

  /// Reversible in-memory protector for automated tests and fakes.
  public final class InMemorySecretProtector: SecretProtector {
    public init() {}

    public func protect(plaintext: Data) throws -> Data {
      Data(plaintext.map { $0 ^ 0xA5 })
    }

    public func unprotect(ciphertext: Data) throws -> Data {
      Data(ciphertext.map { $0 ^ 0xA5 })
    }
  }
#endif
