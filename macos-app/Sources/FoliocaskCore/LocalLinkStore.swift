import Foundation

public struct LocalBundleLink: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let visibility: String
    public var tokenHash: String?
    public let e2ee: Bool
    public let title: String
    public let notebookCount: Int
    public let createdAt: String
    public var expiresAt: String?
    public var maxReads: Int?
    public var readCount: Int
    public var revokedAt: String?
    public var markdown: String
    public var bundleJSON: String
    public var ciphertext: EncryptedEnvelope?

    public func status(now: Date = Date()) -> String {
        if revokedAt != nil { return "revoked" }
        if let exp = expiresAt {
            // An expiry that cannot be read is treated as expired, never as "no expiry".
            guard let expDate = Self.parseISO8601(exp), expDate > now else { return "expired" }
        }
        if let max = maxReads, readCount >= max {
            return "read_limit_reached"
        }
        return "active"
    }

    private static func parseISO8601(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }
}

public struct LoopbackHTTPResponse: Equatable, Sendable {
    public let statusCode: Int
    public let reasonPhrase: String
    public let contentType: String
    public let headers: [String: String]
    public let body: String

    public func serializeHTTP() -> Data {
        let bodyData = Data(body.utf8)
        var lines = [
            "HTTP/1.1 \(statusCode) \(reasonPhrase)",
            "Content-Type: \(contentType)",
            "Content-Length: \(bodyData.count)",
            "Connection: close"
        ]
        for (k, v) in headers.sorted(by: { $0.key < $1.key }) {
            lines.append("\(k): \(v)")
        }
        let headerStr = lines.joined(separator: "\r\n") + "\r\n\r\n"
        var out = Data(headerStr.utf8)
        out.append(bodyData)
        return out
    }
}

/// Thread-safe, 100% local link repository backing the 127.0.0.1 loopback server.
public final class LocalLinkStore: @unchecked Sendable {
    private let lock = NSLock()
    private let baseDirectory: URL
    private var linksFileURL: URL { baseDirectory.appendingPathComponent("links.json") }
    private var links: [LocalBundleLink] = []

    public init(baseDirectory: URL? = nil) {
        if let dir = baseDirectory {
            self.baseDirectory = dir
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.baseDirectory = appSupport.appendingPathComponent("Foliocask", isDirectory: true)
        }
        self.links = loadFromDisk()
    }

    private func loadFromDisk() -> [LocalBundleLink] {
        JSONFileStorage.load([LocalBundleLink].self, from: linksFileURL) ?? []
    }

    private func saveToDiskLocked() {
        try? JSONFileStorage.save(links, to: linksFileURL)
    }

    public func listLinks() -> [LocalBundleLink] {
        lock.lock()
        defer { lock.unlock() }
        return links
    }

    /// Export all local links as a clean standalone Markdown note.
    public func exportLinksMarkdown(baseURL: String, now: Date = Date()) -> String {
        let snapshot = listLinks()
        let exportedAt = ISO8601DateFormatter().string(from: now)
        var lines: [String] = [
            "# Foliocask Local Links Export",
            "",
            "- **Exported At:** \(exportedAt)",
            "- **Local Loopback Server:** `\(baseURL)`",
            "- **Total Links:** \(snapshot.count)",
            ""
        ]

        if snapshot.isEmpty {
            lines.append("_No local links created yet._")
            return lines.joined(separator: "\n") + "\n"
        }

        lines.append("| Title | Visibility | Status | URL / Access | Notebooks | Reads | Expires |")
        lines.append("| :--- | :--- | :--- | :--- | :---: | :---: | :--- |")

        for item in snapshot {
            let safeTitle = MatryoshkaBundler.singleLine(item.title).replacingOccurrences(of: "|", with: "\\|")
            let vis = item.visibility.uppercased() + (item.e2ee ? " + E2EE" : "")
            let status = item.status(now: now)
            let urlCell: String
            if status != "active" {
                urlCell = "_\(status)_"
            } else if item.visibility == "public" {
                urlCell = "\(baseURL)/s/\(item.id)"
            } else {
                urlCell = "`/p/<private-token>` (hashed locally)"
            }
            let reads = item.maxReads.map { "\(item.readCount) / \($0)" } ?? "\(item.readCount)"
            let exp = item.expiresAt ?? "Never"
            lines.append("| \(safeTitle) | \(vis) | \(status) | \(urlCell) | \(item.notebookCount) | \(reads) | \(exp) |")
        }

        return lines.joined(separator: "\n") + "\n"
    }

    /// Generates a filesystem-safe Markdown export filename with local date, timestamp, and city timezone.
    /// Example: `foliocask-links-2026-12-29_08-56-14_Sydney-AEDT.md`
    public static func exportLinksFilename(date: Date = Date(), timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let dateTime = formatter.string(from: date)

        let rawCity = timeZone.identifier.split(separator: "/").last.map(String.init) ?? timeZone.identifier
        let sanitize: (String) -> String = { raw in
            raw.replacingOccurrences(of: "_", with: "-")
                .replacingOccurrences(of: " ", with: "-")
                .replacingOccurrences(of: ":", with: "-")
                .replacingOccurrences(of: "/", with: "-")
                .filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "+" }
        }
        let city = sanitize(rawCity)
        let abbr = sanitize(timeZone.abbreviation(for: date) ?? "")

        let tzPart: String
        if !city.isEmpty && !abbr.isEmpty && city.lowercased() != abbr.lowercased() {
            tzPart = "\(city)-\(abbr)"
        } else if !city.isEmpty {
            tzPart = city
        } else if !abbr.isEmpty {
            tzPart = abbr
        } else {
            tzPart = "UTC"
        }

        return "foliocask-links-\(dateTime)_\(tzPart).md"
    }

    @discardableResult
    public func createLink(
        title: String,
        visibility: String,
        e2ee: Bool,
        notebookCount: Int,
        expiresAt: String?,
        maxReads: Int?,
        markdown: String,
        bundleJSON: String,
        ciphertext: EncryptedEnvelope? = nil
    ) -> (link: LocalBundleLink, sharePath: String) {
        lock.lock()
        defer { lock.unlock() }

        let vis = visibility == "public" ? "public" : "private"
        let id = vis == "public" ? CryptoEngine.generatePublicID(length: 12) : "priv_\(CryptoEngine.generatePublicID(length: 12))"
        let rawToken = vis == "private" ? CryptoEngine.generatePrivateToken() : nil
        let tokenHash = rawToken.map { CryptoEngine.sha256Hex($0) }
        let nowISO = ISO8601DateFormatter().string(from: Date())

        let link = LocalBundleLink(
            id: id,
            visibility: vis,
            tokenHash: tokenHash,
            e2ee: e2ee && vis == "private",
            title: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Foliocask Bundle" : title,
            notebookCount: notebookCount,
            createdAt: nowISO,
            expiresAt: expiresAt,
            maxReads: maxReads,
            readCount: 0,
            revokedAt: nil,
            markdown: (e2ee && vis == "private") ? "" : markdown,
            bundleJSON: (e2ee && vis == "private") ? "" : bundleJSON,
            ciphertext: (e2ee && vis == "private") ? ciphertext : nil
        )

        links.insert(link, at: 0)
        saveToDiskLocked()

        let sharePath = vis == "public" ? "/s/\(id)" : "/p/\(rawToken ?? "")"
        return (link, sharePath)
    }

    public func updateExpiry(id: String, expiresAt: String?) {
        lock.lock()
        defer { lock.unlock() }
        if let idx = links.firstIndex(where: { $0.id == id && $0.revokedAt == nil }) {
            links[idx].expiresAt = expiresAt
            saveToDiskLocked()
        }
    }

    public func rotatePrivateToken(id: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard let idx = links.firstIndex(where: { $0.id == id && $0.visibility == "private" && $0.revokedAt == nil }) else {
            return nil
        }
        let freshToken = CryptoEngine.generatePrivateToken()
        links[idx].tokenHash = CryptoEngine.sha256Hex(freshToken)
        saveToDiskLocked()
        return "/p/\(freshToken)"
    }

    public enum InputError: LocalizedError {
        case invalidMaxReads
        case notEncrypted

        public var errorDescription: String? {
            switch self {
            case .invalidMaxReads: return "Max reads must be a whole number from 1 to 100000, or blank for unlimited."
            case .notEncrypted: return "This link has no encrypted content to decrypt."
            }
        }
    }

    /// Blank means unlimited. Anything that is not a valid cap is an error, never silently unlimited.
    public static func parseMaxReads(_ text: String) throws -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        guard let value = Int(trimmed), (1...100_000).contains(value) else { throw InputError.invalidMaxReads }
        return value
    }

    public func decryptMarkdown(id: String, passphrase: String) throws -> String {
        guard let envelope = lock.withLock({ links.first(where: { $0.id == id })?.ciphertext }) else {
            throw InputError.notEncrypted
        }
        return try CryptoEngine.decrypt(envelope: envelope, passphrase: passphrase)
    }

    public func revokeAndDelete(id: String) {
        lock.lock()
        defer { lock.unlock() }
        if let idx = links.firstIndex(where: { $0.id == id }) {
            links[idx].revokedAt = ISO8601DateFormatter().string(from: Date())
            // Keep the token hash so the old URL answers 410 Gone; the content itself is wiped below.
            links[idx].markdown = ""
            links[idx].bundleJSON = ""
            links[idx].ciphertext = nil
            saveToDiskLocked()
        }
    }

    static let securityHeaders: [String: String] = [
        "X-Content-Type-Options": "nosniff",
        "X-Frame-Options": "DENY",
        "X-Robots-Tag": "noindex, nofollow, noarchive",
        "Referrer-Policy": "no-referrer",
        "Cache-Control": "private, no-store",
        "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"
    ]

    public func resolveForHTTP(
        method: String,
        rawTarget: String,
        acceptHeader: String = "",
        now: Date = Date()
    ) -> LoopbackHTTPResponse {
        let sec = Self.securityHeaders
        guard method.uppercased() == "GET" else {
            return LoopbackHTTPResponse(
                statusCode: 405,
                reasonPhrase: "Method Not Allowed",
                contentType: "text/plain; charset=utf-8",
                headers: sec,
                body: "Only GET is supported on the local Foliocask loopback server."
            )
        }

        let comps = URLComponents(string: "http://127.0.0.1\(rawTarget)")
        let path = comps?.path ?? ""
        let formatParam = comps?.queryItems?.first(where: { $0.name == "format" })?.value?.lowercased() ?? ""
        let accept = acceptHeader.lowercased()

        if path == "/health" {
            return LoopbackHTTPResponse(
                statusCode: 200,
                reasonPhrase: "OK",
                contentType: "application/json; charset=utf-8",
                headers: sec,
                body: #"{"status":"ok","service":"foliocask-macos-loopback","offline":true}"#
            )
        }

        if path == "/manage" || path == "/" {
            return renderManagePage(headers: sec, now: now)
        }

        lock.lock()
        defer { lock.unlock() }

        var matchedIndex: Int?
        if path.hasPrefix("/s/") {
            let id = String(path.dropFirst(3))
            matchedIndex = links.firstIndex(where: { $0.id == id && $0.visibility == "public" })
        } else if path.hasPrefix("/p/") {
            let rawToken = String(path.dropFirst(3))
            let hashed = CryptoEngine.sha256Hex(rawToken)
            matchedIndex = links.firstIndex(where: { $0.tokenHash == hashed && $0.visibility == "private" })
        }

        guard let idx = matchedIndex else {
            return LoopbackHTTPResponse(
                statusCode: 404,
                reasonPhrase: "Not Found",
                contentType: "text/plain; charset=utf-8",
                headers: sec,
                body: "Foliocask local bundle not found."
            )
        }

        let currentStatus = links[idx].status(now: now)
        if currentStatus != "active" {
            return LoopbackHTTPResponse(
                statusCode: 410,
                reasonPhrase: "Gone",
                contentType: "text/plain; charset=utf-8",
                headers: sec,
                body: "This local Foliocask bundle is no longer available (\(currentStatus))."
            )
        }

        links[idx].readCount += 1
        let link = links[idx]
        saveToDiskLocked()

        if formatParam == "json" || accept.contains("application/json") {
            let jsonBody = link.e2ee
                ? (String(data: (try? JSONEncoder().encode(link.ciphertext)) ?? Data(), encoding: .utf8) ?? "{}")
                : link.bundleJSON
            return LoopbackHTTPResponse(
                statusCode: 200,
                reasonPhrase: "OK",
                contentType: "application/json; charset=utf-8",
                headers: sec,
                body: jsonBody
            )
        }

        if formatParam == "md" || accept.contains("text/markdown") || accept.contains("text/plain") {
            let md = link.e2ee
                ? "# Encrypted Foliocask Bundle (E2EE)\n\nDecrypt inside Foliocask for macOS using your passphrase.\n"
                : link.markdown
            return LoopbackHTTPResponse(
                statusCode: 200,
                reasonPhrase: "OK",
                contentType: "text/markdown; charset=utf-8",
                headers: sec,
                body: md
            )
        }

        let safeTitle = MatryoshkaBundler.escapeHTML(link.title)
        let safeBody = MatryoshkaBundler.escapeHTML(
            link.e2ee
                ? "This local bundle is AES-256-GCM encrypted (E2EE). Decrypt inside Foliocask for macOS."
                : link.markdown
        )
        let html = """
        <!doctype html>
        <html lang="en">
        <head>
          <meta charset="utf-8" />
          <meta name="robots" content="noindex, nofollow, noarchive" />
          <meta name="referrer" content="no-referrer" />
          <title>\(safeTitle) — Foliocask Local</title>
          <style>
            :root { color-scheme: light dark; }
            body { margin:0; padding:24px; background:#fff; color:#000; font-family:-apple-system,sans-serif; line-height:1.6; }
            @media (prefers-color-scheme:dark) { body { background:#000; color:#fff; } pre { border-color:#fff; } }
            main { max-width:860px; margin:0 auto; }
            pre { white-space:pre-wrap; padding:16px; border:2px solid #000; border-radius:8px; font-family:ui-monospace,Menlo,monospace; font-size:13px; }
          </style>
        </head>
        <body>
          <main><article>
            <h1>\(safeTitle)</h1>
            <p>Visibility: <strong>\(MatryoshkaBundler.escapeHTML(link.visibility))</strong> | Notebooks: <strong>\(link.notebookCount)</strong> | Reads: <strong>\(link.readCount)</strong> | Expires: <strong>\(MatryoshkaBundler.escapeHTML(link.expiresAt ?? "Never"))</strong></p>
            <pre>\(safeBody)</pre>
          </article></main>
        </body>
        </html>
        """
        return LoopbackHTTPResponse(
            statusCode: 200,
            reasonPhrase: "OK",
            contentType: "text/html; charset=utf-8",
            headers: sec,
            body: html
        )
    }

    private func renderManagePage(headers: [String: String], now: Date) -> LoopbackHTTPResponse {
        lock.lock()
        let snapshot = links
        lock.unlock()

        let rowsHTML = snapshot.map { item in
            let status = item.status(now: now)
            let reads = item.maxReads.map { "\(item.readCount) / \($0)" } ?? "\(item.readCount)"
            let exp = item.expiresAt ?? "Never"
            return "<tr><td>\(MatryoshkaBundler.escapeHTML(item.title))</td><td>\(MatryoshkaBundler.escapeHTML(item.visibility.uppercased()))</td><td>\(MatryoshkaBundler.escapeHTML(status))</td><td>\(reads)</td><td>\(MatryoshkaBundler.escapeHTML(exp))</td></tr>"
        }.joined(separator: "\n")

        let html = """
        <!doctype html>
        <html lang="en">
        <head>
          <meta charset="utf-8" />
          <meta name="robots" content="noindex, nofollow, noarchive" />
          <title>Foliocask Local Links (127.0.0.1)</title>
          <style>
            :root { color-scheme: light dark; }
            body { margin:0; padding:24px; background:#fff; color:#000; font-family:-apple-system,sans-serif; }
            @media (prefers-color-scheme:dark) { body { background:#000; color:#fff; } th,td { border-color:#fff; } }
            main { max-width:900px; margin:0 auto; }
            table { width:100%; border-collapse:collapse; margin-top:16px; }
            th, td { border-bottom:1px solid #000; padding:10px 8px; text-align:left; font-size:13px; }
          </style>
        </head>
        <body>
          <main>
            <h1>Foliocask Local Links (100% Offline — 127.0.0.1 Only)</h1>
            <p>Manage, rotate, extend, or delete links directly inside the Foliocask macOS app's Links Manager.</p>
            <table>
              <thead><tr><th>Title</th><th>Visibility</th><th>Status</th><th>Reads</th><th>Expires</th></tr></thead>
              <tbody>\(rowsHTML.isEmpty ? "<tr><td colspan='5'>No local links created yet.</td></tr>" : rowsHTML)</tbody>
            </table>
          </main>
        </body>
        </html>
        """
        return LoopbackHTTPResponse(
            statusCode: 200,
            reasonPhrase: "OK",
            contentType: "text/html; charset=utf-8",
            headers: headers,
            body: html
        )
    }
}
