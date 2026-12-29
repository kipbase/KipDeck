import CommonCrypto
import CryptoKit
import Foundation

/// GKCrypt stream cipher used by the PS5 Takion transport.
///
/// The keystream is AES-128 in counter mode over the 16-byte IV; packets carry a
/// 4-byte GMAC tag computed over the encrypted payload with periodic key refresh.
final class PSGKCrypt: @unchecked Sendable {
    static let blockSize = 16
    static let gmacSize = 4
    static let gmacKeyRefreshKeyPos: UInt64 = 45_000
    static let gmacKeyRefreshIVOffset: UInt64 = 44_910

    private let index: UInt8
    private let keyBase: [UInt8]
    private let iv: [UInt8]
    private let keyGmacBase: [UInt8]
    private var keyGmacCurrent: [UInt8]
    private var keyGmacIndexCurrent: UInt64 = 0

    init(index: UInt8, handshakeKey: Data, ecdhSecret: Data) throws {
        guard handshakeKey.count == 16, ecdhSecret.count == 32 else {
            throw PSStreamError.protocolViolation("Invalid GKCrypt key material length.")
        }
        self.index = index

        var data = Data([1, index, 0])
        data.append(handshakeKey)
        data.append(Data([1, 0]))
        let key = SymmetricKey(data: ecdhSecret)
        let mac = Data(HMAC<SHA256>.authenticationCode(for: data, using: key))
        guard mac.count == 32 else {
            throw PSStreamError.protocolViolation("GKCrypt key derivation failed.")
        }
        let keyBase = Array(mac.prefix(16))
        let iv = Array(mac.suffix(16))
        self.keyBase = keyBase
        self.iv = iv
        let gmacBase = Self.generateGMACKey(index: 0, keyBase: keyBase, iv: iv)
        self.keyGmacBase = gmacBase
        self.keyGmacCurrent = gmacBase
    }

    /// Encrypt/decrypt a payload at the given byte position in the keystream.
    func crypt(keyPosition: UInt64, data: Data) -> Data {
        guard !data.isEmpty else { return Data() }
        let paddingPre = Int(keyPosition % UInt64(Self.blockSize))
        let fullSize = ((paddingPre + data.count + Self.blockSize - 1) / Self.blockSize) * Self.blockSize
        let alignedPosition = keyPosition - UInt64(paddingPre)
        var keyStream = [UInt8](repeating: 0, count: fullSize)
        let blockCount = fullSize / Self.blockSize
        let counterOffset = alignedPosition / UInt64(Self.blockSize)
        for block in 0..<blockCount {
            var blockInput = Self.counterAdd(base: iv, value: counterOffset + UInt64(block))
            let encrypted = Self.aesEncryptBlock(key: keyBase, block: &blockInput)
            keyStream.replaceSubrange(block * Self.blockSize..<(block + 1) * Self.blockSize, with: encrypted)
        }
        let input = [UInt8](data)
        var output = [UInt8](repeating: 0, count: input.count)
        for i in 0..<input.count {
            output[i] = input[i] ^ keyStream[paddingPre + i]
        }
        return Data(output)
    }

    func gmac(keyPosition: UInt64, data: Data) -> Data {
        let keyIndex = (keyPosition > 0 ? keyPosition - 1 : 0) / Self.gmacKeyRefreshKeyPos
        let gmacKey: [UInt8]
        if keyIndex > keyGmacIndexCurrent {
            keyGmacCurrent = Self.generateGMACKey(index: keyIndex, keyBase: keyGmacBase, iv: iv)
            keyGmacIndexCurrent = keyIndex
            gmacKey = keyGmacCurrent
        } else if keyIndex < keyGmacIndexCurrent {
            gmacKey = Self.generateGMACKey(index: keyIndex, keyBase: keyGmacBase, iv: iv)
        } else {
            gmacKey = keyGmacCurrent
        }
        let gcmIV = Self.counterAdd(base: iv, value: keyPosition / UInt64(Self.blockSize))
        return Self.aesGCMTag(key: gmacKey, iv: gcmIV, aad: data)
    }

    // MARK: - Key schedule

    static func generateGMACKey(index: UInt64, keyBase: [UInt8], iv: [UInt8]) -> [UInt8] {
        var data = keyBase
        data.append(contentsOf: counterAdd(base: iv, value: index * gmacKeyRefreshIVOffset))
        let digest = [UInt8](SHA256.hash(data: Data(data)))
        var output = [UInt8](repeating: 0, count: 16)
        for i in 0..<16 {
            output[i] = digest[i] ^ digest[i + 16]
        }
        return output
    }

    static func counterAdd(base: [UInt8], value: UInt64) -> [UInt8] {
        var output = [UInt8](repeating: 0, count: 16)
        var carry = value
        for i in 0..<16 {
            if carry == 0 {
                output.replaceSubrange(i..<16, with: base[i..<16])
                break
            }
            let sum = UInt64(base[i]) + (carry & 0xff)
            output[i] = UInt8(sum & 0xff)
            carry = (carry >> 8) + (sum >> 8)
        }
        return output
    }

    static func aesEncryptBlock(key: [UInt8], block: inout [UInt8]) -> [UInt8] {
        var input = block
        var output = [UInt8](repeating: 0, count: 16)
        var moved = 0
        let status = CCCrypt(
            CCOperation(kCCEncrypt),
            CCAlgorithm(kCCAlgorithmAES),
            CCOptions(0),
            key,
            key.count,
            nil,
            &input,
            input.count,
            &output,
            output.count,
            &moved
        )
        _ = status
        return output
    }

    // MARK: - AES-GCM tag with 16-byte IV (GMAC, no plaintext)

    private static func aesGCMTag(key: [UInt8], iv: [UInt8], aad: Data) -> Data {
        var zero = [UInt8](repeating: 0, count: 16)
        let h = aesEncryptBlock(key: key, block: &zero)
        let hValue = GF128(h)

        // J0 = GHASH_H(IV || 0^64 || len(IV)_64); IV is 16 bytes, so one IV block.
        var j0 = hValue.multiply(GF128(iv))
        var lengthBlock = [UInt8](repeating: 0, count: 16)
        let ivBits = UInt64(iv.count * 8).bigEndian
        withUnsafeBytes(of: ivBits) { bytes in
            lengthBlock.replaceSubrange(8..<16, with: bytes)
        }
        j0 = j0.xor(GF128(lengthBlock)).multiply(hValue)

        // GHASH over AAD only.
        var y = GF128.zero
        var offset = 0
        let bytes = [UInt8](aad)
        while offset < bytes.count {
            var block = [UInt8](repeating: 0, count: 16)
            let chunk = min(16, bytes.count - offset)
            block.replaceSubrange(0..<chunk, with: bytes[offset..<offset + chunk])
            y = y.xor(GF128(block)).multiply(hValue)
            offset += 16
        }
        var aadLengthBlock = [UInt8](repeating: 0, count: 16)
        let aadBits = UInt64(aad.count * 8).bigEndian
        withUnsafeBytes(of: aadBits) { bytes in
            aadLengthBlock.replaceSubrange(0..<8, with: bytes)
        }
        y = y.xor(GF128(aadLengthBlock)).multiply(hValue)

        var j0Bytes = j0.bytes
        let mask = aesEncryptBlock(key: key, block: &j0Bytes)
        let tag = GF128(mask).xor(y).bytes
        return Data(tag.prefix(gmacSize))
    }

    private struct GF128 {
        var hi: UInt64
        var lo: UInt64
        static let zero = GF128(hi: 0, lo: 0)

        init(hi: UInt64, lo: UInt64) {
            self.hi = hi
            self.lo = lo
        }

        init(_ bytes: [UInt8]) {
            var hi: UInt64 = 0
            var lo: UInt64 = 0
            for i in 0..<8 { hi = (hi << 8) | UInt64(bytes[i]) }
            for i in 8..<16 { lo = (lo << 8) | UInt64(bytes[i]) }
            self.hi = hi
            self.lo = lo
        }

        var bytes: [UInt8] {
            var result = [UInt8](repeating: 0, count: 16)
            for i in 0..<8 { result[i] = UInt8((hi >> (56 - i * 8)) & 0xff) }
            for i in 0..<8 { result[8 + i] = UInt8((lo >> (56 - i * 8)) & 0xff) }
            return result
        }

        func xor(_ other: GF128) -> GF128 {
            GF128(hi: hi ^ other.hi, lo: lo ^ other.lo)
        }

        func multiply(_ factor: GF128) -> GF128 {
            var z = GF128.zero
            var v = self
            for i in 0..<128 {
                let bit: UInt64
                if i < 64 {
                    bit = (factor.hi >> (63 - i)) & 1
                } else {
                    bit = (factor.lo >> (127 - i)) & 1
                }
                if bit != 0 { z = z.xor(v) }
                let lsb = v.lo & 1
                v.lo = (v.lo >> 1) | (v.hi << 63)
                v.hi >>= 1
                if lsb != 0 { v.hi ^= 0xe100000000000000 }
            }
            return z
        }
    }
}

/// Tracks 32-bit packet sequence numbers that roll over into a 64-bit key position.
struct PSKeyState: Sendable {
    private(set) var previous: UInt64 = 0

    mutating func requestPosition(low: UInt32, commit: Bool) -> UInt64 {
        let previousLow = UInt32(truncatingIfNeeded: previous)
        var high = UInt32(truncatingIfNeeded: previous >> 32)
        let gt = Int32(bitPattern: low &- previousLow) > 0
        let lt = Int32(bitPattern: low &- previousLow) < 0
        if gt && low < previousLow {
            high &+= 1
        } else if lt && low > previousLow && high > 0 {
            high &-= 1
        }
        let result = (UInt64(high) << 32) | UInt64(low)
        if commit { previous = result }
        return result
    }

    mutating func commit(_ position: UInt64) {
        previous = position
    }
}