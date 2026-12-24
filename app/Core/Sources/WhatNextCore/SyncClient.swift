import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct Connection: Codable, Sendable, Equatable {
    public var url: URL
    public var token: String

    public init(url: URL, token: String) {
        self.url = url
        self.token = token
    }

    /// Accept "todo.example.com" as typed. Plain http is only for a server on this machine.
    public static func normalize(_ address: String) -> URL? {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text), let host = url.host, !host.isEmpty else { return nil }
        let local = host == "localhost" || host == "127.0.0.1"
        return url.scheme == "https" || (url.scheme == "http" && local) ? url : nil
    }
}

public enum SyncError: Error, Equatable, LocalizedError {
    case signedOut
    case server(status: Int, message: String)
    case notWhatNext

    public var errorDescription: String? {
        switch self {
        case .signedOut: return "This device was disconnected from the server. Sign in again to keep syncing."
        case .server(_, let message): return message
        case .notWhatNext: return "There is no What Next server at this address."
        }
    }
}

public actor SyncClient {
    private let library: Library
    private let session: URLSession

    public init(library: Library) {
        self.library = library
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        session = URLSession(configuration: configuration)
    }

    public static func signIn(url: URL, password: String, device: String) async throws -> Connection {
        struct Reply: Decodable { var token: String }
        let body = try JSONEncoder().encode(["password": password, "device": device])
        let reply: Reply = try await send("login", body: body, url: url, token: nil, session: URLSession(configuration: .ephemeral))
        return Connection(url: url, token: reply.token)
    }

    public func signOut(_ connection: Connection) async {
        struct Nothing: Decodable {}
        let _: Nothing? = try? await SyncClient.send("logout", body: Data(), url: connection.url, token: connection.token, session: session)
    }

    public struct Outcome: Sendable {
        /// Ids whose content changed because of what the server sent
        public var changed: Set<String> = []
        /// Reasons the server gave for refusing changes
        public var rejected: [String] = []
    }

    private struct Request: Encodable {
        var epoch: String?
        var cursor: Int
        var changes: [Change]
    }

    private struct Response: Decodable {
        struct Rejection: Decodable { var id: String?; var reason: String }
        var epoch: String
        var cursor: Int
        var more: Bool
        var items: [Change]
        var rejected: [Rejection]
    }

    /// Exchange changes until both sides have everything.
    public func sync(_ connection: Connection) async throws -> Outcome {
        var outcome = Outcome()
        var restarted = false
        while true {
            let position = library.position
            let changes = try library.pendingChanges()
            let body = try JSONEncoder().encode(Request(epoch: position.epoch, cursor: position.cursor, changes: changes))
            let reply: Response
            do {
                reply = try await SyncClient.send("sync", body: body, url: connection.url, token: connection.token, session: session)
            } catch SyncError.server(409, let message) {
                if restarted { throw SyncError.server(status: 409, message: message) }
                restarted = true
                try library.restartSync()
                continue
            }
            let changed = try library.merge(sent: changes, incoming: reply.items, position: .init(epoch: reply.epoch, cursor: reply.cursor))
            outcome.changed.formUnion(changed)
            outcome.rejected += reply.rejected.map(\.reason)
            if !reply.more, try library.pendingChanges(limit: 1).isEmpty { return outcome }
        }
    }

    private struct Failure: Decodable {
        struct Detail: Decodable { var message: String }
        var error: Detail
    }

    private static func send<T: Decodable>(_ path: String, body: Data, url: URL, token: String?, session: URLSession) async throws -> T {
        var request = URLRequest(url: url.appendingPathComponent("api/v1/\(path)"))
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            guard let failure = try? JSONDecoder().decode(Failure.self, from: data) else { throw SyncError.notWhatNext }
            if status == 401, token != nil { throw SyncError.signedOut }
            throw SyncError.server(status: status, message: failure.error.message)
        }
        guard let value = try? JSONDecoder().decode(T.self, from: data) else { throw SyncError.notWhatNext }
        return value
    }
}
