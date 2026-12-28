import Foundation

/// 100% Local Offline Notebook Store (~/Library/Application Support/Foliocask/notebooks.json)
public final class LocalNotebookStore: Sendable {
    public let baseDirectory: URL
    private var notebooksFileURL: URL { baseDirectory.appendingPathComponent("notebooks.json") }

    public init(baseDirectory: URL? = nil) {
        if let dir = baseDirectory {
            self.baseDirectory = dir
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.baseDirectory = appSupport.appendingPathComponent("Foliocask", isDirectory: true)
        }
    }

    public func loadNotebooks(seedIfMissing: Bool = true) -> [NotebookItem] {
        if let stored = JSONFileStorage.load([NotebookItem].self, from: notebooksFileURL) {
            return stored
        }
        if seedIfMissing {
            let seeded = Self.defaultStarterNotebooks()
            try? saveNotebooks(seeded)
            return seeded
        }
        return []
    }

    public func saveNotebooks(_ notebooks: [NotebookItem]) throws {
        try JSONFileStorage.save(notebooks, to: notebooksFileURL)
    }

    /// Gives imported items a fresh ID when theirs is already used, so rows never share a selection.
    public static func withUniqueIDs(_ items: [NotebookItem], existing: [NotebookItem]) -> [NotebookItem] {
        var used = Set(existing.map(\.id))
        return items.map { item in
            guard !used.insert(item.id).inserted else { return item }
            var copy = item
            copy.id = "nb_\(UUID().uuidString.lowercased())"
            used.insert(copy.id)
            return copy
        }
    }

    /// Import a local .md, .txt, .html, or .json file into one or more NotebookItems.
    public func importFile(at url: URL) throws -> [NotebookItem] {
        let data = try Data(contentsOf: url)
        let ext = url.pathExtension.lowercased()

        if ext == "json" {
            if let list = try? JSONDecoder().decode([NotebookItem].self, from: data) {
                return list
            }
            if let single = try? JSONDecoder().decode(NotebookItem.self, from: data) {
                return [single]
            }
        }

        guard let rawText = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        let title = url.deletingPathExtension().lastPathComponent
        let summary = String(rawText.prefix(240)).replacingOccurrences(of: "\n", with: " ")
        // The file's own path is left out: it contains the account name and would travel with shared bundles.
        return [
            NotebookItem(
                title: title,
                summary: summary,
                notes: [NotebookNote(title: "Imported Content", body: rawText)],
                sources: [NotebookSource(title: url.lastPathComponent, url: "", type: ext.isEmpty ? "file" : ext)],
                tags: ["imported"]
            )
        ]
    }

    public static func defaultStarterNotebooks() -> [NotebookItem] {
        [
            NotebookItem(
                id: "nb_seed_1",
                title: "Artificial Intelligence Research",
                sourceUrl: "https://notebook.google.com/notebook/seed-1",
                summary: "Deep learning, neural networks, and alignment synthesis.",
                notes: [NotebookNote(title: "Safety", body: "Evaluating intelligence benchmarks and color perception.")],
                sources: [NotebookSource(title: "Attention Is All You Need", url: "https://arxiv.org/abs/1706.03762")],
                tags: ["ai", "research"],
                updatedAt: "2026-12-20"
            ),
            NotebookItem(
                id: "nb_seed_2",
                title: "Business Intelligence & Analytics",
                sourceUrl: "https://notebook.google.com/notebook/seed-2",
                summary: "Quarterly colour dashboards and executive growth metrics.",
                tags: ["business", "analytics"],
                nested: true,
                updatedAt: "2026-12-22"
            ),
            NotebookItem(
                id: "nb_seed_3",
                title: "The Intelligence of the Self-Taught",
                sourceUrl: "https://notebook.google.com/notebook/seed-3",
                summary: "Six habits of independent learners and deep synthesis.",
                tags: ["learning", "intelligence"],
                updatedAt: "2026-12-23"
            ),
            NotebookItem(
                id: "nb_seed_4",
                title: "Education Policy & Curriculum",
                summary: "Modern educational reforms and educator training across Australia.",
                tags: ["policy"],
                updatedAt: "2025-08-10"
            ),
            NotebookItem(
                id: "nb_seed_5",
                title: "Quantum Computing Notes",
                summary: "Qubits, error correction, and cryptographic impact.",
                tags: ["physics", "research"],
                nested: true,
                updatedAt: "2026-12-26"
            ),
            NotebookItem(
                id: "nb_seed_6",
                title: "MIT Media Lab Innovation Notes",
                summary: "Lessons on interdisciplinary design and rapid prototyping.",
                tags: ["innovation"],
                updatedAt: "2026-12-18"
            ),
            NotebookItem(
                id: "nb_seed_7",
                title: "macOS SwiftUI & AppKit Architecture",
                summary: "Offline-first desktop apps, NWListener loopback, and CryptoKit.",
                tags: ["macos", "swift"],
                updatedAt: "2026-12-25"
            ),
            NotebookItem(
                id: "nb_seed_8",
                title: "Privacy & Zero-PII Engineering",
                summary: "Local-first storage, capability tokens, and instant revocation.",
                tags: ["security", "privacy"],
                updatedAt: "2026-12-24"
            ),
            NotebookItem(
                id: "nb_seed_9",
                title: "Matryoshka Context Nesting Design",
                summary: "Combining sandboxed notebooks into controlled layered bundles.",
                tags: ["matryoshka", "ai"],
                nested: true,
                updatedAt: "2026-12-27"
            ),
            NotebookItem(
                id: "nb_seed_10",
                title: "Offline Knowledge Workflows",
                summary: "Using localhost links and self-contained Markdown files with AI tools.",
                tags: ["workflow", "offline"],
                updatedAt: "2026-12-27"
            )
        ]
    }
}
