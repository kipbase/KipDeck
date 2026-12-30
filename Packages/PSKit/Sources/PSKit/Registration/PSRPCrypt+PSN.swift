import Foundation

extension PSRPCrypt {
    /// Raw initializer used for the inner customData1 AES step of PSN registration.
    init(rawAmbassador: Data, bright: Data) throws {
        guard rawAmbassador.count == Self.keySize, bright.count == Self.aesKeySize else {
            throw Error.invalidAmbassadorLength
        }
        self.ambassador = rawAmbassador
        self.bright = bright
    }

    /// Creates a PS5 cryptor for PSN (hole-punching) registration.
    ///
    /// Mirrors Chiaki-ng `chiaki_rpcrypt_init_regist_psn`: the ambient key is
    /// derived by encrypting `customData1` with `bright = data1`, `ambassador =
    /// data2`, and XORing the resulting 16 bytes into the selected key ring.
    init(psnAmbassador ambassador: Data, key0Offset: Int, customData1: Data, data1: Data, data2: Data) throws {
        guard ambassador.count == Self.keySize,
              customData1.count == Self.keySize,
              data1.count == Self.keySize,
              data2.count == Self.keySize else {
            throw Error.invalidAmbassadorLength
        }
        guard (0..<0x20).contains(key0Offset) else { throw Error.invalidKeyOffset }

        let customCrypt = try PSRPCrypt(rawAmbassador: data2, bright: data1)
        let encryptedCustom = try customCrypt.encrypt(customData1, counter: 0)
        let mask = [UInt8](encryptedCustom)

        var key = [UInt8](repeating: 0, count: Self.keySize)
        for index in 0..<Self.keySize {
            key[index] = Self.ps5Keys0[index * 0x20 + key0Offset] ^ mask[index]
        }
        self.ambassador = ambassador
        self.bright = Data(key)
    }

    /// Produces the PS5 PSN-registration `aeropause` value.
    func aeropausePSN(key1Offset: Int) throws -> Data {
        guard (0..<0x20).contains(key1Offset) else { throw Error.invalidKeyOffset }
        let ambassadorBytes = [UInt8](ambassador)
        var result = [UInt8](repeating: 0, count: Self.keySize)
        for index in 0..<Self.keySize {
            let keyByte = Self.ps5Keys1[index * 0x20 + key1Offset]
            let mixed = ambassadorBytes[index] &- UInt8(index) &+ 0x2B
            result[index] = mixed ^ keyByte
        }
        return Data(result)
    }
}
