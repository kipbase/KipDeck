import Foundation

/// Minimal HTTP transport seam so `PSNAuthClient` can be tested without networking.
public struct PSHTTPResponse: Sendable {
    public let data: Data
    public let statusCode: Int
    public let headers: [String: String]

    public init(data: Data, statusCode: Int, headers: [String: String] = [:]) {
        self.data = data
        self.statusCode = statusCode
        self.headers = headers
    }
}

public protocol PSHTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> PSHTTPResponse
}

public struct URLSessionPSHTTPTransport: PSHTTPTransport {
    public init() {}

    public func send(_ request: URLRequest) async throws -> PSHTTPResponse {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw PSNAuthError.invalidResponse
        }
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            headers[String(describing: key)] = String(describing: value)
        }
        return PSHTTPResponse(data: data, statusCode: http.statusCode, headers: headers)
    }
}