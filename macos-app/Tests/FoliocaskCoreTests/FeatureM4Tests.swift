import XCTest
@testable import FoliocaskCore

final class FeatureM4Tests: XCTestCase {
    private func makeTempStore() -> (LocalLinkStore, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fc-links-\(UUID().uuidString)")
        return (LocalLinkStore(baseDirectory: dir), dir)
    }

    func testHealthManageAndPublicContentNegotiationWithRevocation() {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let health = store.resolveForHTTP(method: "GET", rawTarget: "/health")
        XCTAssertEqual(health.statusCode, 200)
        XCTAssertTrue(health.body.contains("foliocask-macos-loopback"))

        let created = store.createLink(
            title: "Offline AI Bundle",
            visibility: "public",
            e2ee: false,
            notebookCount: 2,
            expiresAt: nil,
            maxReads: nil,
            markdown: "# Offline AI Bundle\nHello local AI.",
            bundleJSON: #"{"title":"Offline AI Bundle"}"#
        )
        XCTAssertTrue(created.sharePath.hasPrefix("/s/"))

        // Default HTML
        let html = store.resolveForHTTP(method: "GET", rawTarget: created.sharePath)
        XCTAssertEqual(html.statusCode, 200)
        XCTAssertTrue(html.contentType.contains("text/html"))
        XCTAssertEqual(html.headers["Referrer-Policy"], "no-referrer")
        XCTAssertTrue(html.body.contains("Offline AI Bundle"))

        // Markdown (?format=md)
        let md = store.resolveForHTTP(method: "GET", rawTarget: "\(created.sharePath)?format=md")
        XCTAssertEqual(md.statusCode, 200)
        XCTAssertTrue(md.contentType.contains("text/markdown"))
        XCTAssertTrue(md.body.contains("Hello local AI."))

        // JSON (?format=json)
        let json = store.resolveForHTTP(method: "GET", rawTarget: "\(created.sharePath)?format=json")
        XCTAssertEqual(json.statusCode, 200)
        XCTAssertTrue(json.contentType.contains("application/json"))

        // /manage lists the link
        let manage = store.resolveForHTTP(method: "GET", rawTarget: "/manage")
        XCTAssertEqual(manage.statusCode, 200)
        XCTAssertTrue(manage.body.contains("Offline AI Bundle"))

        // Instant revoke -> HTTP 410 Gone
        store.revokeAndDelete(id: created.link.id)
        let gone = store.resolveForHTTP(method: "GET", rawTarget: created.sharePath)
        XCTAssertEqual(gone.statusCode, 410)
    }

    func testPrivateCapabilityLinkHashesTokenEnforcesMaxReadsRotationAndExpiry() {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let created = store.createLink(
            title: "Private Local Notes",
            visibility: "private",
            e2ee: false,
            notebookCount: 3,
            expiresAt: nil,
            maxReads: 2,
            markdown: "# Private Local Notes",
            bundleJSON: #"{"title":"Private Local Notes"}"#
        )
        XCTAssertTrue(created.sharePath.hasPrefix("/p/"))
        let rawToken = String(created.sharePath.dropFirst(3))
        XCTAssertNotEqual(created.link.tokenHash, rawToken)
        XCTAssertEqual(created.link.tokenHash?.count, 64)

        // 1st read succeeds
        XCTAssertEqual(store.resolveForHTTP(method: "GET", rawTarget: created.sharePath).statusCode, 200)

        // Rotate token -> old path 404, new path succeeds on 2nd read, then hits maxReads=2 -> 410
        guard let rotatedPath = store.rotatePrivateToken(id: created.link.id) else {
            return XCTFail("Expected rotated private path")
        }
        XCTAssertNotEqual(rotatedPath, created.sharePath)
        XCTAssertEqual(store.resolveForHTTP(method: "GET", rawTarget: created.sharePath).statusCode, 404)
        XCTAssertEqual(store.resolveForHTTP(method: "GET", rawTarget: rotatedPath).statusCode, 200)
        XCTAssertEqual(store.resolveForHTTP(method: "GET", rawTarget: rotatedPath).statusCode, 410)

        // Expired link returns 410 Gone
        let expired = store.createLink(
            title: "Expired Bundle",
            visibility: "public",
            e2ee: false,
            notebookCount: 1,
            expiresAt: "2020-01-01T00:00:00Z",
            maxReads: nil,
            markdown: "# Expired",
            bundleJSON: "{}"
        )
        XCTAssertEqual(store.resolveForHTTP(method: "GET", rawTarget: expired.sharePath).statusCode, 410)
    }

    func testExportLinksMarkdownIncludesAllLinksAndHandlesEmptyList() {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let emptyMd = store.exportLinksMarkdown(baseURL: "http://127.0.0.1:48291")
        XCTAssertTrue(emptyMd.contains("# Foliocask Local Links Export"))
        XCTAssertTrue(emptyMd.contains("No local links created yet"))

        let pub = store.createLink(
            title: "AI Synthesis",
            visibility: "public",
            e2ee: false,
            notebookCount: 3,
            expiresAt: nil,
            maxReads: nil,
            markdown: "# AI",
            bundleJSON: "{}"
        )
        let md = store.exportLinksMarkdown(baseURL: "http://127.0.0.1:48291")
        XCTAssertTrue(md.contains("AI Synthesis"))
        XCTAssertTrue(md.contains("http://127.0.0.1:48291/s/\(pub.link.id)"))
        XCTAssertTrue(md.contains("Never"))
    }
}
