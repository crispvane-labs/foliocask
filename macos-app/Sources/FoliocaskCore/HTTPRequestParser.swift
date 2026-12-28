import Foundation

/// Minimal HTTP/1.1 request framing for the loopback server.
/// Accumulated bytes go in; a complete request, a rejection, or "need more bytes" comes out.
enum HTTPRequestParser {
    static let maxHeadBytes = 32 * 1024
    static let maxBodyBytes = 8 * 1024 * 1024

    struct Request: Equatable {
        let method: String
        let target: String
        let headers: [String: String]
        let body: String
    }

    enum Outcome: Equatable {
        case needMoreData
        case complete(Request)
        case rejected(status: Int, reason: String)
    }

    static func parse(_ buffer: Data) -> Outcome {
        guard let headEnd = buffer.range(of: Data("\r\n\r\n".utf8)) else {
            return buffer.count > maxHeadBytes ? .rejected(status: 431, reason: "Request Header Fields Too Large") : .needMoreData
        }
        guard headEnd.lowerBound - buffer.startIndex <= maxHeadBytes else {
            return .rejected(status: 431, reason: "Request Header Fields Too Large")
        }
        let badRequest = Outcome.rejected(status: 400, reason: "Bad Request")
        guard let head = String(data: buffer[..<headEnd.lowerBound], encoding: .utf8) else { return badRequest }

        let lines = head.components(separatedBy: "\r\n")
        let requestLine = lines[0].components(separatedBy: " ")
        guard requestLine.count == 3, !requestLine[0].isEmpty,
              requestLine[1].hasPrefix("/"), requestLine[2].hasPrefix("HTTP/1.") else {
            return badRequest
        }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":"), colon != line.startIndex else { return badRequest }
            let name = line[..<colon].lowercased()
            guard !name.contains(where: \.isWhitespace) else { return badRequest }
            // Repeated framing or routing headers are ambiguous, so refuse them.
            if ["host", "content-length", "transfer-encoding"].contains(name), headers[name] != nil { return badRequest }
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard headers["host"] != nil else { return badRequest }
        guard headers["transfer-encoding"] == nil else {
            return .rejected(status: 501, reason: "Not Implemented")
        }

        var length = 0
        if let raw = headers["content-length"] {
            guard !raw.isEmpty, raw.utf8.allSatisfy({ (0x30...0x39).contains($0) }) else { return badRequest }
            guard let parsed = Int(raw), parsed <= maxBodyBytes else {
                return .rejected(status: 413, reason: "Content Too Large")
            }
            length = parsed
        }
        let available = buffer[headEnd.upperBound...]
        guard available.count >= length else { return .needMoreData }
        guard let body = String(data: available.prefix(length), encoding: .utf8) else { return badRequest }
        return .complete(Request(method: requestLine[0], target: requestLine[1], headers: headers, body: body))
    }

    /// Only loopback names are valid, which defeats DNS-rebinding pages that resolve to 127.0.0.1.
    static func isLoopbackHost(_ hostHeader: String) -> Bool {
        let parts = hostHeader.lowercased().split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count <= 2, parts[0] == "127.0.0.1" || parts[0] == "localhost" else { return false }
        return parts.count == 1 || UInt16(parts[1]) != nil
    }
}
