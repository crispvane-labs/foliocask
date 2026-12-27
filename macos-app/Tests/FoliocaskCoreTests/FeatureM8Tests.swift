import XCTest
@testable import FoliocaskCore

final class FeatureM8Tests: XCTestCase {
    func testGoogleNotebookSyncParserParsesDeduplicatesAndMerges() throws {
        let json = """
        [
          {
            "id": null,
            "title": "The Intelligence of the Self-Taught",
            "url": "https://notebooklm.google.com/notebook/abc-123",
            "summary": "Six habits of independent learners.",
            "updatedAt": "2026-12-27"
          },
          {
            "id": null,
            "title": "Duplicate Same URL",
            "url": "https://notebooklm.google.com/notebook/abc-123",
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
            NotebookItem(id: "nb_abc-123", title: "Old Title", sourceUrl: "https://notebooklm.google.com/notebook/abc-123"),
            NotebookItem(id: "nb_local_only", title: "Local Note")
        ]

        let merged = GoogleNotebookSyncParser.merge(existing: existing, synced: parsed)
        XCTAssertEqual(merged.addedCount, 1)
        XCTAssertEqual(merged.updatedCount, 1)
        XCTAssertEqual(merged.merged.count, 3)
        XCTAssertTrue(merged.merged.contains(where: { $0.id == "nb_abc-123" && $0.title == "The Intelligence of the Self-Taught" }))
        XCTAssertTrue(merged.merged.contains(where: { $0.id == "nb_custom_2" }))
    }
}
