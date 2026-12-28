import XCTest
@testable import FoliocaskCore

final class FeatureM8Tests: XCTestCase {
    func testGoogleNotebookSyncParserParsesDeduplicatesAndMerges() throws {
        let json = """
        [
          {
            "id": null,
            "title": "The Intelligence of the Self-Taught",
            "url": "https://notebook.google.com/notebook/abc-123",
            "summary": "Six habits of independent learners.",
            "updatedAt": "2026-12-27"
          },
          {
            "id": null,
            "title": "Duplicate Same URL",
            "url": "https://notebook.google.com/notebook/abc-123",
            "summary": "Should be deduplicated.",
            "updatedAt": "2026-12-27"
          },
          {
            "id": "nb_custom_2",
            "title": "Google Books Knowledge",
            "url": "https://notebook.google.com/notebook/xyz-999",
            "summary": "15 years of preserving knowledge."
          }
        ]
        """

        let parsed = try GoogleNotebookSyncParser.parse(jsonString: json)
        XCTAssertEqual(parsed.count, 2)
        XCTAssertEqual(parsed[0].id, "nb_abc-123")
        XCTAssertEqual(parsed[1].id, "nb_custom_2")

        let existing = [
            NotebookItem(id: "nb_abc-123", title: "Old Title", sourceUrl: "https://notebook.google.com/notebook/abc-123"),
            NotebookItem(id: "nb_local_only", title: "Local Note")
        ]

        let merged = GoogleNotebookSyncParser.merge(existing: existing, synced: parsed)
        XCTAssertEqual(merged.addedCount, 1)
        XCTAssertEqual(merged.updatedCount, 1)
        XCTAssertEqual(merged.merged.count, 3)
        XCTAssertTrue(merged.merged.contains(where: { $0.id == "nb_abc-123" && $0.title == "The Intelligence of the Self-Taught" }))
        XCTAssertTrue(merged.merged.contains(where: { $0.id == "nb_custom_2" }))
    }

    func testLoopbackLocalSyncEndpointRequiresValidTokenAndParsesNotebooks() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fc-sync-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = LocalLinkStore(baseDirectory: dir)
        let server = LoopbackServer(store: store, syncToken: "test-sync-token-1234567890")
        final class CounterBox: @unchecked Sendable { var count = 0 }
        let box = CounterBox()
        server.onNotebooksSynced = { items in
            box.count = items.count
        }

        let body = #"[{"title":"Browser Synced Notebook","url":"https://notebook.google.com/notebook/sync1"}]"#

        // Missing token -> 401
        let unauth = server.dispatchRequest(
            method: "POST",
            target: "/api/local-sync",
            headers: ["origin": "https://notebook.google.com"],
            body: body
        )
        XCTAssertEqual(unauth.statusCode, 401)
        XCTAssertEqual(box.count, 0)

        // Valid token -> 200 and callback invoked
        let ok = server.dispatchRequest(
            method: "POST",
            target: "/api/local-sync?token=test-sync-token-1234567890",
            headers: ["origin": "https://notebook.google.com"],
            body: body
        )
        XCTAssertEqual(ok.statusCode, 200)
        XCTAssertEqual(box.count, 1)
        XCTAssertEqual(ok.headers["Access-Control-Allow-Origin"], "https://notebook.google.com")
    }

    func testBrowserNotebookBridgeEscapesAppleScriptSafely() {
        let escaped = BrowserNotebookBridge.escapeForAppleScript("const a = \"hi\";\nreturn a;")
        XCTAssertFalse(escaped.contains("\n"))
        XCTAssertTrue(escaped.contains("\\\"hi\\\""))

        let chromeScript = BrowserNotebookBridge.chromeAppleScript(jsSource: "return 'ok';")
        XCTAssertTrue(chromeScript.contains("Google Chrome"))
        XCTAssertTrue(chromeScript.contains("notebook.google.com"))
        XCTAssertFalse(chromeScript.contains("notebooklm.google.com"))

        let safariScript = BrowserNotebookBridge.safariAppleScript(jsSource: "return 'ok';")
        XCTAssertTrue(safariScript.contains("Safari"))
        XCTAssertTrue(safariScript.contains("notebook.google.com"))
        XCTAssertFalse(safariScript.contains("notebooklm.google.com"))
    }
}
