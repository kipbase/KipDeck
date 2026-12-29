import CryptoKit
import Foundation
@preconcurrency import secp256k1

/// PlayStation Remote Play ECDH over secp256k1.
///
/// The local public key is sent uncompressed (65 bytes) inside the BANG payload
/// and signed with HMAC-SHA256 using the session handshake key. The shared
/// secret is the 32-byte x-coordinate produced by ECDH.
public struct PSECDH: @unchecked Sendable {
    public static let publicKeySize = 65
    public static let secretSize = 32
    public static let signatureSize = 32

    private let privateKey: secp256k1.KeyAgreement.PrivateKey

    public init() throws {
        self.privateKey = try secp256k1.KeyAgreement.PrivateKey(format: .uncompressed)
    }

    public func localPublicKey() -> Data {
        privateKey.publicKey.rawRepresentation
    }

    /// HMAC-SHA256(handshakeKey, localPublicKey).
    public func signature(handshakeKey: Data) -> Data {
        let key = SymmetricKey(data: handshakeKey)
        let mac = HMAC<CryptoKit.SHA256>.authenticationCode(for: localPublicKey(), using: key)
        return Data(mac)
    }

    /// Verifies the console signature and derives the 32-byte shared secret.
    public func deriveSecret(
        remotePublicKey: Data,
        remoteSignature: Data,
        handshakeKey: Data
    ) throws -> Data {
        guard remotePublicKey.count == Self.publicKeySize else {
            throw PSStreamError.protocolViolation("The console ECDH public key has an unexpected length.")
        }
        guard remoteSignature.count == Self.signatureSize else {
            throw PSStreamError.protocolViolation("The console ECDH signature has an unexpected length.")
        }
        let key = SymmetricKey(data: handshakeKey)
        guard HMAC<CryptoKit.SHA256>.isValidAuthenticationCode(remoteSignature, authenticating: remotePublicKey, using: key) else {
            throw PSStreamError.protocolViolation("The console ECDH signature is invalid.")
        }
        let remote: secp256k1.KeyAgreement.PublicKey
        do {
            remote = try secp256k1.KeyAgreement.PublicKey(rawRepresentation: remotePublicKey, format: .uncompressed)
        } catch {
            throw PSStreamError.protocolViolation("The console ECDH public key is invalid.")
        }
        do {
            // libsecp256k1 defaults to hashing the shared point with SHA-256.
            // PlayStation/Chiaki use the raw 32-byte x-coordinate from ECDH_compute_key,
            // so pass a custom hash function that copies x directly.
            let rawX: secp256k1.KeyAgreement.PrivateKey.HashFunctionType = { output, x, _, _ in
                guard let output, let x else { return 0 }
                memcpy(output, x, 32)
                return 1
            }
            let secret = try privateKey.sharedSecretFromKeyAgreement(with: remote, handler: rawX)
            let data = secret.withUnsafeBytes { Data($0) }
            guard data.count == Self.secretSize else {
                throw PSStreamError.protocolViolation("The derived ECDH secret has an unexpected length.")
            }
            return data
        } catch let error as PSStreamError {
            throw error
        } catch {
            throw PSStreamError.connectionFailed("PlayStation ECDH key agreement failed.")
        }
    }
}
