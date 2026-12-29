import CommonCrypto
import CryptoKit
import Foundation

/// RPCrypt session authentication used by PS5 Remote Play after `/rp/sess/init`.
struct PSAuthCrypt: Sendable {
    static let keySize = 16
    private static let hmacKey: [UInt8] = [
        0x46, 0x46, 0x87, 0xB3, 0x49, 0xCA, 0x8C, 0xE8,
        0x59, 0xC5, 0x27, 0x0F, 0x5D, 0x7A, 0x69, 0xD6
    ]

    /// PS5 protocol key rings (0x70 × 0x20 bytes each, stored as Base64 for compactness).
    private static let keysABase64 = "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"
    private static let keysBBase64 = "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"

    let ambassador: Data
    let bright: Data

    init(nonce: Data, hostKey: Data) throws {
        guard nonce.count == Self.keySize, hostKey.count == Self.keySize else {
            throw PSStreamError.protocolViolation("Invalid PS5 session nonce or host key length.")
        }
        guard let keysA = Data(base64Encoded: Self.keysABase64),
              let keysB = Data(base64Encoded: Self.keysBBase64) else {
            throw PSStreamError.protocolViolation("PS5 authentication key ring is corrupted.")
        }

        let nonceBytes = [UInt8](nonce)
        let morning = [UInt8](hostKey)
        let offsetA = Int(nonceBytes[0] >> 3) * 0x70
        let offsetB = Int(nonceBytes[7] >> 3) * 0x70
        var ambassador = [UInt8](repeating: 0, count: Self.keySize)
        var bright = [UInt8](repeating: 0, count: Self.keySize)
        for index in 0..<Self.keySize {
            let keyA = keysA[offsetA + index]
            ambassador[index] = nonceBytes[index] &- 0x2D &- UInt8(index) ^ keyA
            let keyB = keysB[offsetB + index]
            bright[index] = (morning[index] &+ 0x18 &+ UInt8(index)) ^ nonceBytes[index] ^ keyB
        }
        self.ambassador = Data(ambassador)
        self.bright = Data(bright)
    }

    func generateIV(counter: UInt64) -> Data {
        var message = ambassador
        var bigEndianCounter = counter.bigEndian
        withUnsafeBytes(of: &bigEndianCounter) { bytes in
            message.append(contentsOf: bytes)
        }
        let key = SymmetricKey(data: Data(Self.hmacKey))
        let mac = HMAC<SHA256>.authenticationCode(for: message, using: key)
        return Data(mac.prefix(Self.keySize))
    }

    func encrypt(_ data: Data, counter: UInt64) throws -> Data {
        try crypt(data, counter: counter, encrypt: true)
    }

    func decrypt(_ data: Data, counter: UInt64) throws -> Data {
        try crypt(data, counter: counter, encrypt: false)
    }

    private func crypt(_ data: Data, counter: UInt64, encrypt: Bool) throws -> Data {
        guard !data.isEmpty else { return Data() }
        let iv = [UInt8](generateIV(counter: counter))
        let key = [UInt8](bright)
        let input = [UInt8](data)
        var output = [UInt8](repeating: 0, count: input.count)
        var cryptor: CCCryptorRef?
        let status = CCCryptorCreateWithMode(
            CCOperation(encrypt ? kCCEncrypt : kCCDecrypt),
            CCMode(kCCModeCFB),
            CCAlgorithm(kCCAlgorithmAES),
            CCPadding(ccNoPadding),
            iv,
            key,
            kCCKeySizeAES128,
            nil,
            0,
            0,
            CCOptions(0),
            &cryptor
        )
        guard status == CCCryptorStatus(kCCSuccess), let cryptor else {
            throw PSStreamError.protocolViolation("PS5 RPCrypt initialization failed (status \(status)).")
        }
        defer { CCCryptorRelease(cryptor) }
        var moved = 0
        var updateStatus: CCCryptorStatus = Int32(kCCSuccess)
        let outputCount = output.count
        input.withUnsafeBytes { inputBuffer in
            output.withUnsafeMutableBytes { outputBuffer in
                updateStatus = CCCryptorUpdate(
                    cryptor,
                    inputBuffer.baseAddress,
                    input.count,
                    outputBuffer.baseAddress,
                    outputCount,
                    &moved
                )
            }
        }
        guard updateStatus == CCCryptorStatus(kCCSuccess), moved == input.count else {
            throw PSStreamError.protocolViolation("PS5 RPCrypt failed (status \(updateStatus)).")
        }
        return Data(output)
    }
}
