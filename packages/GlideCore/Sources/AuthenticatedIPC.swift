import Foundation

/// Versioned, typed, authenticated local IPC envelope (Section 4 & 18).
public struct GlideIPCRequest: Codable, Sendable, Equatable {
    public let protocolVersion: String
    public let requestId: String
    public let authToken: String
    public let method: String
    public let params: [String: String]

    public init(
        protocolVersion: String = GlideIPCRouter.supportedProtocolVersion,
        requestId: String = UUID().uuidString,
        authToken: String,
        method: String,
        params: [String: String] = [:]
    ) {
        self.protocolVersion = protocolVersion
        self.requestId = requestId
        self.authToken = authToken
        self.method = method
        self.params = params
    }
}

public struct GlideIPCResponse: Codable, Sendable, Equatable {
    public let protocolVersion: String
    public let requestId: String
    public let ok: Bool
    public let result: [String: String]
    public let errorCode: String?
    public let errorMessage: String?

    public init(
        protocolVersion: String = GlideIPCRouter.supportedProtocolVersion,
        requestId: String,
        ok: Bool,
        result: [String: String] = [:],
        errorCode: String? = nil,
        errorMessage: String? = nil
    ) {
        self.protocolVersion = protocolVersion
        self.requestId = requestId
        self.ok = ok
        self.result = result
        self.errorCode = errorCode
        self.errorMessage = errorMessage
    }
}

/// Authenticated, version-checked local IPC dispatcher suitable for XPC / Unix domain sockets / stdio JSON-RPC.
public actor GlideIPCRouter {
    public static let supportedProtocolVersion = "1.0.0"
    private let expectedToken: String
    private var handlers: [String: @Sendable ([String: String]) async throws -> [String: String]] = [:]

    public init(sessionToken: String = GlideIPCRouter.generateSessionToken()) {
        self.expectedToken = sessionToken
    }

    public func currentSessionToken() -> String {
        expectedToken
    }

    public func register(method: String, handler: @escaping @Sendable ([String: String]) async throws -> [String: String]) {
        handlers[method] = handler
    }

    /// Dispatches a JSON-encoded IPC request with constant-time token comparison and strict version validation.
    public func handleJSON(_ jsonData: Data) async -> Data {
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()

        guard let request = try? decoder.decode(GlideIPCRequest.self, from: jsonData) else {
            let err = GlideIPCResponse(requestId: "unknown", ok: false, errorCode: "invalid_json", errorMessage: "Malformed IPC JSON request.")
            return (try? encoder.encode(err)) ?? Data()
        }

        let response = await dispatch(request)
        return (try? encoder.encode(response)) ?? Data()
    }

    public func dispatch(_ request: GlideIPCRequest) async -> GlideIPCResponse {
        guard request.protocolVersion == Self.supportedProtocolVersion else {
            return GlideIPCResponse(
                requestId: request.requestId,
                ok: false,
                errorCode: "unsupported_protocol_version",
                errorMessage: "Expected protocol \(Self.supportedProtocolVersion), got \(request.protocolVersion)."
            )
        }
        guard Self.constantTimeEquals(request.authToken, expectedToken) else {
            return GlideIPCResponse(
                requestId: request.requestId,
                ok: false,
                errorCode: "unauthorized",
                errorMessage: "Invalid local IPC authentication token."
            )
        }
        guard let handler = handlers[request.method] else {
            return GlideIPCResponse(
                requestId: request.requestId,
                ok: false,
                errorCode: "method_not_found",
                errorMessage: "Unknown IPC method '\(request.method)'."
            )
        }
        do {
            let out = try await handler(request.params)
            return GlideIPCResponse(requestId: request.requestId, ok: true, result: out)
        } catch {
            return GlideIPCResponse(
                requestId: request.requestId,
                ok: false,
                errorCode: "execution_error",
                errorMessage: error.localizedDescription
            )
        }
    }

    public static func generateSessionToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        for i in 0..<bytes.count {
            bytes[i] = UInt8.random(in: 0...255)
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let ab = Array(a.utf8)
        let bb = Array(b.utf8)
        guard ab.count == bb.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<ab.count {
            diff |= ab[i] ^ bb[i]
        }
        return diff == 0
    }
}
