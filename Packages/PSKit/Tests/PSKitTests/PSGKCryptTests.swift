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
