import SwiftUI
import FoliocaskCore

@MainActor
public final class LibraryViewModel: ObservableObject {
    @Published public var notebooks: [NotebookItem] = []
    @Published public var query: String = "" {
        didSet { currentPage = 1 }
    }
    @Published public var selectedIDs: Set<String> = []
    @Published public var currentPage: Int = 1
    @Published public var statusMessage: String = ""

    private let store: LocalNotebookStore

    public init(store: LocalNotebookStore = LocalNotebookStore()) {
        self.store = store
        self.notebooks = store.loadNotebooks(seedIfMissing: true)
    }

    public var filteredOutput: BooleanSearch.FilterOutput {
        BooleanSearch.filter(notebooks, query: query)
    }

    public var pagedResult: PaginationResult<NotebookItem> {
        Paginator.paginate(filteredOutput.results, requestedPage: currentPage, pageSize: Paginator.defaultPageSize)
    }

    public var selectionSummary: SelectionSummary {
        SelectionLogic.compute(
            visibleIDs: filteredOutput.results.map(\.id),
            selectedIDs: selectedIDs
        )
    }

    public func toggleSelection(id: String) {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
    }

    public func toggleSelectAll() {
        selectedIDs = SelectionLogic.toggleSelectAll(
            visibleIDs: filteredOutput.results.map(\.id),
            selectedIDs: selectedIDs
        )
    }

    public func deleteNotebook(id: String) {
        notebooks.removeAll { $0.id == id }
        selectedIDs.remove(id)
        statusMessage = "Removed notebook."
        persist()
    }

    public func mergeSyncedNotebooks(_ synced: [NotebookItem]) {
        let result = GoogleNotebookSyncParser.merge(existing: notebooks, synced: synced)
        notebooks = result.merged
        statusMessage = "Synced Google Notebooks: \(result.addedCount) added, \(result.updatedCount) updated."
        persist()
    }

    public func selectedNotebooks() -> [NotebookItem] {
        notebooks.filter { selectedIDs.contains($0.id) }
    }

    private func persist() {
        do {
            try store.saveNotebooks(notebooks)
        } catch {
            statusMessage = "Your changes could not be saved: \(error.localizedDescription)"
        }
    }
}

public struct MainView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject public var viewModel: LibraryViewModel
    @ObservedObject public var uiState: AppUIState
    public let onToggleSettings: () -> Void
    public let onOpenGoogleLogin: () -> Void
    public let onOpenLinksManager: () -> Void
    public let onOpenShare: ([NotebookItem]) -> Void

    @State private var pendingRemoval: NotebookItem?

    public init(
        viewModel: LibraryViewModel,
        uiState: AppUIState,
        onToggleSettings: @escaping () -> Void,
        onOpenGoogleLogin: @escaping () -> Void,
        onOpenLinksManager: @escaping () -> Void,
        onOpenShare: @escaping ([NotebookItem]) -> Void
    ) {
        self.viewModel = viewModel
        self.uiState = uiState
        self.onToggleSettings = onToggleSettings
        self.onOpenGoogleLogin = onOpenGoogleLogin
        self.onOpenLinksManager = onOpenLinksManager
        self.onOpenShare = onOpenShare
    }

    public var body: some View {
        let palette = MonochromePalette(colorScheme: colorScheme)
        let filtered = viewModel.filteredOutput
        let paged = viewModel.pagedResult
        let sel = viewModel.selectionSummary

        VStack(alignment: .leading, spacing: 12) {
            // Top Header with Top-Right Share Button
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Foliocask")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(palette.foreground)
                    Text("100% Offline Private Notebook Bundler")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.foreground)
                }
                Spacer()
                Button("Google Login") { onOpenGoogleLogin() }
                    .buttonStyle(MonochromeButtonStyle(isSelected: false))
                Button("Links") { onOpenLinksManager() }
                    .buttonStyle(MonochromeButtonStyle(isSelected: false))
                Button("Settings") { onToggleSettings() }
                    .buttonStyle(MonochromeButtonStyle(isSelected: uiState.isSettingsVisible))
                Button("Share (\(sel.totalSelectedCount))") {
                    let chosen = viewModel.selectedNotebooks()
                    if chosen.isEmpty {
                        viewModel.statusMessage = "Select at least one notebook checkbox on the left (or click Select All) before clicking Share."
                    } else {
                        onOpenShare(chosen)
                    }
                }
                .buttonStyle(MonochromeButtonStyle(isSelected: sel.totalSelectedCount > 0))
            }
            .padding(.bottom, 8)
            .overlay(Rectangle().frame(height: 2).foregroundStyle(palette.foreground), alignment: .bottom)

            // MIT Boolean Search Box
            HStack(spacing: 8) {
                MonochromeTextField("Boolean search (AND, OR, NOT, -term, \"phrase\", *, ?, #, NEAR/3, title:)...", text: $viewModel.query)

                if !viewModel.query.isEmpty {
                    Button("Clear") { viewModel.query = "" }
                        .buttonStyle(MonochromeButtonStyle(isSelected: false))
                }
            }

            if let warn = filtered.warnings.first {
                Text("Search note: \(warn)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.foreground)
            }

            // Select All & Match Count Bar
            HStack {
                Button(sel.allVisibleSelected ? "Deselect All" : "Select All") {
                    viewModel.toggleSelectAll()
                }
                .buttonStyle(MonochromeButtonStyle(isSelected: sel.allVisibleSelected))

                if sel.indeterminate {
                    Text("(\(sel.selectedVisibleCount) of \(sel.visibleCount) matching selected)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                }

                Spacer()

                Text("\(filtered.results.count) of \(viewModel.notebooks.count) notebooks")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(palette.foreground)
            }

            // Notebook Rows (strictly <= 8 displayed per page)
            if paged.pageItems.isEmpty {
                VStack(spacing: 8) {
                    Text("No notebooks match your search.")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(palette.foreground)
                    Text("Try broadening your Boolean query, or click Google Login to sync from https://notebook.google.com/.")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.foreground)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.foreground, lineWidth: 2))
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(paged.pageItems) { nb in
                            let checked = viewModel.selectedIDs.contains(nb.id)
                            HStack(alignment: .center, spacing: 12) {
                                // Left-side accessible 24x24 checkbox
                                Button(action: { viewModel.toggleSelection(id: nb.id) }) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 5)
                                            .fill(checked ? palette.foreground : palette.background)
                                            .frame(width: 24, height: 24)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 5)
                                                    .stroke(palette.foreground, lineWidth: 2)
                                            )
                                        if checked {
                                            Text("✓")
                                                .font(.system(size: 14, weight: .black))
                                                .foregroundStyle(palette.background)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Select notebook \(nb.title)")
                                .accessibilityAddTraits(checked ? .isSelected : [])

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(nb.title)
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(palette.foreground)
                                        .lineLimit(1)
                                    if !nb.summary.isEmpty {
                                        Text(nb.summary)
                                            .font(.system(size: 12))
                                            .foregroundStyle(palette.foreground)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                                Button("Remove") {
                                    pendingRemoval = nb
                                }
                                .buttonStyle(MonochromeButtonStyle(isSelected: false))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(palette.background)
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.foreground, lineWidth: 2))
                        }
                    }
                }
            }

            // Bottom Pagination Bar (<= 8 results at any one time)
            HStack {
                Button("Prev") {
                    if paged.hasPrev { viewModel.currentPage = paged.page - 1 }
                }
                .buttonStyle(MonochromeButtonStyle(isSelected: false))
                .disabled(!paged.hasPrev)

                Spacer()

                Text("Page \(paged.page) of \(paged.totalPages) (\(paged.startIndex)–\(paged.endIndex) of \(paged.totalItems))")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(palette.foreground)

                Spacer()

                Button("Next") {
                    if paged.hasNext { viewModel.currentPage = paged.page + 1 }
                }
                .buttonStyle(MonochromeButtonStyle(isSelected: false))
                .disabled(!paged.hasNext)
            }
            .padding(.top, 6)
            .overlay(Rectangle().frame(height: 2).foregroundStyle(palette.foreground), alignment: .top)

            if !viewModel.statusMessage.isEmpty {
                Text(viewModel.statusMessage)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.foreground)
            }
        }
        .padding(18)
        .frame(minWidth: 940, maxWidth: .infinity, minHeight: 640, maxHeight: .infinity)
        .background(palette.background)
        .confirmationDialog(
            "Remove \"\(pendingRemoval?.title ?? "")\"?",
            isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
            presenting: pendingRemoval
        ) { nb in
            Button("Remove", role: .destructive) { viewModel.deleteNotebook(id: nb.id) }
        } message: { _ in
            Text("This deletes the notebook from this Mac and cannot be undone.")
        }
    }
}
