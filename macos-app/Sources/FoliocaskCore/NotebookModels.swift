import Foundation

public struct NotebookSource: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var url: String
    public var type: String

    public init(id: String = UUID().uuidString, title: String, url: String, type: String = "web") {
        self.id = id
        self.title = title
        self.url = url
        self.type = type
    }
}

public struct NotebookNote: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var body: String

    public init(id: String = UUID().uuidString, title: String, body: String) {
        self.id = id
        self.title = title
        self.body = body
    }
}

public struct NotebookItem: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var sourceUrl: String
    public var summary: String
    public var notes: [NotebookNote]
    public var sources: [NotebookSource]
    public var tags: [String]
    public var nested: Bool
    public var updatedAt: String

    public init(
        id: String = "nb_\(UUID().uuidString.prefix(8).lowercased())",
        title: String,
        sourceUrl: String = "",
        summary: String = "",
        notes: [NotebookNote] = [],
        sources: [NotebookSource] = [],
        tags: [String] = [],
        nested: Bool = false,
        updatedAt: String = ISO8601DateFormatter().string(from: Date())
    ) {
        self.id = id
        self.title = title
        self.sourceUrl = sourceUrl
        self.summary = summary
        self.notes = notes
        self.sources = sources
        self.tags = tags
        self.nested = nested
        self.updatedAt = updatedAt
    }
}

public struct PaginationResult<T: Sendable>: Sendable {
    public let pageItems: [T]
    public let page: Int
    public let pageSize: Int
    public let totalPages: Int
    public let totalItems: Int
    public let startIndex: Int
    public let endIndex: Int
    public let hasPrev: Bool
    public let hasNext: Bool
}

public enum Paginator {
    public static let defaultPageSize = 8

    public static func paginate<T: Sendable>(
        _ items: [T],
        requestedPage: Int = 1,
        pageSize: Int = defaultPageSize
    ) -> PaginationResult<T> {
        let safeSize = max(1, pageSize)
        let totalItems = items.count
        let totalPages = max(1, Int(ceil(Double(totalItems) / Double(safeSize))))
        let page = min(totalPages, max(1, requestedPage))
        let startOffset = (page - 1) * safeSize
        let endOffset = min(totalItems, startOffset + safeSize)
        let slice = startOffset < endOffset ? Array(items[startOffset..<endOffset]) : []

        return PaginationResult(
            pageItems: slice,
            page: page,
            pageSize: safeSize,
            totalPages: totalPages,
            totalItems: totalItems,
            startIndex: totalItems == 0 ? 0 : startOffset + 1,
            endIndex: startOffset + slice.count,
            hasPrev: page > 1,
            hasNext: page < totalPages
        )
    }
}

public struct SelectionSummary: Equatable, Sendable {
    public let visibleCount: Int
    public let selectedVisibleCount: Int
    public let totalSelectedCount: Int
    public let allVisibleSelected: Bool
    public let indeterminate: Bool
}

public enum SelectionLogic {
    public static func compute(visibleIDs: [String], selectedIDs: Set<String>) -> SelectionSummary {
        guard !visibleIDs.isEmpty else {
            return SelectionSummary(
                visibleCount: 0,
                selectedVisibleCount: 0,
                totalSelectedCount: selectedIDs.count,
                allVisibleSelected: false,
                indeterminate: false
            )
        }
        let selectedVisible = visibleIDs.filter { selectedIDs.contains($0) }.count
        return SelectionSummary(
            visibleCount: visibleIDs.count,
            selectedVisibleCount: selectedVisible,
            totalSelectedCount: selectedIDs.count,
            allVisibleSelected: selectedVisible == visibleIDs.count,
            indeterminate: selectedVisible > 0 && selectedVisible < visibleIDs.count
        )
    }

    public static func toggleSelectAll(
        visibleIDs: [String],
        selectedIDs: Set<String>,
        forceChecked: Bool? = nil
    ) -> Set<String> {
        var next = selectedIDs
        let current = compute(visibleIDs: visibleIDs, selectedIDs: next)
        let shouldSelect = forceChecked ?? !current.allVisibleSelected
        for id in visibleIDs {
            if shouldSelect {
                next.insert(id)
            } else {
                next.remove(id)
            }
        }
        return next
    }
}
