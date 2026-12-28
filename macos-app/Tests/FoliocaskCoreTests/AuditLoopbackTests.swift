import XCTest
@testable import FoliocaskCore

/// Exercises the loopback server over real 127.0.0.1 sockets.
final class AuditLoopbackTests: XCTestCase {
    private final class Box<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var _value: T
        init(_ value: T) { _value = value }
        var value: T {
            get { lock.lock(); defer { lock.unlock() }; return _value }
            set { lock.lock(); _value = newValue; lock.unlock() }
        }
    }

    private var tempDirs: [URL] = []

    override func tearDown() {
        for dir in tempDirs { try? FileManager.default.removeItem(at: dir) }
        tempDirs = []
    }

    private func makeServer() -> (LoopbackServer, LocalLinkStore) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fc-audit-\(UUID().uuidString)")
        tempDirs.append(dir)
        let store = LocalLinkStore(baseDirectory: dir)
        return (LoopbackServer(store: store, syncToken: "audit-sync-token-1234567890"), store)
    }

    private func startOnAnyPort(_ server: LoopbackServer, preferredPort: UInt16 = 0) throws -> UInt16 {
        let ready = expectation(description: "listener ready")
        let port = Box<UInt16>(0)
        try server.start(preferredPort: preferredPort) { port.value = $0; ready.fulfill() }
        wait(for: [ready], timeout: 5)
        return port.value
    }

    private func openSocket(port: UInt16) throws -> Int32 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard rc == 0 else { close(fd); throw POSIXError(.ECONNREFUSED) }
        var tv = timeval(tv_sec: 4, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        return fd
    }

    /// Sends each chunk as its own TCP write and returns the raw response text.
    private func exchange(port: UInt16, chunks: [Data], gap: TimeInterval = 0.1) throws -> String {
        let fd = try openSocket(port: port)
        defer { close(fd) }
        for (index, chunk) in chunks.enumerated() {
            if index > 0 { Thread.sleep(forTimeInterval: gap) }
            var sent = 0
            while sent < chunk.count {
                let n = chunk.withUnsafeBytes { send(fd, $0.baseAddress! + sent, chunk.count - sent, 0) }
                if n <= 0 { break }
                sent += n
            }
        }
        var out = Data()
        var buf = [UInt8](repeating: 0, count: 65_536)
        while true {
            let n = recv(fd, &buf, buf.count, 0)
            if n <= 0 { break }
            out.append(contentsOf: buf[0..<n])
        }
        return String(decoding: out, as: UTF8.self)
    }

    private func statusLine(_ response: String) -> String {
        response.components(separatedBy: "\r\n").first ?? ""
    }

    private func syncRequest(body: String, port: UInt16) -> (head: Data, body: Data) {
        let bodyData = Data(body.utf8)
        let head = "POST /api/local-sync HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nX-Foliocask-Sync-Token: audit-sync-token-1234567890\r\nContent-Length: \(bodyData.count)\r\n\r\n"
        return (Data(head.utf8), bodyData)
    }

    func testPostBodySplitAcrossSegmentsIsReassembled() throws {
        let (server, _) = makeServer()
        defer { server.stop() }
        let port = try startOnAnyPort(server)
        let req = syncRequest(body: #"[{"title":"Split café","url":"https://notebook.google.com/notebook/split1"}]"#, port: port)
        // Cut inside the two-byte UTF-8 sequence for "é".
        let cut = req.body.firstIndex(of: 0xC3)! + 1
        let response = try exchange(port: port, chunks: [req.head, req.body[..<cut], req.body[cut...]].map { Data($0) })
        XCTAssertEqual(statusLine(response), "HTTP/1.1 200 OK")
        XCTAssertTrue(response.contains(#""synced":1"#))
    }

    func testPostBodyLargerThanSingleReceiveIsAccepted() throws {
        let (server, _) = makeServer()
        defer { server.stop() }
        let port = try startOnAnyPort(server)
        let summary = String(repeating: "x", count: 600_000)
        let req = syncRequest(body: #"[{"title":"Large","url":"https://notebook.google.com/notebook/large1","summary":"\#(summary)"}]"#, port: port)
        let response = try exchange(port: port, chunks: [req.head + req.body])
        XCTAssertEqual(statusLine(response), "HTTP/1.1 200 OK")
    }

    func testForeignHostHeaderIsRejected() throws {
        let (server, store) = makeServer()
        defer { server.stop() }
        store.createLink(title: "Rebinding Secret", visibility: "private", e2ee: false, notebookCount: 1, expiresAt: nil, maxReads: nil, markdown: "x", bundleJSON: "{}")
        let port = try startOnAnyPort(server)
        let response = try exchange(port: port, chunks: [Data("GET /manage HTTP/1.1\r\nHost: attacker.example:\(port)\r\n\r\n".utf8)])
        XCTAssertEqual(statusLine(response), "HTTP/1.1 403 Forbidden")
        XCTAssertFalse(response.contains("Rebinding Secret"))
    }

    func testLoopbackHostHeadersAreAccepted() throws {
        let (server, _) = makeServer()
        defer { server.stop() }
        let port = try startOnAnyPort(server)
        for host in ["127.0.0.1:\(port)", "localhost:\(port)", "LOCALHOST"] {
            let response = try exchange(port: port, chunks: [Data("GET /health HTTP/1.1\r\nHost: \(host)\r\n\r\n".utf8)])
            XCTAssertEqual(statusLine(response), "HTTP/1.1 200 OK", host)
        }
    }

    func testMalformedRequestsGetClientErrors() throws {
        let (server, _) = makeServer()
        defer { server.stop() }
        let port = try startOnAnyPort(server)
        let host = "Host: 127.0.0.1\r\n"
        let cases: [(String, String)] = [
            ("GARBAGE\r\n\r\n", "400"),
            ("GET http://127.0.0.1/health HTTP/1.1\r\n\(host)\r\n", "400"),
            ("GET /health HTTP/1.1\r\n\r\n", "400"),
            ("GET /health HTTP/1.1\r\n\(host)Host: evil.example\r\n\r\n", "400"),
            ("POST /api/local-sync HTTP/1.1\r\n\(host)Content-Length: -5\r\n\r\n", "400"),
            ("POST /api/local-sync HTTP/1.1\r\n\(host)Content-Length: 2\r\nContent-Length: 3\r\n\r\n[]", "400"),
            ("POST /api/local-sync HTTP/1.1\r\n\(host)Transfer-Encoding: chunked\r\n\r\n0\r\n\r\n", "501"),
            ("POST /api/local-sync HTTP/1.1\r\n\(host)Content-Length: 99999999999\r\n\r\n", "413"),
            ("GET /health HTTP/1.1\r\n\(host)X-Pad: \(String(repeating: "a", count: 40_000))\r\n\r\n", "431")
        ]
        for (raw, code) in cases {
            let response = try exchange(port: port, chunks: [Data(raw.utf8)])
            XCTAssertTrue(statusLine(response).hasPrefix("HTTP/1.1 \(code) "), "\(raw.prefix(60)) -> \(statusLine(response))")
        }
    }

    func testCORSAllowsOnlyExactLoopbackOrigins() {
        let (server, _) = makeServer()
        func allowed(_ origin: String) -> String? {
            server.dispatchRequest(method: "OPTIONS", target: "/api/local-sync", headers: ["origin": origin], body: "")
                .headers["Access-Control-Allow-Origin"]
        }
        XCTAssertEqual(allowed("http://127.0.0.1:48291"), "http://127.0.0.1:48291")
        XCTAssertEqual(allowed("https://notebook.google.com"), "https://notebook.google.com")
        XCTAssertNil(allowed("http://127.0.0.1.evil.example"))
        XCTAssertNil(allowed("http://127.0.0.10"))
    }

    func testSyncResponsesCarrySecurityHeaders() {
        let (server, _) = makeServer()
        let res = server.dispatchRequest(method: "POST", target: "/api/local-sync", headers: [:], body: "[]")
        XCTAssertEqual(res.statusCode, 401)
        XCTAssertEqual(res.headers["Cache-Control"], "private, no-store")
        XCTAssertEqual(res.headers["X-Content-Type-Options"], "nosniff")
    }

    func testServerIsReleasedAfterStop() throws {
        weak var weakServer: LoopbackServer?
        try autoreleasepool {
            let (server, _) = makeServer()
            _ = try startOnAnyPort(server)
            weakServer = server
            server.stop()
        }
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertNil(weakServer)
    }

    func testRestartStaysRunningAfterOldListenerCancels() throws {
        let (server, _) = makeServer()
        defer { server.stop() }
        _ = try startOnAnyPort(server)
        let port = try startOnAnyPort(server)
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertTrue(server.isRunning)
        XCTAssertEqual(server.port, port)
    }

    func testFallsBackToFreePortWhenPreferredPortIsTaken() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                XCTAssertEqual(Darwin.bind(fd, $0, len), 0)
                XCTAssertEqual(Darwin.listen(fd, 1), 0)
                XCTAssertEqual(getsockname(fd, $0, &len), 0)
            }
        }
        let taken = UInt16(bigEndian: addr.sin_port)

        let (server, _) = makeServer()
        defer { server.stop() }
        let port = try startOnAnyPort(server, preferredPort: taken)
        XCTAssertNotEqual(port, taken)
        XCTAssertTrue(server.isRunning)
        XCTAssertEqual(server.baseURL, "http://127.0.0.1:\(port)")
    }
}
