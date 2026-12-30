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
    private var currentGmacContext: GMACKeyContext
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
        self.currentGmacContext = GMACKeyContext(key: gmacBase)
    }

    /// Encrypt/decrypt a payload at the given byte position in the keystream.
    func crypt(keyPosition: UInt64, data: Data) -> Data {
        guard !data.isEmpty else { return Data() }
        let paddingPre = Int(keyPosition % UInt64(Self.blockSize))
        let totalSize = paddingPre + data.count
        let fullSize = ((totalSize + Self.blockSize - 1) / Self.blockSize) * Self.blockSize
        let alignedPosition = keyPosition - UInt64(paddingPre)
        let blockCount = fullSize / Self.blockSize
        let counterOffset = alignedPosition / UInt64(Self.blockSize)

        // Build all little-endian counter blocks and encrypt them in one ECB batch.
        var counters = [UInt8](repeating: 0, count: fullSize)
        let iv = self.iv
        for block in 0..<blockCount {
            let base = block * Self.blockSize
            var carry = counterOffset + UInt64(block)
            var i = 0
            while i < Self.blockSize && carry != 0 {
                let sum = UInt64(iv[i]) + (carry & 0xff)
                counters[base + i] = UInt8(sum & 0xff)
                carry = (carry >> 8) + (sum >> 8)
                i += 1
            }
            if carry == 0 && i < Self.blockSize {
                counters.replaceSubrange((base + i)..<(base + Self.blockSize), with: iv[i..<Self.blockSize])
            }
        }
        let keyStream = Self.aesECBEncrypt(key: keyBase, input: counters)

        let input = [UInt8](data)
        var output = [UInt8](repeating: 0, count: input.count)
        for i in 0..<input.count {
            output[i] = input[i] ^ keyStream[paddingPre + i]
        }
        return Data(output)
    }

    func gmac(keyPosition: UInt64, data: Data) -> Data {
        let keyIndex = (keyPosition > 0 ? keyPosition - 1 : 0) / Self.gmacKeyRefreshKeyPos
        let context: GMACKeyContext
        if keyIndex > keyGmacIndexCurrent {
            currentGmacContext = GMACKeyContext(key: gmacKey(forIndex: keyIndex))
            keyGmacIndexCurrent = keyIndex
            context = currentGmacContext
        } else if keyIndex < keyGmacIndexCurrent {
            context = GMACKeyContext(key: gmacKey(forIndex: keyIndex))
        } else {
            context = currentGmacContext
        }
        let gcmIV = Self.counterAdd(base: iv, value: keyPosition / UInt64(Self.blockSize))
        return context.tag(iv: gcmIV, aad: data)
    }

    private func gmacKey(forIndex index: UInt64) -> [UInt8] {
        if index == 0 { return keyGmacBase }
        return Self.generateGMACKey(index: index, keyBase: keyGmacBase, iv: iv)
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
        aesECBEncrypt(key: key, input: block)
    }

    /// Encrypts a block-aligned buffer with AES-128 ECB in a single CommonCrypto call.
    static func aesECBEncrypt(key: [UInt8], input: [UInt8]) -> [UInt8] {
        guard !input.isEmpty else { return [] }
        let inputCount = input.count
        var output = [UInt8](repeating: 0, count: inputCount)
        var moved = 0
        let status = input.withUnsafeBytes { inputPtr in
            output.withUnsafeMutableBytes { outputPtr in
                CCCrypt(
                    CCOperation(kCCEncrypt),
                    CCAlgorithm(kCCAlgorithmAES),
                    CCOptions(kCCOptionECBMode),
                    key,
                    key.count,
                    nil,
                    inputPtr.baseAddress,
                    inputCount,
                    outputPtr.baseAddress,
                    inputCount,
                    &moved
                )
            }
        }
        precondition(status == kCCSuccess && moved == input.count, "AES ECB encryption failed.")
        return output
    }

    // MARK: - GMAC (AES-GCM tag without plaintext)

    /// Precomputed state for a single GMAC key: H = AES_K(0) and a byte lookup
    /// table for multiplication in GF(2^128).
    private struct GMACKeyContext {
        private let key: [UInt8]
        private let h: GF128
        private let table: [GF128]

        init(key: [UInt8]) {
            self.key = key
            var zero = [UInt8](repeating: 0, count: 16)
            let h = GF128(PSGKCrypt.aesEncryptBlock(key: key, block: &zero))
            self.h = h
            var table = [GF128](repeating: .zero, count: 256)
            // table[byte] = XOR of R^k(H) for every set bit k (MSB-first).
            for value in 1..<256 {
                var acc = GF128.zero
                var shifted = h
                for k in 0..<8 {
                    if (value >> (7 - k)) & 1 != 0 {
                        acc = acc.xor(shifted)
                    }
                    shifted = shifted.shiftRight1()
                }
                table[value] = acc
            }
            self.table = table
        }

        /// Multiplies `x` by H in GF(2^128), processing one byte per table lookup.
        func multiplyByH(_ x: GF128) -> GF128 {
            var z = GF128.zero
            var index = 15
            while index >= 0 {
                let byte: UInt8
                if index < 8 {
                    byte = UInt8(truncatingIfNeeded: x.hi >> UInt64(56 - index * 8))
                } else {
                    byte = UInt8(truncatingIfNeeded: x.lo >> UInt64(56 - (index - 8) * 8))
                }
                z = z.shiftRight8()
                z = z.xor(table[Int(byte)])
                index -= 1
            }
            return z
        }

        func tag(iv: [UInt8], aad: Data) -> Data {
            // J0 = GHASH_H(IV || 0^64 || len(IV)_64); IV is 16 bytes, so one IV block.
            var lengthBlock = [UInt8](repeating: 0, count: 16)
            let ivBits = UInt64(iv.count * 8).bigEndian
            withUnsafeBytes(of: ivBits) { bytes in
                lengthBlock.replaceSubrange(8..<16, with: bytes)
            }
            var j0 = multiplyByH(GF128(iv))
            j0 = j0.xor(GF128(lengthBlock))
            j0 = multiplyByH(j0)

            // GHASH over AAD only.
            var y = GF128.zero
            let bytes = [UInt8](aad)
            var offset = 0
            while offset < bytes.count {
                let chunk = min(16, bytes.count - offset)
                var block = [UInt8](repeating: 0, count: 16)
                block.replaceSubrange(0..<chunk, with: bytes[offset..<offset + chunk])
                y = multiplyByH(y.xor(GF128(block)))
                offset += 16
            }
            var aadLengthBlock = [UInt8](repeating: 0, count: 16)
            let aadBits = UInt64(aad.count * 8).bigEndian
            withUnsafeBytes(of: aadBits) { bytes in
                aadLengthBlock.replaceSubrange(0..<8, with: bytes)
            }
            y = y.xor(GF128(aadLengthBlock))
            y = multiplyByH(y)

            var j0Bytes = j0.bytes
            let mask = PSGKCrypt.aesEncryptBlock(key: key, block: &j0Bytes)
            let tag = GF128(mask).xor(y).bytes
            return Data(tag.prefix(PSGKCrypt.gmacSize))
        }
    }

    private struct GF128 {
        var hi: UInt64
        var lo: UInt64
        static let zero = GF128(hi: 0, lo: 0)

        /// R^8 reduction table for the 8 bits shifted out of the low byte.
        private static let reduction8: [GF128] = (0..<256).map { byte in
            var value = GF128(hi: 0, lo: UInt64(byte))
            for _ in 0..<8 {
                value = value.shiftRight1()
            }
            return value
        }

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
            for i in 0..<8 { result[i] = UInt8((hi >> UInt64(56 - i * 8)) & 0xff) }
            for i in 0..<8 { result[8 + i] = UInt8((lo >> UInt64(56 - i * 8)) & 0xff) }
            return result
        }

        @inline(__always)
        func xor(_ other: GF128) -> GF128 {
            GF128(hi: hi ^ other.hi, lo: lo ^ other.lo)
        }

        @inline(__always)
        func shiftRight1() -> GF128 {
            let lsb = lo & 1
            var hi = self.hi >> 1
            let lo = (self.lo >> 1) | (self.hi << 63)
            if lsb != 0 { hi ^= 0xe100000000000000 }
            return GF128(hi: hi, lo: lo)
        }

        @inline(__always)
        func shiftRight8() -> GF128 {
            let reduction = Self.reduction8[Int(lo & 0xff)]
            let hi = self.hi >> 8
            let lo = (self.lo >> 8) | (self.hi << 56)
            return GF128(hi: hi, lo: lo).xor(reduction)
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