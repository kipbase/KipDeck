import Darwin
import XCTest
@testable import PSKit

final class PSRemoteRegistrationTests: XCTestCase {
    // MARK: - Helpers

    private func rudpPacket(type: UInt16, data: Data, submessage: Data? = nil) -> Data {
        let size = UInt16(0xC000 | ((8 + data.count) & 0x0FFF))
        var out = Data()
        out.append(UInt8(size >> 8)); out.append(UInt8(size & 0xFF))
        out.append(contentsOf: [0x24, 0x4F, 0x24, 0x4F])
        out.append(UInt8(type >> 8)); out.append(UInt8(type & 0xFF))
        out.append(data)
        if let submessage { out.append(submessage) }
        return out
    }

    private func recvPacket(_ fd: Int32) -> Data {
        var buffer = [UInt8](repeating: 0, count: 4096)
        let n = recv(fd, &buffer, buffer.count, 0)
        return n > 0 ? Data(buffer[0..<n]) : Data()
    }

    private func parseType(_ raw: Data) -> UInt16 {
        UInt16(raw[6]) << 8 | UInt16(raw[7])
    }

    private func sendPacket(_ fd: Int32, _ data: Data) {
        _ = data.withUnsafeBytes { send(fd, $0.baseAddress, data.count, 0) }
    }

    // MARK: - RUDP

    func testRUDPExchangeHTTPOverSocketPair() throws {
        var fds: [Int32] = [0, 0]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_DGRAM, 0, &fds), 0)
        let clientFD = fds[0]
        let serverFD = fds[1]

        let requestBytes = Data("POST /sie/ps5/rp/sess/rgst HTTP/1.1\r\nHOST: 127.0.0.1\r\n\r\nPAYLOAD".utf8)
        let responseBytes = Data("HTTP/1.1 200 OK\r\nContent-Length: 4\r\n\r\nBODY".utf8)
        let serverDone = expectation(description: "fake RUDP peer")

        DispatchQueue.global().async {
            // INIT_REQUEST -> INIT_RESPONSE (data must be >= 8 bytes)
            let initReq = self.recvPacket(serverFD)
            XCTAssertEqual(self.parseType(initReq), 0x8030)
            let initData = Data([0xAA, 0xBB, 0xCC, 0xDD, 0x12, 0x34, 0x56, 0x78])
            self.sendPacket(serverFD, self.rudpPacket(type: 0xD000, data: initData))

            // COOKIE_REQUEST -> COOKIE_RESPONSE
            let cookieReq = self.recvPacket(serverFD)
            XCTAssertEqual(self.parseType(cookieReq), 0x9030)
            self.sendPacket(serverFD, self.rudpPacket(type: 0xA030, data: Data([0x00, 0x05])))

            // SESSION_MESSAGE -> reply with CTRL_MESSAGE containing HTTP response
            let session = self.recvPacket(serverFD)
            XCTAssertEqual(self.parseType(session), 0x2030)
            let subStart = 8 + 4
            XCTAssertEqual(self.parseType(Data(session[subStart...])), 0x0230)
            let subDataStart = subStart + 8
            let payload = Data(session[(subDataStart + 2)...])
            XCTAssertEqual(payload, requestBytes)

            var ctrlData = Data([0x00, 0x07])
            ctrlData.append(responseBytes)
            self.sendPacket(serverFD, self.rudpPacket(type: 0x0230, data: ctrlData))

            // ACK -> FINISH
            let ack = self.recvPacket(serverFD)
            XCTAssertEqual(self.parseType(ack), 0x2430)
            self.sendPacket(serverFD, self.rudpPacket(type: 0xC000, data: Data()))
            serverDone.fulfill()
        }

        let rudp = PSRUDPClient(fd: clientFD)
        defer { rudp.close() }
        let response = try rudp.exchangeHTTP(requestBytes)
        XCTAssertEqual(response, responseBytes)
        wait(for: [serverDone], timeout: 5)
        close(serverFD)
    }

    func testRUDPParseMasksLengthAndReportsRemoteCounter() throws {
        let raw = rudpPacket(type: 0x0230, data: Data([0x00, 0x09, 0x41, 0x42]))
        let message = try PSRUDPClient.parse(raw)
        XCTAssertEqual(message.type, 0x0230)
        XCTAssertEqual(message.remoteCounter, 10)
        XCTAssertEqual(message.data, Data([0x00, 0x09, 0x41, 0x42]))
        XCTAssertEqual(message.payload, Data([0x41, 0x42]))
    }

    // MARK: - STUN

    func testSTUNXorMappedAddressParsing() {
        let transaction = Data((0..<12).map { UInt8($0) })
        var buffer = [UInt8](repeating: 0, count: 20 + 12)
        buffer[0] = 0x01; buffer[1] = 0x01
        buffer[2] = 0x00; buffer[3] = 0x0C
        buffer[4] = 0x21; buffer[5] = 0x12; buffer[6] = 0xA4; buffer[7] = 0x42
        buffer.replaceSubrange(8..<20, with: transaction)
        // XOR-MAPPED-ADDRESS attribute
        buffer[20] = 0x00; buffer[21] = 0x20
        buffer[22] = 0x00; buffer[23] = 0x08
        buffer[24] = 0x00
        buffer[25] = 0x01 // IPv4
        let port: UInt16 = 0x1234
        let xPort = port ^ 0x2112
        buffer[26] = UInt8(xPort >> 8); buffer[27] = UInt8(xPort & 0xFF)
        let ip: UInt32 = 0x01020304
        let xIP = ip ^ 0x2112A442
        buffer[28] = UInt8((xIP >> 24) & 0xFF); buffer[29] = UInt8((xIP >> 16) & 0xFF)
        buffer[30] = UInt8((xIP >> 8) & 0xFF); buffer[31] = UInt8(xIP & 0xFF)

        let mapping = PSStunClient.parseMapping(buffer: buffer, count: buffer.count, transaction: transaction)
        XCTAssertEqual(mapping?.address, "1.2.3.4")
        XCTAssertEqual(mapping?.port, port)
    }

    // MARK: - PSN Crypt / Registration

    func testPSNRegistrationPayloadRoundTrip() throws {
        let accountID = try XCTUnwrap(PSNAccountID(userID: 0x0102030405060708))
        let customData1 = Data((0..<16).map { UInt8($0 + 1) })
        let data1 = Data((0..<16).map { UInt8(0xA0 + $0) })
        let data2 = Data((0..<16).map { UInt8(0x50 + $0) })
        let ambassador = Data((0..<16).map { UInt8(0x10 + $0) })

        let result = try PSRegistrationProtocol.makePSNPayload(
            accountID: accountID,
            customData1: customData1,
            data1: data1,
            data2: data2,
            ambassador: ambassador
        )
        XCTAssertEqual(result.payload.count > PSRegistrationProtocol.payloadPrefixLength, true)
        let aeropause = [UInt8](try result.crypt.aeropausePSN(key1Offset: Int(result.payload[0] >> 3)))
        XCTAssertEqual(Data(result.payload[0xC7..<0xCF]), Data(aeropause[8..<16]))
        XCTAssertEqual(Data(result.payload[0x191..<0x199]), Data(aeropause[0..<8]))

        let encryptedInner = Data(result.payload[PSRegistrationProtocol.payloadPrefixLength...])
        let decrypted = try result.crypt.decrypt(encryptedInner, counter: 0)
        let text = try XCTUnwrap(String(data: decrypted, encoding: .utf8))
        XCTAssertTrue(text.contains("Client-Type: \(PSRegistrationProtocol.clientTypePS5)\r\n"))
        XCTAssertTrue(text.contains("Np-AccountId: \(accountID.base64)\r\n"))
    }

    func testPSNRegistrationResponseDecryptsHostCredentials() throws {
        let accountID = try XCTUnwrap(PSNAccountID(userID: 42))
        let customData1 = Data(repeating: 0x11, count: 16)
        let data1 = Data(repeating: 0x22, count: 16)
        let data2 = Data(repeating: 0x33, count: 16)
        let payload = try PSRegistrationProtocol.makePSNPayload(
            accountID: accountID,
            customData1: customData1,
            data1: data1,
            data2: data2
        )
        let plaintext = Data((
            "PS5-RegistKey: 00112233445566778899AABBCCDDEEFF\r\n"
            + "RP-Key: 102132435465768798A9BACBDCEDFE0F\r\n"
            + "PS5-Mac: AABBCCDDEEFF\r\n"
            + "RP-KeyType: 0x01\r\n"
            + "PS5-Nickname: Living Room PS5\r\n"
        ).utf8)
        let encrypted = try payload.crypt.encrypt(plaintext, counter: 0)
        let response = Data("HTTP/1.1 200 OK\r\nContent-Length: \(encrypted.count)\r\n\r\n".utf8) + encrypted
        let split = try XCTUnwrap(PSRegistrationProtocol.splitHTTPResponse(response))
        let head = try XCTUnwrap(PSRegistrationProtocol.parseHTTPResponseHead(split.head))
        let host = try PSRegistrationProtocol.parseResponse(
            statusCode: head.statusCode,
            headers: head.headers,
            body: Data(split.body.prefix(Int(head.headers["content-length"] ?? "0") ?? 0)),
            crypt: payload.crypt,
            consolePin: 0
        )
        XCTAssertEqual(host.serverMAC, "AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(host.serverNickname, "Living Room PS5")
        XCTAssertEqual(host.registrationKey, Data([0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88, 0x99, 0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF]))
        XCTAssertEqual(host.hostKey, Data([0x10, 0x21, 0x32, 0x43, 0x54, 0x65, 0x76, 0x87, 0x98, 0xA9, 0xBA, 0xCB, 0xDC, 0xED, 0xFE, 0x0F]))
        XCTAssertEqual(host.keyType, 1)
    }

    // MARK: - PSN session message parsing

    func testParseSessionMessageWithMissingLocalPeerAddr() throws {
        let inner = #"{"action":"OFFER","reqId":77,"error":0,"connRequest":{"sid":123,"peerSid":456,"skey":"AAAAAAAAAAAAAAAAAAAAAA==","natType":2,"candidate":[{"type":"STUN","addr":"203.0.113.9","mappedAddr":"0.0.0.0","port":4000,"mappedPort":0}],"defaultRouteMacAddr":"","localPeerAddr":,"localHashedId":"AQIDBAUGBwgJCgsMDQ4PEA=="}}"#
        let payload = "ver=1.0, type=text, body=" + inner
        let message = try PSHolePunchSession.parseSessionMessage(payload)
        XCTAssertEqual(message.action, "OFFER")
        XCTAssertEqual(message.reqID, 77)
        XCTAssertEqual(message.connRequest?.sid, 123)
        XCTAssertEqual(message.connRequest?.peerSid, 456)
        XCTAssertEqual(message.connRequest?.candidates.first?.addr, "203.0.113.9")
        XCTAssertEqual(message.connRequest?.candidates.first?.port, 4000)
        XCTAssertEqual(message.connRequest?.hashedID, Data([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16]))
    }
}
