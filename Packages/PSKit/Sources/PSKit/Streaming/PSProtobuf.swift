import Foundation

/// Minimal proto2 wire-format codec for the Takion handshake messages.
enum PSProtobuf {
    enum WireType: UInt64 {
        case varint = 0
        case fixed64 = 1
        case lengthDelimited = 2
        case fixed32 = 5
    }

    static func writeVarint(_ value: UInt64, to data: inout Data) {
        var v = value
        while true {
            var byte = UInt8(v & 0x7f)
            v >>= 7
            if v != 0 { byte |= 0x80 }
            data.append(byte)
            if v == 0 { break }
        }
    }

    static func writeKey(field: Int, wireType: WireType, to data: inout Data) {
        writeVarint(UInt64(field << 3) | wireType.rawValue, to: &data)
    }

    static func writeVarintField(_ field: Int, _ value: UInt64, to data: inout Data) {
        writeKey(field: field, wireType: .varint, to: &data)
        writeVarint(value, to: &data)
    }

    static func writeBytesField(_ field: Int, _ value: Data, to data: inout Data) {
        writeKey(field: field, wireType: .lengthDelimited, to: &data)
        writeVarint(UInt64(value.count), to: &data)
        data.append(value)
    }

    static func writeStringField(_ field: Int, _ value: String, to data: inout Data) {
        writeBytesField(field, Data(value.utf8), to: &data)
    }

    struct Reader {
        private let bytes: [UInt8]
        private var offset = 0

        init(_ data: Data) {
            self.bytes = [UInt8](data)
        }

        var isAtEnd: Bool { offset >= bytes.count }

        mutating func readVarint() throws -> UInt64 {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            while offset < bytes.count {
                let byte = bytes[offset]
                offset += 1
                result |= UInt64(byte & 0x7f) << shift
                if byte & 0x80 == 0 { return result }
                shift += 7
                if shift > 63 {
                    throw PSStreamError.protocolViolation("Takion protobuf varint is too long.")
                }
            }
            throw PSStreamError.protocolViolation("Takion protobuf is truncated.")
        }

        mutating func nextField() throws -> (field: Int, wireType: WireType, value: Data?) {
            let key = try readVarint()
            let field = Int(key >> 3)
            guard field > 0, let wireType = WireType(rawValue: key & 0x7) else {
                throw PSStreamError.protocolViolation("Takion protobuf has an invalid field key.")
            }
            switch wireType {
            case .varint:
                let value = try readVarint()
                var raw = Data()
                writeVarint(value, to: &raw)
                return (field, wireType, raw)
            case .fixed64:
                guard offset + 8 <= bytes.count else {
                    throw PSStreamError.protocolViolation("Takion protobuf is truncated.")
                }
                let value = Data(bytes[offset..<(offset + 8)])
                offset += 8
                return (field, wireType, value)
            case .lengthDelimited:
                let length = Int(try readVarint())
                guard length >= 0, offset + length <= bytes.count else {
                    throw PSStreamError.protocolViolation("Takion protobuf length-delimited field is truncated.")
                }
                let value = Data(bytes[offset..<(offset + length)])
                offset += length
                return (field, wireType, value)
            case .fixed32:
                guard offset + 4 <= bytes.count else {
                    throw PSStreamError.protocolViolation("Takion protobuf is truncated.")
                }
                let value = Data(bytes[offset..<(offset + 4)])
                offset += 4
                return (field, wireType, value)
            }
        }
    }

    static func readVarint(_ raw: Data) throws -> UInt64 {
        var reader = Reader(raw)
        return try reader.readVarint()
    }
}

enum PSTakionMessageType: UInt32 {
    case big = 0
    case bang = 1
    case heartbeat = 3
    case corruptFrame = 5
    case streamInfo = 13
    case streamInfoAck = 14
    case controllerConnection = 21
    case idrRequest = 25
}

struct PSTakionStreamInfo: Sendable {
    struct Resolution: Sendable {
        let width: UInt32
        let height: UInt32
        let videoHeader: Data
    }

    let resolutions: [Resolution]
    let audioHeader: Data
}

struct PSTakionBang: Sendable {
    let serverVersion: UInt32
    let token: UInt32
    let encryptedKeyAccepted: Bool
    let versionAccepted: Bool
    let sessionKey: String
    let ecdhPublicKey: Data
    let ecdhSignature: Data
}

enum PSTakionProtobuf {
    static let bigPayloadField = 2
    static let bangPayloadField = 3
    static let corruptFramePayloadField = 6
    static let streamInfoPayloadField = 15
    static let controllerConnectionPayloadField = 22

    static func encode(_ messageType: PSTakionMessageType, payloadField: Int? = nil, payload: Data = Data()) -> Data {
        var message = Data()
        PSProtobuf.writeVarintField(1, UInt64(messageType.rawValue), to: &message)
        if let payloadField {
            PSProtobuf.writeBytesField(payloadField, payload, to: &message)
        }
        return message
    }

    static func encodeBig(
        clientVersion: UInt32,
        sessionKey: String,
        launchSpec: String,
        encryptedKey: Data,
        ecdhPublicKey: Data,
        ecdhSignature: Data
    ) -> Data {
        var big = Data()
        PSProtobuf.writeVarintField(1, UInt64(clientVersion), to: &big)
        PSProtobuf.writeStringField(2, sessionKey, to: &big)
        PSProtobuf.writeStringField(3, launchSpec, to: &big)
        PSProtobuf.writeBytesField(4, encryptedKey, to: &big)
        PSProtobuf.writeBytesField(5, ecdhPublicKey, to: &big)
        PSProtobuf.writeBytesField(6, ecdhSignature, to: &big)
        return encode(.big, payloadField: bigPayloadField, payload: big)
    }

    static func encodeCorruptFrame(start: UInt16, end: UInt16) -> Data {
        var payload = Data()
        PSProtobuf.writeVarintField(1, UInt64(start), to: &payload)
        PSProtobuf.writeVarintField(2, UInt64(end), to: &payload)
        return encode(.corruptFrame, payloadField: corruptFramePayloadField, payload: payload)
    }

    static func encodeIDRRequest() -> Data {
        encode(.idrRequest)
    }

    static func encodeControllerConnection(connected: Bool, controllerType: UInt32 = 2) -> Data {
        var payload = Data()
        PSProtobuf.writeVarintField(1, connected ? 1 : 0, to: &payload)
        PSProtobuf.writeVarintField(3, UInt64(controllerType), to: &payload)
        return encode(.controllerConnection, payloadField: controllerConnectionPayloadField, payload: payload)
    }

    static func encodeAudioStreamInfo(audioHeader: Data) -> Data {
        var payload = Data()
        PSProtobuf.writeBytesField(2, audioHeader, to: &payload)
        return encode(.streamInfo, payloadField: streamInfoPayloadField, payload: payload)
    }

    static func decodeBang(_ data: Data) throws -> PSTakionBang {
        var reader = PSProtobuf.Reader(data)
        var messageType: UInt32?
        var payload: Data?
        while !reader.isAtEnd {
            let field = try reader.nextField()
            if field.field == 1, field.wireType == .varint, let raw = field.value {
                messageType = UInt32(try PSProtobuf.readVarint(raw))
            } else if field.field == bangPayloadField, field.wireType == .lengthDelimited {
                payload = field.value
            }
        }
        guard messageType == PSTakionMessageType.bang.rawValue else {
            throw PSStreamError.protocolViolation("Takion expected a BANG payload.")
        }
        guard let payload else {
            throw PSStreamError.protocolViolation("Takion BANG payload is missing.")
        }

        var serverVersion: UInt32 = 0
        var token: UInt32 = 0
        var encryptedKeyAccepted = false
        var versionAccepted = false
        var sessionKey = ""
        var ecdhPublicKey = Data()
        var ecdhSignature = Data()
        var reader2 = PSProtobuf.Reader(payload)
        while !reader2.isAtEnd {
            let field = try reader2.nextField()
            switch (field.field, field.wireType) {
            case (1, .varint): serverVersion = UInt32(try PSProtobuf.readVarint(field.value ?? Data()))
            case (2, .varint): token = UInt32(try PSProtobuf.readVarint(field.value ?? Data()))
            case (3, .varint): encryptedKeyAccepted = try PSProtobuf.readVarint(field.value ?? Data()) != 0
            case (4, .varint): versionAccepted = try PSProtobuf.readVarint(field.value ?? Data()) != 0
            case (5, .lengthDelimited): sessionKey = String(data: field.value ?? Data(), encoding: .utf8) ?? ""
            case (8, .lengthDelimited): ecdhPublicKey = field.value ?? Data()
            case (9, .lengthDelimited): ecdhSignature = field.value ?? Data()
            default: break
            }
        }
        return PSTakionBang(
            serverVersion: serverVersion,
            token: token,
            encryptedKeyAccepted: encryptedKeyAccepted,
            versionAccepted: versionAccepted,
            sessionKey: sessionKey,
            ecdhPublicKey: ecdhPublicKey,
            ecdhSignature: ecdhSignature
        )
    }

    static func decodeStreamInfo(_ data: Data) throws -> PSTakionStreamInfo {
        var reader = PSProtobuf.Reader(data)
        var messageType: UInt32?
        var payload: Data?
        while !reader.isAtEnd {
            let field = try reader.nextField()
            if field.field == 1, field.wireType == .varint, let raw = field.value {
                messageType = UInt32(try PSProtobuf.readVarint(raw))
            } else if field.field == streamInfoPayloadField, field.wireType == .lengthDelimited {
                payload = field.value
            }
        }
        guard messageType == PSTakionMessageType.streamInfo.rawValue else {
            throw PSStreamError.protocolViolation("Takion expected a STREAMINFO payload.")
        }
        guard let payload else {
            throw PSStreamError.protocolViolation("Takion STREAMINFO payload is missing.")
        }

        var resolutions: [PSTakionStreamInfo.Resolution] = []
        var audioHeader = Data()
        var reader2 = PSProtobuf.Reader(payload)
        while !reader2.isAtEnd {
            let field = try reader2.nextField()
            switch (field.field, field.wireType) {
            case (1, .lengthDelimited):
                if let resolutionData = field.value, let resolution = try decodeResolution(resolutionData) {
                    resolutions.append(resolution)
                }
            case (2, .lengthDelimited):
                audioHeader = field.value ?? Data()
            default:
                break
            }
        }
        return PSTakionStreamInfo(resolutions: resolutions, audioHeader: audioHeader)
    }

    private static func decodeResolution(_ data: Data) throws -> PSTakionStreamInfo.Resolution? {
        var width: UInt32 = 0
        var height: UInt32 = 0
        var header = Data()
        var reader = PSProtobuf.Reader(data)
        while !reader.isAtEnd {
            let field = try reader.nextField()
            switch (field.field, field.wireType) {
            case (1, .varint): width = UInt32(try PSProtobuf.readVarint(field.value ?? Data()))
            case (2, .varint): height = UInt32(try PSProtobuf.readVarint(field.value ?? Data()))
            case (3, .lengthDelimited): header = field.value ?? Data()
            default: break
            }
        }
        return PSTakionStreamInfo.Resolution(width: width, height: height, videoHeader: header)
    }

    static func messageType(_ data: Data) throws -> UInt32? {
        var reader = PSProtobuf.Reader(data)
        var type: UInt32?
        while !reader.isAtEnd {
            let field = try reader.nextField()
            if field.field == 1, field.wireType == .varint, let raw = field.value {
                type = UInt32(try PSProtobuf.readVarint(raw))
            }
        }
        return type
    }
}
