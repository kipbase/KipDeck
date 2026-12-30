import Foundation
#if canImport(Darwin)
import Darwin
#endif

private final class PSOneShotContinuation<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?

    init(_ continuation: CheckedContinuation<T, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: T) {
        lock.lock()
        let continuation = continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(returning: value)
    }
}

private final class PSOneShotThrowingContinuation<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?

    init(_ continuation: CheckedContinuation<T, Error>) {
        self.continuation = continuation
    }

    func resume(returning value: T) {
        lock.lock()
        let continuation = continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(returning: value)
    }

    func resume(throwing error: Error) {
        lock.lock()
        let continuation = continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(throwing: error)
    }
}

private func holePunchLog(_ message: String) {
    guard ProcessInfo.processInfo.environment["KIPDECK_PSN_DEBUG"] == "1" else { return }
    let line = "\(Date().timeIntervalSince1970) [holepunch] \(message)\n"
    let url = URL(fileURLWithPath: "/tmp/kipdeck-holepunch.log")
    if let data = line.data(using: .utf8) {
        if let handle = try? FileHandle(forWritingTo: url) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }
}

public enum PSHolePunchError: Error, LocalizedError, Equatable, Sendable {
    case invalidAccount
    case invalidDeviceID
    case network(String)
    case httpStatus(Int, String)
    case invalidResponse(String)
    case timeout(String)
    case cancelled
    case noCandidates

    public var errorDescription: String? {
        switch self {
        case .invalidAccount: return "PSN 账号信息不完整，请重新登录。"
        case .invalidDeviceID: return "主机的 PSN 设备识别码无效。"
        case .network(let detail): return "PSN 网络错误：\(detail)"
        case .httpStatus(let status, let body):
            let snippet = body.prefix(160)
            return "PSN 服务返回 HTTP \(status)\(snippet.isEmpty ? "" : "：\(snippet)")"
        case .invalidResponse(let detail): return "PSN 返回了无法解析的数据：\(detail)"
        case .timeout(let detail): return "PSN 远程连接超时：\(detail)"
        case .cancelled: return "PSN 远程连接已取消。"
        case .noCandidates: return "无法与主机建立 P2P 连接，请检查网络后重试。"
        }
    }
}

struct PSCandidate: Sendable, Equatable {
    var type: String
    var addr: String
    var mappedAddr: String
    var port: UInt16
    var mappedPort: UInt16

    var jsonObject: [String: Any] {
        [
            "type": type,
            "addr": addr,
            "mappedAddr": mappedAddr,
            "port": Int(port),
            "mappedPort": Int(mappedPort)
        ]
    }

    init(type: String, addr: String, mappedAddr: String = "0.0.0.0", port: UInt16, mappedPort: UInt16 = 0) {
        self.type = type
        self.addr = addr
        self.mappedAddr = mappedAddr
        self.port = port
        self.mappedPort = mappedPort
    }

    init?(json: [String: Any]) {
        guard let type = json["type"] as? String, let addr = json["addr"] as? String else { return nil }
        let mappedAddr = json["mappedAddr"] as? String ?? "0.0.0.0"
        let port = (json["port"] as? NSNumber)?.uint16Value ?? 0
        let mappedPort = (json["mappedPort"] as? NSNumber)?.uint16Value ?? 0
        self.init(type: type, addr: addr, mappedAddr: mappedAddr, port: port, mappedPort: mappedPort)
    }
}

struct PSConnectionRequest: Sendable {
    var sid: Int
    var peerSid: Int
    var hashedID: Data
    var candidates: [PSCandidate]
}

struct PSSessionMessagePayload: Sendable {
    var action: String
    var reqID: Int
    var error: Int
    var connRequest: PSConnectionRequest?

    enum Action: String {
        case offer = "OFFER"
        case accept = "ACCEPT"
        case result = "RESULT"
        case terminate = "TERMINATE"
    }
}

/// Result of establishing a PSN hole-punched control connection. The caller
/// owns `fd` and must close it.
struct PSHolePunchConnection: @unchecked Sendable {
    let fd: Int32
    let localIP: String
    let accountID: PSNAccountID
    let customData1: Data
    let data1: Data
    let data2: Data
}

private final class PSNotificationQueue: @unchecked Sendable {
    private let lock = NSLock()
    private var notifications: [(type: String, json: [String: Any])] = []

    func append(type: String, json: [String: Any]) {
        lock.lock()
        notifications.append((type, json))
        lock.unlock()
    }

    func pop(types: Set<String>) -> [String: Any]? {
        lock.lock()
        defer { lock.unlock() }
        guard let index = notifications.firstIndex(where: { types.contains($0.type) }) else { return nil }
        return notifications.remove(at: index).json
    }
}

/// Pure Swift port of Chiaki-ng's PSN Remote Play hole-punching session
/// negotiation (create/start/offer/candidate probe). Only the control channel
/// needed for pinless remote registration is implemented here.
final class PSHolePunchSession: @unchecked Sendable {
    private static let createURL = "https://web.np.playstation.com/api/sessionManager/v1/remotePlaySessions"
    private static let viewURL = "https://web.np.playstation.com/api/sessionManager/v1/remotePlaySessions?view=v1.0"
    private static let commandsURL = "https://web.np.playstation.com/api/cloudAssistedNavigation/v2/users/me/commands"
    private static let wsFQDNURL = "https://mobile-pushcl.np.communication.playstation.net/np/serveraddr?version=2.1&fields=keepAliveStatus&keepAliveStatusType=3"

    private let accessToken: String
    private let accountID: PSNAccountID
    private let numericAccountID: Int64
    private let consoleDUIDHex: String
    private let consoleDUIDBytes: Data
    private let transport: any PSHTTPTransport
    private let stunServers: [PSStunServer]
    private let wsFQDNOverride: String?

    private let queue = PSNotificationQueue()
    private let stateLock = NSLock()

    private func withStateLock<T>(_ body: () -> T) -> T {
        stateLock.lock()
        defer { stateLock.unlock() }
        return body()
    }
    private var wsTask: URLSessionWebSocketTask?
    private var wsSession: URLSession?
    private var receiveTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private var wsClosedError: Error?

    private var sessionID = ""
    private var pushContextID = ""
    private var wsFQDN = ""
    private var data1 = Data()
    private var data2 = Data()
    private var customData1 = Data()
    private var consoleJoined = false

    private var sidLocal: UInt32 = 0
    private var sidConsole: UInt32 = 0
    private var hashedIDLocal = Data()
    private var hashedIDConsole = Data()
    private var ctrlFD: Int32 = -1
    private var ctrlAddr = sockaddr_in()
    private var localCandidates: [PSCandidate] = []
    private var selectedCandidate: PSCandidate?
    private var selectedCandidateOverride: PSCandidate?
    private var clientLocalIP = ""
    private var reqIDCounter: Int = 1

    init(
        accessToken: String,
        accountID: PSNAccountID,
        consoleDUID: String,
        transport: any PSHTTPTransport = URLSessionPSHTTPTransport(),
        stunServers: [PSStunServer] = PSStunServer.builtIn,
        wsFQDNOverride: String? = nil
    ) throws {
        guard let numeric = accountID.userID, let signed = Int64(exactly: numeric) else {
            throw PSHolePunchError.invalidAccount
        }
        guard consoleDUID.count == 64, let bytes = Self.hexBytes(consoleDUID), bytes.count == 32 else {
            throw PSHolePunchError.invalidDeviceID
        }
        self.accessToken = accessToken
        self.accountID = accountID
        self.numericAccountID = signed
        self.consoleDUIDHex = consoleDUID.lowercased()
        self.consoleDUIDBytes = bytes
        self.transport = transport
        self.stunServers = stunServers
        self.wsFQDNOverride = wsFQDNOverride
    }

    deinit {
        close()
    }

    func close() {
        receiveTask?.cancel()
        pingTask?.cancel()
        receiveTask = nil
        pingTask = nil
        wsTask?.cancel(with: .goingAway, reason: nil)
        wsTask = nil
        wsSession?.invalidateAndCancel()
        wsSession = nil
        withStateLock {
            if ctrlFD >= 0 {
                Darwin.close(ctrlFD)
                ctrlFD = -1
            }
        }
    }

    /// Establishes the control P2P connection and transfers ownership of its
    /// connected UDP socket to the returned value.
    func connect() async throws -> PSHolePunchConnection {
        withStateLock {
            data1 = Self.randomBytes(16)
            data2 = Self.randomBytes(16)
            // Chiaki stores sid_local as uint16 and local hashed id as 20 bytes.
            sidLocal = UInt32(UInt16.random(in: 1...UInt16.max))
            hashedIDLocal = Self.randomBytes(20)
        }

        // Prepare the local UDP socket and candidate list before starting the
        // console session, matching Chiaki-ng's create_offer ordering.
        try prepareLocalOffer()

        clientLocalIP = PSNetworkAddress.localIPv4() ?? "10.0.2.15"
        wsFQDN = try await fetchWebSocketFQDN()
        try await openWebSocket()
        holePunchLog("session create POST")
        try await httpCreateSession()
        holePunchLog("session created \(sessionID), waiting for create notifications")
        try await waitForSessionCreated()
        holePunchLog("create notifications done, starting session")
        try await httpStartSession()
        holePunchLog("session started, waiting for console join/customData1")
        try await waitForSessionReady()
        holePunchLog("session ready, punching holes")
        try await punchHoles()

        let fd = withStateLock {
            let value = ctrlFD
            ctrlFD = -1
            return value
        }
        guard fd >= 0 else { throw PSHolePunchError.noCandidates }
        return PSHolePunchConnection(fd: fd, localIP: clientLocalIP, accountID: accountID, customData1: customData1, data1: data1, data2: data2)
    }

    // MARK: - HTTP API

    private func headers(sessionID: String? = nil) -> [String: String] {
        var result: [String: String] = [
            "Authorization": "Bearer \(accessToken)",
            "Accept-Language": "jp",
            "Content-Type": "application/json"
        ]
        _ = sessionID
        return result
    }

    private func perform(_ request: URLRequest) async throws -> (status: Int, data: Data) {
        do {
            holePunchLog("HTTP \(request.httpMethod ?? "GET") \(request.url?.absoluteString ?? "")")
            let response = try await transport.send(request)
            holePunchLog("HTTP \(response.statusCode) \(request.url?.path ?? "")")
            return (response.statusCode, response.data)
        } catch let error as PSHolePunchError {
            throw error
        } catch {
            throw PSHolePunchError.network(error.localizedDescription)
        }
    }

    private func fetchWebSocketFQDN() async throws -> String {
        if let override = wsFQDNOverride, !override.isEmpty { return override }
        guard let url = URL(string: Self.wsFQDNURL) else { throw PSHolePunchError.invalidResponse("serveraddr URL") }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "GET"
        for (k, v) in headers() { request.setValue(v, forHTTPHeaderField: k) }
        let (status, data) = try await perform(request)
        guard (200..<300).contains(status) else {
            throw PSHolePunchError.httpStatus(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let fqdn = json["fqdn"] as? String, !fqdn.isEmpty else {
            throw PSHolePunchError.invalidResponse("serveraddr 缺少 fqdn")
        }
        return fqdn
    }

    private func httpCreateSession() async throws {
        guard let url = URL(string: Self.createURL) else { throw PSHolePunchError.invalidResponse("create URL") }
        pushContextID = UUID().uuidString.lowercased()
        let body: [String: Any] = [
            "remotePlaySessions": [[
                "members": [[
                    "accountId": "me",
                    "deviceUniqueId": "me",
                    "platform": "me",
                    "pushContexts": [["pushContextId": pushContextID]]
                ]]
            ]]
        ]
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        for (k, v) in headers() { request.setValue(v, forHTTPHeaderField: k) }
        let (status, data) = try await perform(request)
        guard (200..<300).contains(status) else {
            throw PSHolePunchError.httpStatus(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sessions = json["remotePlaySessions"] as? [[String: Any]],
              let first = sessions.first,
              let id = first["sessionId"] as? String, !id.isEmpty else {
            throw PSHolePunchError.invalidResponse("创建 remotePlaySession 失败")
        }
        sessionID = id.lowercased()
    }

    private func httpStartSession() async throws {
        guard let url = URL(string: Self.commandsURL) else { throw PSHolePunchError.invalidResponse("commands URL") }
        let initialParams: [String: Any] = [
            "accountId": numericAccountID,
            "roomId": 0,
            "sessionId": sessionID,
            "clientType": "Windows",
            "data1": data1.base64EncodedString(),
            "data2": data2.base64EncodedString()
        ]
        let initialParamsString = String(decoding: try JSONSerialization.data(withJSONObject: initialParams), as: UTF8.self)
        let body: [String: Any] = [
            "commandDetail": [
                "commandType": "remotePlay",
                "duid": consoleDUIDHex,
                "messageDestination": "SQS",
                "parameters": ["initialParams": initialParamsString],
                "platform": "PS5"
            ]
        ]
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        for (k, v) in headers(sessionID: sessionID) { request.setValue(v, forHTTPHeaderField: k) }
        let (status, data) = try await perform(request)
        guard (200..<300).contains(status) else {
            throw PSHolePunchError.httpStatus(status, String(data: data, encoding: .utf8) ?? "")
        }
    }

    private func httpSendSessionMessage(action: String, reqID: Int, error: Int = 0, connRequest: [String: Any]? = nil) async throws {
        guard let url = URL(string: "https://web.np.playstation.com/api/sessionManager/v1/remotePlaySessions/\(sessionID)/sessionMessage") else {
            throw PSHolePunchError.invalidResponse("sessionMessage URL")
        }
        var message: [String: Any] = [
            "action": action,
            "reqId": reqID,
            "error": error,
            "connRequest": connRequest ?? [:]
        ]
        holePunchLog("send session message \(action) reqId=\(reqID)")
        // Short messages have an empty connRequest object.
        if connRequest == nil { message["connRequest"] = [String: Any]() }
        let messageData = try JSONSerialization.data(withJSONObject: message, options: [.sortedKeys])
        let messageString = String(decoding: messageData, as: UTF8.self)
        holePunchLog("session message body: \(messageString.prefix(1200))")
        let payload = "ver=1.0, type=text, body=" + messageString
        let envelope: [String: Any] = [
            "channel": "remote_play:1",
            "payload": payload,
            "to": [[
                "accountId": String(numericAccountID),
                "deviceUniqueId": consoleDUIDHex,
                "platform": "PS5"
            ]]
        ]
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: envelope)
        for (k, v) in headers(sessionID: sessionID) { request.setValue(v, forHTTPHeaderField: k) }
        let (status, data) = try await perform(request)
        guard (200..<300).contains(status) else {
            throw PSHolePunchError.httpStatus(status, String(data: data, encoding: .utf8) ?? "")
        }
    }

    private func deleteSession() async {
        guard !sessionID.isEmpty,
              let url = URL(string: "https://web.np.playstation.com/api/sessionManager/v1/remotePlaySessions/\(sessionID)/members/me") else { return }
        var request = URLRequest(url: url, timeoutInterval: 5)
        request.httpMethod = "DELETE"
        for (k, v) in headers(sessionID: sessionID) { request.setValue(v, forHTTPHeaderField: k) }
        _ = try? await perform(request)
    }

    // MARK: - WebSocket notifications

    private func openWebSocket() async throws {
        guard let url = URL(string: "wss://\(wsFQDN)/np/pushNotification") else {
            throw PSHolePunchError.invalidResponse("WebSocket URL")
        }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("np-pushpacket", forHTTPHeaderField: "Sec-WebSocket-Protocol")
        request.setValue("WebSocket++/0.8.2", forHTTPHeaderField: "User-Agent")
        request.setValue("REMOTE_PLAY", forHTTPHeaderField: "X-PSN-APP-TYPE")
        request.setValue("RemotePlay/1.0", forHTTPHeaderField: "X-PSN-APP-VER")
        request.setValue("3", forHTTPHeaderField: "X-PSN-KEEP-ALIVE-STATUS-TYPE")
        request.setValue("Windows/10.0", forHTTPHeaderField: "X-PSN-OS-VER")
        request.setValue("2.1", forHTTPHeaderField: "X-PSN-PROTOCOL-VERSION")
        request.setValue("false", forHTTPHeaderField: "X-PSN-RECONNECTION")

        holePunchLog("opening WebSocket wss://\(wsFQDN)/np/pushNotification")
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        let session = URLSession(configuration: config)
        let task = session.webSocketTask(with: request)
        wsSession = session
        wsTask = task
        task.resume()

        // A ping completion proves the WebSocket handshake completed and fails
        // quickly when the server rejects authentication.
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = PSOneShotThrowingContinuation<Void>(continuation)
            task.sendPing { error in
                if let error {
                    once.resume(throwing: PSHolePunchError.network(error.localizedDescription))
                } else {
                    once.resume(returning: ())
                }
            }
        }
        holePunchLog("WebSocket handshake/ping succeeded")

        receiveTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                do {
                    let message = try await task.receive()
                    let data: Data
                    switch message {
                    case .string(let text): data = Data(text.utf8)
                    case .data(let raw): data = raw
                    @unknown default: continue
                    }
                    self.enqueueNotification(data)
                } catch {
                    holePunchLog("WebSocket receive error: \(error.localizedDescription)")
                    if !Task.isCancelled {
                        self.withStateLock {
                            self.wsClosedError = PSHolePunchError.network(error.localizedDescription)
                        }
                    }
                    return
                }
            }
        }
        pingTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                if Task.isCancelled { return }
                let ok: Bool = await withCheckedContinuation { continuation in
                    let once = PSOneShotContinuation<Bool>(continuation)
                    task.sendPing { error in once.resume(error == nil) }
                }
                if !ok {
                    holePunchLog("WebSocket keepalive ping failed")
                    return
                }
            }
        }
    }

    private func enqueueNotification(_ data: Data) {
        let preview = String(decoding: data.prefix(600), as: UTF8.self)
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let json = object as? [String: Any],
              let type = json["dataType"] as? String else {
            holePunchLog("ignored WS frame (\(data.count) bytes): \(preview)")
            return
        }
        holePunchLog("notification \(type): \(preview)")
        queue.append(type: type, json: json)
    }

    private func waitForNotification(types: Set<String>, timeout: TimeInterval, stage: String = "") async throws -> [String: Any] {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let json = queue.pop(types: types) {
                return json
            }
            let closed = withStateLock { wsClosedError }
            if let closed { throw closed }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw PSHolePunchError.timeout(stage.isEmpty ? "等待 PSN 通知超时" : "等待 PSN 通知超时（\(stage)）")
    }

    private func waitForSessionCreated() async throws {
        let sessionType = "psn:sessionManager:sys:remotePlaySession:created"
        let memberType = "psn:sessionManager:sys:rps:members:created"
        var gotSession = false
        var gotMember = false
        let deadline = Date().addingTimeInterval(15)
        while !(gotSession && gotMember) {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { throw PSHolePunchError.timeout("等待 PSN 创建远程会话超时") }
            let notif = try await waitForNotification(types: [sessionType, memberType], timeout: remaining, stage: "创建会话")
            switch notif["dataType"] as? String {
            case sessionType: gotSession = true
            case memberType: gotMember = true
            default: break
            }
        }
    }

    private func waitForSessionReady() async throws {
        let memberType = "psn:sessionManager:sys:rps:members:created"
        let customType = "psn:sessionManager:sys:rps:customData1:updated"
        let deadline = Date().addingTimeInterval(30)
        while !(consoleJoined && !customData1.isEmpty) {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { throw PSHolePunchError.timeout("等待主机加入远程会话超时") }
            let notif = try await waitForNotification(types: [memberType, customType, "psn:sessionManager:sys:remotePlaySession:deleted"], timeout: remaining, stage: "等待主机加入")
            if (notif["dataType"] as? String) == "psn:sessionManager:sys:remotePlaySession:deleted" {
                throw PSHolePunchError.cancelled
            }
            let data = Self.pointer(notif, "body/data") as? [String: Any]
            if (notif["dataType"] as? String) == memberType {
                if let members = data?["members"] as? [[String: Any]],
                   let duid = members.first?["deviceUniqueId"] as? String,
                   duid.lowercased() == consoleDUIDHex {
                    consoleJoined = true
                }
            } else if (notif["dataType"] as? String) == customType {
                if let raw = data?["customData1"] as? String {
                    customData1 = try Self.decodeCustomData1(raw)
                }
            }
        }
    }

    // MARK: - Session messages

    private func nextReqID() -> Int {
        reqIDCounter += 1
        return reqIDCounter
    }

    private func waitForSessionMessage(actions: Set<String>, reqID: Int? = nil, timeout: TimeInterval) async throws -> PSSessionMessagePayload {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let notif = try await waitForNotification(
                types: ["psn:sessionManager:sys:rps:sessionMessage:created"],
                timeout: max(0.1, deadline.timeIntervalSinceNow),
                stage: "等待主机会话消息"
            )
            guard let raw = Self.pointer(notif, "body/data/sessionMessage/payload") as? String,
                  let message = try? Self.parseSessionMessage(raw) else { continue }
            if message.action == "TERMINATE" { throw PSHolePunchError.cancelled }
            if let reqID, message.reqID != reqID { continue }
            if !actions.contains(message.action) { continue }
            return message
        }
        throw PSHolePunchError.timeout("等待主机会话消息超时")
    }

    static func parseSessionMessage(_ payload: String) throws -> PSSessionMessagePayload {
        guard let bodyRange = payload.range(of: "body=") else {
            throw PSHolePunchError.invalidResponse("sessionMessage 缺少 body")
        }
        var body = String(payload[bodyRange.upperBound...])
        // Sony's own JSON sometimes leaves localPeerAddr without a value.
        if let keyRange = body.range(of: "\"localPeerAddr\":") {
            let after = keyRange.upperBound
            let rest = body[after...].trimmingCharacters(in: .whitespaces)
            if !rest.hasPrefix("{") {
                body.insert(contentsOf: "{}", at: keyRange.upperBound)
            }
        }
        guard let data = body.data(using: .utf8),
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let action = json["action"] as? String else {
            throw PSHolePunchError.invalidResponse("sessionMessage JSON 无效")
        }
        let reqID = (json["reqId"] as? NSNumber)?.intValue ?? 0
        let error = (json["error"] as? NSNumber)?.intValue ?? 0
        var connRequest: PSConnectionRequest?
        if let raw = json["connRequest"] as? [String: Any], !raw.isEmpty {
            let sid = (raw["sid"] as? NSNumber)?.intValue ?? 0
            let peerSid = (raw["peerSid"] as? NSNumber)?.intValue ?? 0
            let hashed = (raw["localHashedId"] as? String).flatMap { Data(base64Encoded: $0) } ?? Data()
            let candidateRaw = raw["candidate"] as? [[String: Any]] ?? []
            let candidates = candidateRaw.compactMap(PSCandidate.init(json:))
            connRequest = PSConnectionRequest(sid: sid, peerSid: peerSid, hashedID: hashed, candidates: candidates)
        }
        return PSSessionMessagePayload(action: action, reqID: reqID, error: error, connRequest: connRequest)
    }

    private func connectionRequestJSON(
        sid: UInt32,
        peerSid: UInt32,
        natType: Int,
        candidates: [PSCandidate],
        hashedID: Data,
        localPeerAddr: [String: Any]?
    ) -> [String: Any] {
        [
            "sid": Int(Int32(bitPattern: sid)),
            "peerSid": Int(Int32(bitPattern: peerSid)),
            "skey": Data(count: 16).base64EncodedString(),
            "natType": natType,
            "candidate": candidates.map(\.jsonObject),
            "defaultRouteMacAddr": "",
            "localPeerAddr": localPeerAddr ?? [String: Any](),
            "localHashedId": hashedID.base64EncodedString()
        ]
    }

    private func sendOurOffer() async throws -> Int {
        let consoleSID = withStateLock { sidConsole == 0 ? nil : sidConsole }
        guard let consoleSID else { throw PSHolePunchError.invalidResponse("主机未提供会话 ID") }

        let reqID = nextReqID()
        let peerAddr: [String: Any] = [
            "accountId": String(numericAccountID),
            "platform": "REMOTE_PLAY"
        ]
        let conn = connectionRequestJSON(
            sid: sidLocal,
            peerSid: consoleSID,
            natType: 2,
            candidates: localCandidates,
            hashedID: hashedIDLocal,
            localPeerAddr: peerAddr
        )
        try await httpSendSessionMessage(action: "OFFER", reqID: reqID, connRequest: conn)
        return reqID
    }

    private func sendAccept(selected: PSCandidate) async throws {
        let reqID = nextReqID()
        let peerAddr: [String: Any] = [
            "accountId": String(numericAccountID),
            "platform": "REMOTE_PLAY"
        ]
        let conn = connectionRequestJSON(
            sid: sidLocal,
            peerSid: sidConsole,
            natType: 0,
            candidates: [selected],
            hashedID: Data(),
            localPeerAddr: peerAddr
        )
        try await httpSendSessionMessage(action: "ACCEPT", reqID: reqID, connRequest: conn)
    }

    // MARK: - Hole punching

    private func punchHoles() async throws {
        // Console sends the initial OFFER after joining the session.
        let consoleOffer = try await waitForSessionMessage(actions: ["OFFER"], timeout: 30)
        guard let req = consoleOffer.connRequest, !req.candidates.isEmpty else {
            throw PSHolePunchError.noCandidates
        }
        sidConsole = UInt32(truncatingIfNeeded: req.sid)
        hashedIDConsole = req.hashedID
        // Acknowledge the console's OFFER.
        try await httpSendSessionMessage(action: "RESULT", reqID: consoleOffer.reqID, error: 0, connRequest: nil)

        let ourReqID = try await sendOurOffer()
        _ = try await waitForSessionMessage(actions: ["RESULT"], reqID: ourReqID, timeout: 30)

        // Probe the console's candidates on the single local UDP socket.
        let sock = try ensureControlSocket()
        let selected = try probeCandidates(consoleCandidates: req.candidates, socket: sock)
        // Chiaki keeps answering follow-up 88-byte probe requests for a short
        // window before and after ACCEPT; the console expects this before it
        // starts speaking RUDP on the control socket.
        drainProbeRequests(socket: sock, consoleCandidate: selected, timeoutMs: 1000)

        try await sendAccept(selected: selected)
        let acceptMessage = try await waitForSessionMessage(actions: ["ACCEPT"], timeout: 30)
        try await httpSendSessionMessage(action: "RESULT", reqID: acceptMessage.reqID, error: 0, connRequest: nil)
        drainProbeRequests(socket: sock, consoleCandidate: selected, timeoutMs: 1000)

        selectedCandidate = selected
        withStateLock { ctrlFD = sock }
        await deleteSession()
    }

    private func drainProbeRequests(socket: Int32, consoleCandidate: PSCandidate, timeoutMs: Int32 = 1000) {
        while true {
            var pfd = pollfd(fd: socket, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pfd, 1, timeoutMs)
            if ready <= 0 { return }
            var buffer = [UInt8](repeating: 0, count: 128)
            let n = Darwin.recv(socket, &buffer, buffer.count, 0)
            if n < 0 {
                if errno == EINTR { continue }
                return
            }
            guard n == 88 else { continue }
            let msgType = UInt32(buffer[0]) << 24 | UInt32(buffer[1]) << 16 | UInt32(buffer[2]) << 8 | UInt32(buffer[3])
            guard msgType == 0x06000000 else { continue }
            let response = Self.probePacket(
                type: 0x07000000,
                requestID: Data(buffer[0x4B..<0x50]),
                sidLocal: sidLocal,
                sidConsole: sidConsole,
                hashedLocal: hashedIDLocal,
                hashedConsole: hashedIDConsole,
                peerAddr: consoleCandidate
            )
            _ = response.withUnsafeBytes { raw in
                Darwin.send(socket, raw.baseAddress!, response.count, 0)
            }
            holePunchLog("answered follow-up console probe request")
        }
    }

    private func ensureControlSocket() throws -> Int32 {
        if ctrlFD >= 0 { return ctrlFD }
        let fd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { throw PSHolePunchError.network(String(cString: strerror(errno))) }
        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr = in_addr(s_addr: INADDR_ANY)
        addr.sin_port = 0
        let bindResult = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            let message = String(cString: strerror(errno))
            Darwin.close(fd)
            throw PSHolePunchError.network(message)
        }
        withStateLock { ctrlFD = fd }
        return fd
    }

    private func prepareLocalOffer() throws {
        let sock = try ensureControlSocket()
        guard let localPort = PSNetworkAddress.localUDPPort(socket: sock),
              let localIP = PSNetworkAddress.localIPv4() else {
            throw PSHolePunchError.network("无法获取本机局域网地址")
        }
        let discovered = PSStunClient.discover(socket: sock, servers: stunServers)
        var candidates: [PSCandidate] = []
        if let discovered {
            let stun = PSCandidate(type: "STUN", addr: discovered.mapping.address, port: discovered.mapping.port)
            candidates.append(stun)
            if discovered.increment != 0 {
                // Send several predicted ports so the console can try them.
                for index in 1...8 {
                    let delta = Int(discovered.increment) * index
                    let guessed = Int(discovered.mapping.port) + delta
                    let port = UInt16(((guessed - 1024) % 64511 + 64511) % 64511 + 1024)
                    candidates.append(PSCandidate(type: "STUN", addr: discovered.mapping.address, port: port))
                }
            }
            if discovered.mapping.port == localPort {
                // Identical local and mapped port: keep only STATIC + LOCAL.
                candidates = [
                    PSCandidate(type: "STATIC", addr: discovered.mapping.address, port: localPort),
                    PSCandidate(type: "LOCAL", addr: localIP, port: localPort)
                ]
            } else {
                candidates.append(PSCandidate(type: "STATIC", addr: discovered.mapping.address, port: localPort))
                candidates.append(PSCandidate(type: "LOCAL", addr: localIP, port: localPort))
            }
        } else {
            candidates.append(PSCandidate(type: "STATIC", addr: localIP, port: localPort))
            candidates.append(PSCandidate(type: "LOCAL", addr: localIP, port: localPort))
        }
        localCandidates = candidates
    }

    private func probeCandidates(consoleCandidates: [PSCandidate], socket: Int32) throws -> PSCandidate {
        var requestPackets: [Data] = []
        for _ in 0..<20 {
            let id = Self.randomBytes(5)
            requestPackets.append(Self.probePacket(type: 0x06000000, requestID: id, sidLocal: sidLocal, sidConsole: sidConsole, hashedLocal: hashedIDLocal, hashedConsole: hashedIDConsole))
        }
        // Send first probe to every IPv4 candidate.
        for candidate in consoleCandidates {
            guard let addr = Self.resolveIPv4(host: candidate.addr, port: candidate.port) else { continue }
            _ = requestPackets[0].withUnsafeBytes { raw in
                Self.sendTo(socket: socket, data: raw.baseAddress!, count: requestPackets[0].count, address: addr)
            }
        }

        let deadline = Date().addingTimeInterval(12)
        var attempts = 1
        var selected: (PSCandidate, sockaddr_in)?
        while Date() < deadline {
            var pfd = pollfd(fd: socket, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pfd, 1, 250)
            if ready < 0 {
                if errno == EINTR { continue }
                throw PSHolePunchError.network(String(cString: strerror(errno)))
            }
            if ready == 0 {
                if Date() > deadline { break }
                if attempts < 20 {
                    // Retransmit the next probe ID to all candidates.
                    for candidate in consoleCandidates {
                        guard let addr = Self.resolveIPv4(host: candidate.addr, port: candidate.port) else { continue }
                        let packet = requestPackets[attempts]
                        _ = packet.withUnsafeBytes { raw in
                            Self.sendTo(socket: socket, data: raw.baseAddress!, count: packet.count, address: addr)
                        }
                    }
                    attempts += 1
                }
                continue
            }
            var buffer = [UInt8](repeating: 0, count: 128)
            var from = sockaddr_in()
            var fromLength = socklen_t(MemoryLayout<sockaddr_in>.size)
            let received = withUnsafeMutablePointer(to: &from) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    Darwin.recvfrom(socket, &buffer, buffer.count, 0, sa, &fromLength)
                }
            }
            guard received == 88 else { continue }
            let msgType = UInt32(buffer[0]) << 24 | UInt32(buffer[1]) << 16 | UInt32(buffer[2]) << 8 | UInt32(buffer[3])
            if msgType == 0x06000000 {
                // Console is probing us: answer with the same request id.
                var response = Self.probePacket(type: 0x07000000, requestID: Data(buffer[0x4B..<0x50]), sidLocal: sidLocal, sidConsole: sidConsole, hashedLocal: hashedIDLocal, hashedConsole: hashedIDConsole)
                let consoleAddr = Self.ipString(from: from)
                if let consoleCand = consoleCandidates.first(where: { $0.addr == consoleAddr && $0.port == UInt16(bigEndian: from.sin_port) }) ?? consoleCandidates.first(where: { $0.addr == consoleAddr }) {
                    response = Self.probePacket(type: 0x07000000, requestID: Data(buffer[0x4B..<0x50]), sidLocal: sidLocal, sidConsole: sidConsole, hashedLocal: hashedIDLocal, hashedConsole: hashedIDConsole, peerAddr: consoleCand)
                }
                _ = response.withUnsafeBytes { raw in
                    withUnsafePointer(to: &from) { pointer in
                        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                            Darwin.sendto(socket, raw.baseAddress!, response.count, 0, sa, fromLength)
                        }
                    }
                }
                continue
            }
            guard msgType == 0x07000000 else { continue }
            let returnedID = Data(buffer[0x4B..<0x50])
            guard Self.matchesAnyRequestID(returnedID, packets: requestPackets.prefix(attempts)) else { continue }
            let host = Self.ipString(from: from)
            let port = UInt16(bigEndian: from.sin_port)
            let source = consoleCandidates.first(where: { $0.addr == host && $0.port == port })
                ?? PSCandidate(type: "DERIVED", addr: host, mappedAddr: "0.0.0.0", port: port, mappedPort: 0)
            selected = (source, from)
            break
        }
        guard let selected else { throw PSHolePunchError.noCandidates }

        // Switch the UDP socket to the selected peer so RUDP can use send/recv.
        var accepted = selected.0
        let localCandidate = localCandidates.last(where: { $0.type == "LOCAL" }) ?? localCandidates.last
        if selected.0.type == "LOCAL" || Self.isPrivateIPv4(selected.0.addr) {
            accepted.mappedAddr = localCandidate?.addr ?? clientLocalIP
            accepted.mappedPort = localCandidate?.port ?? UInt16(bigEndian: selected.1.sin_port)
        } else if let remoteCandidate = localCandidates.first {
            accepted.mappedAddr = remoteCandidate.addr
            accepted.mappedPort = remoteCandidate.port
        }
        selectedCandidateOverride = accepted

        var peer = selected.1
        let connectResult = withUnsafePointer(to: &peer) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.connect(socket, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connectResult == 0 else {
            throw PSHolePunchError.network(String(cString: strerror(errno)))
        }
        ctrlAddr = peer
        return selectedCandidateOverride ?? selected.0
    }

    private static func isPrivateIPv4(_ address: String) -> Bool {
        if address.hasPrefix("10.") || address.hasPrefix("192.168.") { return true }
        let parts = address.split(separator: ".")
        if parts.count == 4, parts[0] == "172", let second = Int(parts[1]), (16...31).contains(second) {
            return true
        }
        return false
    }

    private static func probePacket(
        type: UInt32,
        requestID: Data,
        sidLocal: UInt32,
        sidConsole: UInt32,
        hashedLocal: Data,
        hashedConsole: Data,
        peerAddr: PSCandidate? = nil
    ) -> Data {
        var packet = Data(count: 88)
        packet.replaceSubrange(0..<4, with: [UInt8((type >> 24) & 0xFF), UInt8((type >> 16) & 0xFF), UInt8((type >> 8) & 0xFF), UInt8(type & 0xFF)])
        if hashedLocal.count >= 20 { packet.replaceSubrange(0x04..<0x18, with: hashedLocal.prefix(20)) }
        if hashedConsole.count >= 20 { packet.replaceSubrange(0x24..<0x38, with: hashedConsole.prefix(20)) }
        var localBe = UInt16(bigEndian: UInt16(truncatingIfNeeded: sidLocal))
        var consoleBe = UInt16(bigEndian: UInt16(truncatingIfNeeded: sidConsole))
        packet.replaceSubrange(0x44..<0x46, with: withUnsafeBytes(of: &localBe) { Data($0) })
        packet.replaceSubrange(0x46..<0x48, with: withUnsafeBytes(of: &consoleBe) { Data($0) })
        packet.replaceSubrange(0x4B..<0x50, with: requestID.prefix(5))
        if type == 0x07000000, let peerAddr, let ip = IPv4Bytes(peerAddr.addr) {
            // Confirmation response shadows the peer address/port at 0x50/0x54.
            packet.replaceSubrange(0x50..<0x52, with: withUnsafeBytes(of: &localBe) { Data($0) })
            packet.replaceSubrange(0x52..<0x54, with: withUnsafeBytes(of: &consoleBe) { Data($0) })
            packet.replaceSubrange(0x54..<0x56, with: withUnsafeBytes(of: &localBe) { Data($0) })
            for i in 0..<4 { packet[0x50 + i] ^= ip[i] }
            let portBytes = [UInt8(peerAddr.port >> 8), UInt8(peerAddr.port & 0xFF)]
            for i in 0..<2 { packet[0x54 + i] ^= portBytes[i] }
        }
        return packet
    }

    private static func matchesAnyRequestID(_ value: Data, packets: ArraySlice<Data>) -> Bool {
        packets.contains { $0.count >= 0x50 && Data($0[0x4B..<0x50]) == value }
    }

    private static func resolveIPv4(host: String, port: UInt16) -> sockaddr_in? {
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_DGRAM
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &result) == 0, let first = result else { return nil }
        defer { freeaddrinfo(result) }
        guard first.pointee.ai_family == AF_INET, let addr = first.pointee.ai_addr else { return nil }
        return UnsafeRawPointer(addr).assumingMemoryBound(to: sockaddr_in.self).pointee
    }

    private static func sendTo(socket: Int32, data: UnsafeRawPointer, count: Int, address: sockaddr_in) -> Int {
        var addr = address
        return withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.sendto(socket, data, count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
    }

    private static func ipString(from address: sockaddr_in) -> String {
        var addr = address.sin_addr
        var output = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        inet_ntop(AF_INET, &addr, &output, socklen_t(INET_ADDRSTRLEN))
        return String(decoding: output.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private static func IPv4Bytes(_ string: String) -> [UInt8]? {
        var addr = in_addr()
        guard inet_pton(AF_INET, string, &addr) == 1 else { return nil }
        let value = UInt32(bigEndian: addr.s_addr)
        return [UInt8((value >> 24) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
    }

    // MARK: - Utilities

    private static func randomBytes(_ count: Int) -> Data {
        Data((0..<count).map { _ in UInt8.random(in: 0...255) })
    }

    private static func hexBytes(_ hex: String) -> Data? {
        guard hex.count.isMultiple(of: 2) else { return nil }
        var data = Data(capacity: hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            data.append(byte)
            index = next
        }
        return data
    }

    private static func decodeCustomData1(_ value: String) throws -> Data {
        guard let first = Data(base64Encoded: value), let second = Data(base64Encoded: first) else {
            throw PSHolePunchError.invalidResponse("customData1 解码失败")
        }
        guard second.count >= 16 else { throw PSHolePunchError.invalidResponse("customData1 长度不足") }
        return Data(second.prefix(16))
    }

    private static func pointer(_ json: [String: Any], _ path: String) -> Any? {
        var current: Any = json
        for component in path.split(separator: "/") {
            guard let dict = current as? [String: Any] else { return nil }
            guard let next = dict[String(component)] else { return nil }
            current = next
        }
        return current
    }
}
