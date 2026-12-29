import CryptoKit
import Foundation
import Testing
@testable import PSKit

@Test func ecdhHandshakeRoundTrip() throws {
    let local = try PSECDH()
    let remote = try PSECDH()
    let handshakeKey = Data((0..<32).map { UInt8($0) })

    let localPub = local.localPublicKey()
    #expect(localPub.count == PSECDH.publicKeySize)
    #expect(localPub.first == 0x04)
    #expect(local.signature(handshakeKey: handshakeKey).count == PSECDH.signatureSize)

    let remotePub = remote.localPublicKey()
    let remoteSig = remote.signature(handshakeKey: handshakeKey)

    let localSecret = try local.deriveSecret(
        remotePublicKey: remotePub,
        remoteSignature: remoteSig,
        handshakeKey: handshakeKey
    )
    let remoteSecret = try remote.deriveSecret(
        remotePublicKey: localPub,
        remoteSignature: local.signature(handshakeKey: handshakeKey),
        handshakeKey: handshakeKey
    )

    // HMAC-SHA256 over the local public key must match the signature we publish.
    let expected = Data(HMAC<CryptoKit.SHA256>.authenticationCode(for: localPub, using: SymmetricKey(data: handshakeKey)))
    #expect(local.signature(handshakeKey: handshakeKey) == expected)
    #expect(localSecret == remoteSecret)
    #expect(localSecret.count == PSECDH.secretSize)
}

@Test func ecdhRejectsTamperedSignature() throws {
    let local = try PSECDH()
    let remote = try PSECDH()
    let handshakeKey = Data(repeating: 0xAB, count: 32)
    var sig = remote.signature(handshakeKey: handshakeKey)
    sig[0] ^= 0xFF

    #expect(throws: PSStreamError.self) {
        _ = try local.deriveSecret(
            remotePublicKey: remote.localPublicKey(),
            remoteSignature: sig,
            handshakeKey: handshakeKey
        )
    }
}
