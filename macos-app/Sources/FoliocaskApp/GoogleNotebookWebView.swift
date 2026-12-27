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

    @State private var activeSite: String = "notebook.google.com"
    @State private var copiedScript: Bool = false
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

    private func buildBrowserSyncSnippet() -> String {
        let endpoint = "\(loopbackBaseURL)/api/local-sync?token=\(syncToken)"
        return """
        (() => {
          const selectors = ['[data-notebook-id]','project-button','a[href*="/notebook/"]','tr[role="row"]','[role="listitem"]','mat-card'];
          const matched = new Set(); const out = [];
          for (const sel of selectors) {
            for (const el of document.querySelectorAll(sel)) {
              let nested = false;
              for (const ex of matched) { if (ex.contains(el) || el.contains(ex)) { nested = true; break; } }
              if (nested) continue;
              const link = el.matches('a[href]') ? el : el.querySelector('a[href*="/notebook/"], a[href]');
              const href = link ? (link.href || link.getAttribute('href') || '') : '';
              const h = el.querySelector('h1,h2,h3,h4,[role="heading"],.project-button-title,.title');
              const title = ((h ? h.textContent : el.textContent) || '').replace(/\\s+/g, ' ').trim();
              if (!title || title.length < 2) continue;
              if (!href && !el.hasAttribute('data-notebook-id') && el.tagName.toLowerCase() !== 'project-button') continue;
              matched.add(el);
              out.push({ id: el.getAttribute('data-notebook-id') || null, title: title.slice(0,180), url: href || location.href, summary: (el.getAttribute('aria-label') || '').trim() });
            }
          }
          fetch('\(endpoint)', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(out) })
            .then(r => r.json()).then(d => alert('Foliocask synced ' + (d.synced || 0) + ' notebook(s) to macOS app!'))
            .catch(e => alert('Foliocask sync failed: ' + e.message));
        })();
        """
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

                // Step 2: Authorize & Sync Locally over 127.0.0.1
                VStack(alignment: .leading, spacing: 10) {
                    Text("Step 2 — Send Signed-In Notebooks to Foliocask (100% Local 127.0.0.1)")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(palette.foreground)
                    Text("Once signed in on your browser, click Copy Local Sync Script below and run it in your browser's DevTools Console (or bookmarklet) to push all visible notebooks directly into Foliocask at \(loopbackBaseURL) with a one-time session token.")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.foreground)
                    HStack(spacing: 10) {
                        Button(copiedScript ? "Copied Local Sync Script" : "Copy Local Sync Script") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(buildBrowserSyncSnippet(), forType: .string)
                            copiedScript = true
                            statusMessage = "Copied 127.0.0.1 sync script to clipboard. Paste into your browser Console on NotebookLM to sync."
                        }
                        .buttonStyle(MonochromeButtonStyle(isSelected: copiedScript))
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
        .frame(minWidth: 680, minHeight: 500)
    }
}
