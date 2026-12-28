import CryptoKit
import Foundation
import Network

/// Built-in 100% Offline Loopback HTTP Server using Apple's Network.framework.
/// Strictly binds to IPv4 loopback (127.0.0.1) so it is physically unreachable from LAN/Wi-Fi/Internet.
/// Supports GET bundle serving (/s/:id, /p/:token, /manage, /health) and
/// token-authenticated POST /api/local-sync from the user's default browser.
public final class LoopbackServer: @unchecked Sendable {
    private let store: LocalLinkStore
    private let queue = DispatchQueue(label: "com.foliocask.loopback.server", qos: .userInitiated)
    private var listener: NWListener?
    private let lock = NSLock()
    private var _port: UInt16 = 0
    private var _isRunning = false
    private var _onNotebooksSynced: (@Sendable ([NotebookItem]) -> Void)?

    /// A client that has not finished its request by then is disconnected.
    private static let requestTimeout: TimeInterval = 15

    public let syncToken: String
    public var onNotebooksSynced: (@Sendable ([NotebookItem]) -> Void)? {
        get { lock.withLock { _onNotebooksSynced } }
        set { lock.withLock { _onNotebooksSynced = newValue } }
    }

    public init(store: LocalLinkStore, syncToken: String = CryptoEngine.generatePrivateToken()) {
        self.store = store
        self.syncToken = syncToken
    }

    public var port: UInt16 {
        lock.lock()
        defer { lock.unlock() }
        return _port
    }

    public var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isRunning
    }

    public var baseURL: String {
        let p = port
        return p > 0 ? "http://127.0.0.1:\(p)" : "http://127.0.0.1:48291"
    }

    public func start(preferredPort: UInt16 = 48291, onReady: (@Sendable (UInt16) -> Void)? = nil) throws {
        stop()
        try listen(on: preferredPort, onReady: onReady)
    }

    private func listen(on preferredPort: UInt16, onReady: (@Sendable (UInt16) -> Void)?) throws {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let nwPort: NWEndpoint.Port = preferredPort == 0 ? .any : (NWEndpoint.Port(rawValue: preferredPort) ?? .any)
        // Strictly bind to 127.0.0.1 loopback only — never 0.0.0.0
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: nwPort)

        let newListener = try NWListener(using: params)
        newListener.stateUpdateHandler = { [weak self, weak newListener] state in
            // Ignore late events from a listener that stop() or a restart has already replaced.
            guard let self, let newListener, self.lock.withLock({ self.listener === newListener }) else { return }
            switch state {
            case .ready:
                let boundPort = newListener.port?.rawValue ?? preferredPort
                self.lock.lock()
                self._port = boundPort
                self._isRunning = true
                self.lock.unlock()
                onReady?(boundPort)
            case .failed:
                self.lock.withLock {
                    self._isRunning = false
                    self._port = 0
                    self.listener = nil
                }
                newListener.cancel()
                // Another process owns the preferred port: serve from any free loopback port instead.
                if preferredPort != 0 {
                    try? self.listen(on: 0, onReady: onReady)
                }
            case .cancelled:
                self.lock.withLock { self._isRunning = false }
            default:
                break
            }
        }

        newListener.newConnectionHandler = { [weak self] connection in
            self?.handleConnection(connection)
        }

        lock.withLock { listener = newListener }
        newListener.start(queue: queue)
    }

    public func stop() {
        let current = lock.withLock {
            defer {
                listener = nil
                _isRunning = false
                _port = 0
            }
            return listener
        }
        current?.cancel()
    }

    /// Pure request dispatcher (100% unit-testable without opening a socket).
    public func dispatchRequest(
        method: String,
        target: String,
        headers: [String: String],
        body: String
    ) -> LoopbackHTTPResponse {
        let upperMethod = method.uppercased()
        let origin = headers["origin"] ?? ""
        if let host = headers["host"], !HTTPRequestParser.isLoopbackHost(host) {
            return Self.errorResponse(status: 403, reason: "Forbidden")
        }
        let cors = LocalLinkStore.securityHeaders.merging(Self.localCORSHeaders(for: origin)) { $1 }

        if upperMethod == "OPTIONS" {
            return LoopbackHTTPResponse(
                statusCode: 204,
                reasonPhrase: "No Content",
                contentType: "text/plain; charset=utf-8",
                headers: cors,
                body: ""
            )
        }

        let comps = URLComponents(string: "http://127.0.0.1\(target)")
        let path = comps?.path ?? ""

        if path == "/api/local-sync" && upperMethod == "POST" {
            let queryToken = comps?.queryItems?.first(where: { $0.name == "token" })?.value ?? ""
            let headerToken = headers["x-foliocask-sync-token"] ?? ""
            let provided = headerToken.isEmpty ? queryToken : headerToken
            // Digest comparison is constant-time, unlike String ==.
            guard SHA256.hash(data: Data(provided.utf8)) == SHA256.hash(data: Data(syncToken.utf8)) else {
                return LoopbackHTTPResponse(
                    statusCode: 401,
                    reasonPhrase: "Unauthorized",
                    contentType: "application/json; charset=utf-8",
                    headers: cors,
                    body: #"{"error":"Invalid or missing local sync token."}"#
                )
            }
            do {
                let parsed = try GoogleNotebookSyncParser.parse(jsonString: body)
                onNotebooksSynced?(parsed)
                return LoopbackHTTPResponse(
                    statusCode: 200,
                    reasonPhrase: "OK",
                    contentType: "application/json; charset=utf-8",
                    headers: cors,
                    body: #"{"ok":true,"synced":\#(parsed.count)}"#
                )
            } catch {
                return LoopbackHTTPResponse(
                    statusCode: 400,
                    reasonPhrase: "Bad Request",
                    contentType: "application/json; charset=utf-8",
                    headers: cors,
                    body: #"{"error":"Invalid notebook JSON payload."}"#
                )
            }
        }

        return store.resolveForHTTP(
            method: upperMethod,
            rawTarget: target,
            acceptHeader: headers["accept"] ?? ""
        )
    }

    private static func localCORSHeaders(for origin: String) -> [String: String] {
        let allowed = origin == "https://notebook.google.com"
            || origin.hasPrefix("chrome-extension://")
            || (origin.hasPrefix("http://") && HTTPRequestParser.isLoopbackHost(String(origin.dropFirst(7))))
        guard allowed else { return [:] }
        return [
            "Access-Control-Allow-Origin": origin,
            "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
            "Access-Control-Allow-Headers": "Content-Type, X-Foliocask-Sync-Token",
            "Vary": "Origin"
        ]
    }

    private static func errorResponse(status: Int, reason: String) -> LoopbackHTTPResponse {
        LoopbackHTTPResponse(
            statusCode: status,
            reasonPhrase: reason,
            contentType: "text/plain; charset=utf-8",
            headers: LocalLinkStore.securityHeaders,
            body: "\(reason)."
        )
    }

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + Self.requestTimeout) { [weak connection] in
            connection?.cancel()
        }
        receiveRequest(on: connection, buffered: Data())
    }

    /// TCP delivers a request in arbitrary pieces, so keep reading until it is complete.
    private func receiveRequest(on connection: NWConnection, buffered: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { [weak self] data, _, isComplete, error in
            guard let self, error == nil else {
                connection.cancel()
                return
            }
            var buffer = buffered
            if let data { buffer.append(data) }

            let response: LoopbackHTTPResponse
            switch HTTPRequestParser.parse(buffer) {
            case .needMoreData where !isComplete:
                self.receiveRequest(on: connection, buffered: buffer)
                return
            case .needMoreData:
                response = Self.errorResponse(status: 400, reason: "Bad Request")
            case .rejected(let status, let reason):
                response = Self.errorResponse(status: status, reason: reason)
            case .complete(let request):
                response = self.dispatchRequest(
                    method: request.method,
                    target: request.target,
                    headers: request.headers,
                    body: request.body
                )
            }
            connection.send(content: response.serializeHTTP(), completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
    }
}
