import XCTest
@testable import FoliocaskCore

final class FeatureM2Tests: XCTestCase {
    private let sampleNotebooks: [NotebookItem] = [
        NotebookItem(
            id: "nb_1",
            title: "Artificial Intelligence Research",
            summary: "Deep learning, neural networks, and alignment.",
            notes: [NotebookNote(title: "Safety", body: "Evaluating color perception.")],
            sources: [NotebookSource(title: "Paper", url: "https://arxiv.org/abs/1706.03762")],
            tags: ["ai", "research"],
            nested: false,
            updatedAt: "2026-11-15"
        ),
        NotebookItem(
            id: "nb_2",
            title: "Business Intelligence & Analytics",
            summary: "Quarterly colour dashboards for women and woman founders.",
            tags: ["business", "analytics"],
            nested: true,
            updatedAt: "2026-12-20"
        ),
        NotebookItem(
            id: "nb_3",
            title: "Education Policy & Curriculum",
            summary: "Modern educational reforms and educator training.",
            tags: ["policy"],
            nested: false,
            updatedAt: "2025-08-10"
        ),
        NotebookItem(
            id: "nb_4",
            title: "Quantum Computing Notes",
            summary: "Qubits, error correction, and cryptographic impact.",
            tags: ["physics", "research"],
            nested: true,
            updatedAt: "2026-12-26"
        )
    ]

    func testBooleanSearchOperatorsWildcardsProximityAndFields() {
        XCTAssertEqual(BooleanSearch.filter(sampleNotebooks, query: "intelligence").results.map(\.id), ["nb_1", "nb_2"])
        XCTAssertEqual(BooleanSearch.filter(sampleNotebooks, query: "intelligence -business").results.map(\.id), ["nb_1"])
        XCTAssertEqual(BooleanSearch.filter(sampleNotebooks, query: "(artificial OR quantum) AND research").results.map(\.id), ["nb_1", "nb_4"])
        XCTAssertEqual(BooleanSearch.filter(sampleNotebooks, query: "\"neural networks\"").results.map(\.id), ["nb_1"])
        XCTAssertEqual(BooleanSearch.filter(sampleNotebooks, query: "educat*").results.map(\.id), ["nb_3"])
        XCTAssertEqual(BooleanSearch.filter(sampleNotebooks, query: "wom?n").results.map(\.id), ["nb_2"])
        XCTAssertEqual(BooleanSearch.filter(sampleNotebooks, query: "colo#r").results.map(\.id), ["nb_1", "nb_2"])
        XCTAssertEqual(BooleanSearch.filter(sampleNotebooks, query: "networks NEAR/2 deep").results.map(\.id), ["nb_1"])
        XCTAssertEqual(BooleanSearch.filter(sampleNotebooks, query: "deep W/2 networks").results.map(\.id), ["nb_1"])
        XCTAssertEqual(BooleanSearch.filter(sampleNotebooks, query: "networks W/2 deep").results.map(\.id), [])
        XCTAssertEqual(BooleanSearch.filter(sampleNotebooks, query: "tag:research AND nested:true").results.map(\.id), ["nb_4"])
        XCTAssertEqual(BooleanSearch.filter(sampleNotebooks, query: "date:>=2026-12-01").results.map(\.id), ["nb_2", "nb_4"])

        let malformed = BooleanSearch.filter(sampleNotebooks, query: "(intelligence OR quantum")
        XCTAssertFalse(malformed.warnings.isEmpty)
        XCTAssertEqual(malformed.results.map(\.id), ["nb_1", "nb_2", "nb_4"])
    }

    func testEightItemPaginationAndCrossPageSelection() {
        let fifteen = (1...15).map { NotebookItem(id: "nb_\($0)", title: "Notebook \($0)") }
        let p1 = Paginator.paginate(fifteen, requestedPage: 1, pageSize: 8)
        XCTAssertEqual(p1.pageItems.count, 8)
        XCTAssertEqual(p1.totalPages, 2)
        XCTAssertFalse(p1.hasPrev)
        XCTAssertTrue(p1.hasNext)

        let p2 = Paginator.paginate(fifteen, requestedPage: 2, pageSize: 8)
        XCTAssertEqual(p2.pageItems.count, 7)
        XCTAssertTrue(p2.hasPrev)
        XCTAssertFalse(p2.hasNext)

        // Select All -> uncheck unwanted
        let allIDs = fifteen.map(\.id)
        var selected = SelectionLogic.toggleSelectAll(visibleIDs: allIDs, selectedIDs: [], forceChecked: true)
        XCTAssertEqual(selected.count, 15)
        selected.remove("nb_3")
        let summary = SelectionLogic.compute(visibleIDs: allIDs, selectedIDs: selected)
        XCTAssertTrue(summary.indeterminate)
        XCTAssertEqual(summary.selectedVisibleCount, 14)
    }

    func testLocalStoreSaveReloadAndMarkdownImport() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("fc-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = LocalNotebookStore(baseDirectory: tmpDir)
        try store.saveNotebooks(sampleNotebooks)
        let loaded = store.loadNotebooks(seedIfMissing: false)
        XCTAssertEqual(loaded.count, 4)

        let mdFile = tmpDir.appendingPathComponent("Sample Note.md")
        try "# Offline Synthesis\nKey insights.".write(to: mdFile, atomically: true, encoding: .utf8)
        let imported = try store.importFile(at: mdFile)
        XCTAssertEqual(imported.count, 1)
        XCTAssertEqual(imported[0].title, "Sample Note")
    }
}
