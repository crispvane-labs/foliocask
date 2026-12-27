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

    public let syncToken: String
    public var onNotebooksSynced: (@Sendable ([NotebookItem]) -> Void)?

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

        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let nwPort: NWEndpoint.Port = preferredPort == 0 ? .any : (NWEndpoint.Port(rawValue: preferredPort) ?? .any)
        // Strictly bind to 127.0.0.1 loopback only — never 0.0.0.0
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: nwPort)

        let newListener = try NWListener(using: params)
        newListener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                let boundPort = newListener.port?.rawValue ?? preferredPort
                self.lock.lock()
                self._port = boundPort
                self._isRunning = true
                self.lock.unlock()
                onReady?(boundPort)
            case .failed, .cancelled:
                self.lock.lock()
                self._isRunning = false
                self.lock.unlock()
            default:
                break
            }
        }

        newListener.newConnectionHandler = { [weak self] connection in
            self?.handleConnection(connection)
        }

        self.listener = newListener
        newListener.start(queue: queue)
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        lock.lock()
        _isRunning = false
        _port = 0
        lock.unlock()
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
        let cors = Self.localCORSHeaders(for: origin)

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
        let path = comps?.path ?? "/"

        if path == "/api/local-sync" && upperMethod == "POST" {
            let queryToken = comps?.queryItems?.first(where: { $0.name == "token" })?.value ?? ""
            let headerToken = headers["x-foliocask-sync-token"] ?? ""
            let provided = !queryToken.isEmpty ? queryToken : headerToken
            guard provided == syncToken else {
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
        let allowed = origin == "https://notebooklm.google.com"
            || origin == "https://notebook.google.com"
            || origin.hasPrefix("chrome-extension://")
            || origin.hasPrefix("http://127.0.0.1")
        guard allowed else { return [:] }
        return [
            "Access-Control-Allow-Origin": origin,
            "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
            "Access-Control-Allow-Headers": "Content-Type, X-Foliocask-Sync-Token",
            "Vary": "Origin"
        ]
    }

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { [weak self] data, _, _, _ in
            guard let self, let data, let rawRequest = String(data: data, encoding: .utf8) else {
                connection.cancel()
                return
            }

            let parts = rawRequest.components(separatedBy: "\r\n\r\n")
            let head = parts.first ?? ""
            let body = parts.dropFirst().joined(separator: "\r\n\r\n")
            let lines = head.components(separatedBy: "\r\n")
            let requestLine = lines.first?.split(separator: " ") ?? []
            let method = requestLine.count >= 1 ? String(requestLine[0]) : "GET"
            let target = requestLine.count >= 2 ? String(requestLine[1]) : "/"

            var headerMap: [String: String] = [:]
            for line in lines.dropFirst() {
                if let idx = line.firstIndex(of: ":") {
                    let k = String(line[..<idx]).trimmingCharacters(in: .whitespaces).lowercased()
                    let v = String(line[line.index(after: idx)...]).trimmingCharacters(in: .whitespaces)
                    headerMap[k] = v
                }
            }

            let response = self.dispatchRequest(method: method, target: target, headers: headerMap, body: body)
            let payload = response.serializeHTTP()
            connection.send(content: payload, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
    }
}
