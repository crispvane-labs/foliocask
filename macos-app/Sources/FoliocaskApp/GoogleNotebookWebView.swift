import AppKit
import SwiftUI
import FoliocaskCore

/// Default-Browser Google Sign-In & Local 127.0.0.1 Sync Window.
/// Opens notebook.google.com / notebooklm.google.com directly in the user's default
/// macOS browser (Chrome/Safari) so Google Passkeys work 100% natively, then receives
/// user-authorized notebooks locally over 127.0.0.1 (never leaving the Mac).
public struct GoogleNotebookLoginView: View {
    @Environment(\.colorScheme) private var colorScheme
    public let loopbackBaseURL: String
    public let syncToken: String
    public let onSynced: ([NotebookItem]) -> Void

    @State private var activeSite: String? = nil
    @State private var isPushing: Bool = false
    @State private var pushedSuccess: Bool = false
    @State private var pastedInput: String = ""
    @State private var statusMessage: String = "Click notebook.google.com or notebooklm.google.com to sign in with your default browser (Passkeys supported natively)."

    public init(
        loopbackBaseURL: String,
        syncToken: String,
        onSynced: @escaping ([NotebookItem]) -> Void
    ) {
        self.loopbackBaseURL = loopbackBaseURL
        self.syncToken = syncToken
        self.onSynced = onSynced
    }

    private func openInDefaultBrowser(_ urlString: String, label: String) {
        activeSite = label
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
            statusMessage = "Opened \(label) in your default web browser. Sign in with Passkey/Google there, then sync back below."
        }
    }

    private func pushVisibleNotebooks() {
        isPushing = true
        pushedSuccess = false
        statusMessage = "Reading visible notebooks from your open Google Notebook browser tab..."

        Task.detached(priority: .userInitiated) {
            let result = BrowserNotebookBridge.pullVisibleNotebooks()
            await MainActor.run {
                isPushing = false
                switch result {
                case .success(let items):
                    onSynced(items)
                    pushedSuccess = true
                    statusMessage = "Pushed \(items.count) visible notebook(s) into Foliocask!"
                case .failure(let err):
                    pushedSuccess = false
                    statusMessage = err.localizedDescription
                }
            }
        }
    }

    private func importPasted() {
        let trimmed = pastedInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            statusMessage = "Paste one or more Google Notebook URLs (one per line) or JSON first."
            return
        }

        if trimmed.hasPrefix("["), let parsed = try? GoogleNotebookSyncParser.parse(jsonString: trimmed), !parsed.isEmpty {
            onSynced(parsed)
            pastedInput = ""
            statusMessage = "Imported \(parsed.count) notebook(s) from pasted JSON."
            return
        }

        let lines = trimmed.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var items: [NotebookItem] = []
        for (idx, line) in lines.enumerated() {
            let id = GoogleNotebookSyncParser.deriveID(explicitID: nil, url: line, title: line, fallbackIndex: idx)
            let title = line.hasPrefix("http") ? "Google Notebook (\(id))" : line
            items.append(NotebookItem(
                id: id,
                title: title,
                sourceUrl: line.hasPrefix("http") ? line : "",
                summary: "Added from browser session",
                sources: line.hasPrefix("http") ? [NotebookSource(title: title, url: line, type: "google-notebook")] : [],
                tags: ["google-notebook"]
            ))
        }

        if !items.isEmpty {
            onSynced(items)
            pastedInput = ""
            statusMessage = "Imported \(items.count) notebook link(s) into your offline library."
        }
    }

    public var body: some View {
        let palette = MonochromePalette(colorScheme: colorScheme)

        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Google Notebook Sign-In & Local Sync")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(palette.foreground)

                // Step 1: Open in Default Web Browser (Passkey-Compatible)
                VStack(alignment: .leading, spacing: 10) {
                    Text("Step 1 — Sign In via Your Default Web Browser (Passkey Supported)")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(palette.foreground)
                    Text("Click either button below to open Google Notebook in your Mac's default web browser (Chrome or Safari), where Passkeys and 2-Step Verification work natively.")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.foreground)
                    HStack(spacing: 10) {
                        Button("notebook.google.com") {
                            openInDefaultBrowser("https://notebook.google.com/", label: "notebook.google.com")
                        }
                        .buttonStyle(MonochromeButtonStyle(isSelected: activeSite == "notebook.google.com"))

                        Button("notebooklm.google.com") {
                            openInDefaultBrowser("https://notebooklm.google.com/", label: "notebooklm.google.com")
                        }
                        .buttonStyle(MonochromeButtonStyle(isSelected: activeSite == "notebooklm.google.com"))
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.foreground, lineWidth: 2))

                // Step 2: Single-Click Automated Push into Foliocask
                VStack(alignment: .leading, spacing: 10) {
                    Text("Step 2 — Push Signed-In Notebooks into Foliocask (100% Local)")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(palette.foreground)
                    Text("Once signed in on Google Chrome or Safari with your notebooks visible, click the button below to automatically pull all visible notebooks into Foliocask.")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.foreground)
                    HStack(spacing: 10) {
                        Button(isPushing ? "Pushing notebooks..." : "Push all visible notebooks into Foliocask") {
                            pushVisibleNotebooks()
                        }
                        .buttonStyle(MonochromeButtonStyle(isSelected: pushedSuccess))
                        .disabled(isPushing)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.foreground, lineWidth: 2))

                // Step 3: Direct Paste Fallback (URLs or JSON)
                VStack(alignment: .leading, spacing: 10) {
                    Text("Or Paste Notebook URLs / JSON Directly")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(palette.foreground)
                    MonochromeTextField("Paste NotebookLM URLs (one per line) or JSON...", text: $pastedInput, padding: 9)
                    Button("Import Pasted Notebooks") {
                        importPasted()
                    }
                    .buttonStyle(MonochromeButtonStyle(isSelected: false))
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.foreground, lineWidth: 2))

                Text(statusMessage)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.foreground)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.foreground, lineWidth: 2))
            }
            .padding(20)
        }
        .background(palette.background)
        .frame(minWidth: 740, maxWidth: .infinity, minHeight: 560, maxHeight: .infinity)
    }
}
