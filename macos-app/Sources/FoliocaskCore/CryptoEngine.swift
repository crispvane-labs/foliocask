import Foundation
import CryptoKit
import CommonCrypto
import Security

public enum ExpiryPreset: String, Codable, CaseIterable, Sendable {
    case oneHour = "1h"
    case oneDay = "24h"
    case sevenDays = "7d"
    case thirtyDays = "30d"
    case custom = "custom"
    case never = "never"

    public var label: String {
        switch self {
        case .oneHour: return "1 hour"
        case .oneDay: return "24 hours"
        case .sevenDays: return "7 days"
        case .thirtyDays: return "30 days"
        case .custom: return "Custom date/time"
        case .never: return "Never expire"
        }
    }
}

public struct EncryptedEnvelope: Codable, Equatable, Sendable {
    public let alg: String
    public let kdf: String
    public let iterations: Int
    public let salt: String
    public let iv: String
    public let ciphertext: String
}

public enum CryptoEngineError: LocalizedError {
    case shortPassphrase
    case randomGenerationFailed
    case keyDerivationFailed
    case invalidEnvelope
    case invalidCustomExpiry

    public var errorDescription: String? {
        switch self {
        case .shortPassphrase: return "Passphrase must be at least 8 characters."
        case .randomGenerationFailed: return "Secure random generation failed."
        case .keyDerivationFailed: return "PBKDF2 key derivation failed."
        case .invalidEnvelope: return "Unsupported or corrupted encrypted envelope."
        case .invalidCustomExpiry: return "Custom expiry date must be in the future."
        }
    }
}

public enum CryptoEngine {
    private static let base62 = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")
    private static let pbkdf2Iterations = 310_000
    /// Bounds for envelopes read from outside: too few is weak, too many is a denial of service.
    private static let acceptedIterations = 100_000...2_000_000

    public static func sha256Hex(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func randomBytes(count: Int) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        guard status == errSecSuccess else { throw CryptoEngineError.randomGenerationFailed }
        return Data(bytes)
    }

    public static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func dataFromBase64URL(_ str: String) -> Data? {
        var s = str.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let rem = s.count % 4
        if rem > 0 { s += String(repeating: "=", count: 4 - rem) }
        return Data(base64Encoded: s)
    }

    public static func generatePublicID(length: Int = 12) -> String {
        // randomElement() draws from the system CSPRNG without modulo bias.
        String((0..<length).map { _ in base62.randomElement()! })
    }

    /// 256-bit cryptographically random URL-safe capability token (43 chars).
    public static func generatePrivateToken() -> String {
        let bytes = (try? randomBytes(count: 32)) ?? Data((0..<32).map { _ in UInt8.random(in: 0...255) })
        return base64URL(bytes)
    }

    private static func deriveKey(passphrase: String, salt: Data, iterations: Int) throws -> SymmetricKey {
        let passData = Data(passphrase.utf8)
        var derived = [UInt8](repeating: 0, count: 32)
        let status = passData.withUnsafeBytes { passPtr in
            salt.withUnsafeBytes { saltPtr in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    passPtr.baseAddress?.assumingMemoryBound(to: Int8.self),
                    passData.count,
                    saltPtr.baseAddress?.assumingMemoryBound(to: UInt8.self),
                    salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    UInt32(iterations),
                    &derived,
                    derived.count
                )
            }
        }
        guard status == kCCSuccess else { throw CryptoEngineError.keyDerivationFailed }
        return SymmetricKey(data: Data(derived))
    }

    public static func encrypt(plaintext: String, passphrase: String) throws -> EncryptedEnvelope {
        guard passphrase.count >= 8 else { throw CryptoEngineError.shortPassphrase }
        let salt = try randomBytes(count: 16)
        let iv = try randomBytes(count: 12)
        let key = try deriveKey(passphrase: passphrase, salt: salt, iterations: pbkdf2Iterations)
        let nonce = try AES.GCM.Nonce(data: iv)
        let sealed = try AES.GCM.seal(Data(plaintext.utf8), using: key, nonce: nonce)
        let combined = sealed.ciphertext + sealed.tag

        return EncryptedEnvelope(
            alg: "AES-256-GCM",
            kdf: "PBKDF2-SHA256",
            iterations: pbkdf2Iterations,
            salt: base64URL(salt),
            iv: base64URL(iv),
            ciphertext: base64URL(combined)
        )
    }

    public static func decrypt(envelope: EncryptedEnvelope, passphrase: String) throws -> String {
        guard envelope.alg == "AES-256-GCM",
              envelope.kdf == "PBKDF2-SHA256",
              acceptedIterations.contains(envelope.iterations),
              let salt = dataFromBase64URL(envelope.salt),
              let iv = dataFromBase64URL(envelope.iv),
              let combined = dataFromBase64URL(envelope.ciphertext),
              (16...64).contains(salt.count),
              iv.count == 12,
              combined.count >= 16 else {
            throw CryptoEngineError.invalidEnvelope
        }
        let key = try deriveKey(passphrase: passphrase, salt: salt, iterations: envelope.iterations)
        let nonce = try AES.GCM.Nonce(data: iv)
        let cipher = combined.prefix(combined.count - 16)
        let tag = combined.suffix(16)
        let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: cipher, tag: tag)
        let plainData = try AES.GCM.open(box, using: key)
        guard let str = String(data: plainData, encoding: .utf8) else {
            throw CryptoEngineError.invalidEnvelope
        }
        return str
    }

    public static func computeExpiryISO(preset: ExpiryPreset, customDate: Date? = nil, now: Date = Date()) throws -> String? {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime]
        switch preset {
        case .never: return nil
        case .oneHour: return fmt.string(from: now.addingTimeInterval(3600))
        case .oneDay: return fmt.string(from: now.addingTimeInterval(86_400))
        case .sevenDays: return fmt.string(from: now.addingTimeInterval(7 * 86_400))
        case .thirtyDays: return fmt.string(from: now.addingTimeInterval(30 * 86_400))
        case .custom:
            guard let customDate, customDate > now else { throw CryptoEngineError.invalidCustomExpiry }
            return fmt.string(from: customDate)
        }
    }
}
