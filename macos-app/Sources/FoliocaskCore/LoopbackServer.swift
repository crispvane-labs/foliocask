import Foundation
import Network

/// Built-in 100% Offline Loopback HTTP Server using Apple's Network.framework.
/// Strictly binds to IPv4 loopback (127.0.0.1) so it is physically unreachable from LAN/Wi-Fi/Internet.
public final class LoopbackServer: @unchecked Sendable {
    private let store: LocalLinkStore
    private let queue = DispatchQueue(label: "com.foliocask.loopback.server", qos: .userInitiated)
    private var listener: NWListener?
    private let lock = NSLock()
    private var _port: UInt16 = 0
    private var _isRunning = false

    public init(store: LocalLinkStore) {
        self.store = store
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
        return p > 0 ? "http://127.0.0.1:\(p)" : "http://127.0.0.1"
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

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            guard let self, let data, let rawRequest = String(data: data, encoding: .utf8) else {
                connection.cancel()
                return
            }

            let lines = rawRequest.components(separatedBy: "\r\n")
            let requestLine = lines.first?.split(separator: " ") ?? []
            let method = requestLine.count >= 1 ? String(requestLine[0]) : "GET"
            let target = requestLine.count >= 2 ? String(requestLine[1]) : "/"

            var acceptHeader = ""
            for line in lines.dropFirst() {
                if line.lowercased().hasPrefix("accept:") {
                    acceptHeader = String(line.dropFirst(7)).trimmingCharacters(in: .whitespaces)
                    break
                }
            }

            let response = self.store.resolveForHTTP(
                method: method,
                rawTarget: target,
                acceptHeader: acceptHeader
            )
            let payload = response.serializeHTTP()
            connection.send(content: payload, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
    }
}
