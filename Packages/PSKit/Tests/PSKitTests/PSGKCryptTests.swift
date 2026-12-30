import CryptoKit
import Foundation
import Testing
@testable import PSKit

private func hexData(_ hex: String) -> Data {
    var data = Data()
    var index = hex.startIndex
    while index < hex.endIndex {
        let next = hex.index(index, offsetBy: 2)
        data.append(UInt8(hex[index..<next], radix: 16)!)
        index = next
    }
    return data
}

@Test func gkCryptDerivesKnownKeyMaterial() throws {
    let handshakeKey = Data((0..<16).map { UInt8($0) })
    let ecdhSecret = Data((0..<32).map { UInt8(0x80 + $0) })
    let crypt = try PSGKCrypt(index: 2, handshakeKey: handshakeKey, ecdhSecret: ecdhSecret)

    let transformed = crypt.crypt(keyPosition: 0, data: Data(count: 16))
    #expect(transformed == hexData("ef58ef9cfa25df70df296184e5c0ed79"))
    #expect(crypt.gmac(keyPosition: 0, data: Data("abc".utf8)) == hexData("e8769d91"))
}

@Test func gkCryptRoundTripsUnalignedData() throws {
    let crypt = try PSGKCrypt(
        index: 2,
        handshakeKey: Data(repeating: 0x11, count: 16),
        ecdhSecret: Data(repeating: 0x22, count: 32)
    )
    let plaintext = Data((0..<73).map { UInt8($0) })
    let position: UInt64 = 0x2A7
    let encrypted = crypt.crypt(keyPosition: position, data: plaintext)
    #expect(encrypted != plaintext)
    #expect(crypt.crypt(keyPosition: position, data: encrypted) == plaintext)
}

@Test func keyStateTracksRollover() {
    var state = PSKeyState()
    #expect(state.requestPosition(low: 0xFFFFFFF0, commit: true) == 0x00000000_FFFFFFF0)
    #expect(state.requestPosition(low: 0x00000010, commit: true) == 0x00000001_00000010)
    #expect(state.requestPosition(low: 0x00000020, commit: false) == 0x00000001_00000020)
    #expect(state.previous == 0x00000001_00000010)
}

// MARK: - Reference implementations for differential checks

private func referenceKeyIV(index: UInt8, handshakeKey: Data, ecdhSecret: Data) -> ([UInt8], [UInt8]) {
    var data = Data([1, index, 0])
    data.append(handshakeKey)
    data.append(Data([1, 0]))
    let mac = Data(HMAC<SHA256>.authenticationCode(for: data, using: SymmetricKey(data: ecdhSecret)))
    return (Array(mac.prefix(16)), Array(mac.suffix(16)))
}

private func referenceCrypt(keyBase: [UInt8], iv: [UInt8], keyPosition: UInt64, data: Data) -> Data {
    guard !data.isEmpty else { return Data() }
    let paddingPre = Int(keyPosition % UInt64(PSGKCrypt.blockSize))
    let fullSize = ((paddingPre + data.count + PSGKCrypt.blockSize - 1) / PSGKCrypt.blockSize) * PSGKCrypt.blockSize
    let aligned = keyPosition - UInt64(paddingPre)
    let blockCount = fullSize / PSGKCrypt.blockSize
    let counterOffset = aligned / UInt64(PSGKCrypt.blockSize)
    var keyStream = [UInt8](repeating: 0, count: fullSize)
    for block in 0..<blockCount {
        var input = PSGKCrypt.counterAdd(base: iv, value: counterOffset + UInt64(block))
        let encrypted = PSGKCrypt.aesEncryptBlock(key: keyBase, block: &input)
        keyStream.replaceSubrange(block * 16..<(block + 1) * 16, with: encrypted)
    }
    let input = [UInt8](data)
    var output = [UInt8](repeating: 0, count: input.count)
    for i in 0..<input.count {
        output[i] = input[i] ^ keyStream[paddingPre + i]
    }
    return Data(output)
}

private struct ReferenceGF128 {
    var hi: UInt64
    var lo: UInt64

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

    func xor(_ other: ReferenceGF128) -> ReferenceGF128 {
        ReferenceGF128(hi: hi ^ other.hi, lo: lo ^ other.lo)
    }

    func multiply(_ factor: ReferenceGF128) -> ReferenceGF128 {
        var z = ReferenceGF128(hi: 0, lo: 0)
        var v = self
        for i in 0..<128 {
            let bit: UInt64 = i < 64 ? (factor.hi >> (63 - i)) & 1 : (factor.lo >> (127 - i)) & 1
            if bit != 0 { z = z.xor(v) }
            let lsb = v.lo & 1
            v.lo = (v.lo >> 1) | (v.hi << 63)
            v.hi >>= 1
            if lsb != 0 { v.hi ^= 0xe100000000000000 }
        }
        return z
    }
}

private func referenceGMAC(keyBase: [UInt8], iv: [UInt8], keyPosition: UInt64, data: Data) -> Data {
    let gmacBase = PSGKCrypt.generateGMACKey(index: 0, keyBase: keyBase, iv: iv)
    let keyIndex = (keyPosition > 0 ? keyPosition - 1 : 0) / PSGKCrypt.gmacKeyRefreshKeyPos
    let gmacKey = keyIndex == 0 ? gmacBase : PSGKCrypt.generateGMACKey(index: keyIndex, keyBase: gmacBase, iv: iv)
    var zero = [UInt8](repeating: 0, count: 16)
    let h = ReferenceGF128(PSGKCrypt.aesEncryptBlock(key: gmacKey, block: &zero))
    let gcmIV = PSGKCrypt.counterAdd(base: iv, value: keyPosition / 16)

    var j0 = h.multiply(ReferenceGF128(gcmIV))
    var lengthBlock = [UInt8](repeating: 0, count: 16)
    let ivBits = UInt64(gcmIV.count * 8).bigEndian
    withUnsafeBytes(of: ivBits) { lengthBlock.replaceSubrange(8..<16, with: $0) }
    j0 = j0.xor(ReferenceGF128(lengthBlock)).multiply(h)

    var y = ReferenceGF128(hi: 0, lo: 0)
    let bytes = [UInt8](data)
    var offset = 0
    while offset < bytes.count {
        var block = [UInt8](repeating: 0, count: 16)
        let chunk = min(16, bytes.count - offset)
        block.replaceSubrange(0..<chunk, with: bytes[offset..<offset + chunk])
        y = y.xor(ReferenceGF128(block)).multiply(h)
        offset += 16
    }
    var aadLength = [UInt8](repeating: 0, count: 16)
    let aadBits = UInt64(data.count * 8).bigEndian
    withUnsafeBytes(of: aadBits) { aadLength.replaceSubrange(0..<8, with: $0) }
    y = y.xor(ReferenceGF128(aadLength)).multiply(h)

    var j0Bytes = j0.bytes
    let mask = PSGKCrypt.aesEncryptBlock(key: gmacKey, block: &j0Bytes)
    let tag = ReferenceGF128(mask).xor(y).bytes
    return Data(tag.prefix(PSGKCrypt.gmacSize))
}

@Test func gkCryptBatchMatchesReference() throws {
    let handshakeKey = Data((0..<16).map { UInt8(0x30 + $0) })
    let ecdhSecret = Data((0..<32).map { UInt8(0x70 + $0) })
    let crypt = try PSGKCrypt(index: 2, handshakeKey: handshakeKey, ecdhSecret: ecdhSecret)
    let (keyBase, iv) = referenceKeyIV(index: 2, handshakeKey: handshakeKey, ecdhSecret: ecdhSecret)

    let positions: [UInt64] = [0, 1, 15, 16, 0x2A7, 0xFFFF_FFFF_FFFF_FFF0]
    let lengths = [0, 1, 15, 16, 17, 73, 1_203]
    for position in positions {
        for length in lengths {
            let data = Data((0..<length).map { UInt8(truncatingIfNeeded: $0 &* 37 &+ Int(position & 0xff)) })
            let fast = crypt.crypt(keyPosition: position, data: data)
            let ref = referenceCrypt(keyBase: keyBase, iv: iv, keyPosition: position, data: data)
            #expect(fast == ref, "crypt mismatch at pos \(position), len \(length)")
        }
    }
}

@Test func gkCryptGMACMatchesReferenceAcrossKeyRefresh() throws {
    let handshakeKey = Data((0..<16).map { UInt8(0xA0 + $0) })
    let ecdhSecret = Data((0..<32).map { UInt8(0x10 + $0) })
    let crypt = try PSGKCrypt(index: 3, handshakeKey: handshakeKey, ecdhSecret: ecdhSecret)
    let (keyBase, iv) = referenceKeyIV(index: 3, handshakeKey: handshakeKey, ecdhSecret: ecdhSecret)

    // Walk forward across two GMAC key refreshes, then request an older key index.
    let positions: [UInt64] = [0, 11, 44_999, 45_000, 89_999, 90_001, 44_990, 1]
    let lengths = [0, 1, 15, 16, 17, 100]
    for position in positions {
        for length in lengths {
            let data = Data((0..<length).map { UInt8(truncatingIfNeeded: $0 &* 13 &+ Int(position & 0xff)) })
            let fast = crypt.gmac(keyPosition: position, data: data)
            let ref = referenceGMAC(keyBase: keyBase, iv: iv, keyPosition: position, data: data)
            #expect(fast == ref, "gmac mismatch at pos \(position), len \(length)")
        }
    }
}
