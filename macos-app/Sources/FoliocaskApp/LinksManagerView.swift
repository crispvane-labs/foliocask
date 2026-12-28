import AppKit
import SwiftUI
import UniformTypeIdentifiers
import FoliocaskCore

public struct LinksManagerView: View {
    @Environment(\.colorScheme) private var colorScheme
    public let linkStore: LocalLinkStore
    public let loopbackBaseURL: String

    @State private var links: [LocalBundleLink] = []
    @State private var filterText: String = ""
    @State private var statusMessage: String = ""
    @State private var exportedSuccess: Bool = false

    public init(linkStore: LocalLinkStore, loopbackBaseURL: String) {
        self.linkStore = linkStore
        self.loopbackBaseURL = loopbackBaseURL
    }

    private func reload() {
        links = linkStore.listLinks()
    }

    private func exportLinksAsMarkdown() {
        let md = linkStore.exportLinksMarkdown(baseURL: loopbackBaseURL)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = "foliocask-links.md"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try md.write(to: url, atomically: true, encoding: .utf8)
                exportedSuccess = true
                statusMessage = "Exported \(links.count) link(s) as Markdown note: \(url.lastPathComponent)"
            } catch {
                exportedSuccess = false
                statusMessage = "Export failed: \(error.localizedDescription)"
            }
        }
    }

    public var body: some View {
        let palette = MonochromePalette(colorScheme: colorScheme)
        let filtered = links.filter { item in
            let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !q.isEmpty else { return true }
            return item.title.lowercased().contains(q)
                || item.visibility.lowercased().contains(q)
                || item.status().lowercased().contains(q)
        }

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Local Links Manager")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(palette.foreground)
                    Text("100% Offline Loopback Server: \(loopbackBaseURL)")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(palette.foreground)
                }
                Spacer()
                Button("Export Links") {
                    exportLinksAsMarkdown()
                }
                .buttonStyle(MonochromeButtonStyle(isSelected: exportedSuccess))

                Button("Open /manage in Browser") {
                    if let u = URL(string: "\(loopbackBaseURL)/manage") {
                        NSWorkspace.shared.open(u)
                    }
                }
                .buttonStyle(MonochromeButtonStyle(isSelected: false))

                Button("Refresh") { reload() }
                    .buttonStyle(MonochromeButtonStyle(isSelected: false))
            }
            .padding(.bottom, 8)
            .overlay(Rectangle().frame(height: 2).foregroundStyle(palette.foreground), alignment: .bottom)

            MonochromeTextField("Filter local links by title, visibility, or status...", text: $filterText, padding: 8)

            if !statusMessage.isEmpty {
                Text(statusMessage)
                    .font(.system(size: 12, weight: .semibold))
                    .textSelection(.enabled)
                    .foregroundStyle(palette.foreground)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.foreground, lineWidth: 2))
            }

            if filtered.isEmpty {
                VStack(spacing: 8) {
                    Text("No local links found.")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(palette.foreground)
                    Text("Select notebooks in the main window and click Share to create a 127.0.0.1 link.")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.foreground)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.foreground, lineWidth: 2))
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(filtered) { item in
                            let currentStatus = item.status()
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(item.title)
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(palette.foreground)
                                    Spacer()
                                    Text("\(item.visibility.uppercased())\(item.e2ee ? " + E2EE" : "") • \(currentStatus.uppercased())")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(palette.foreground)
                                }
                                Text("Notebooks: \(item.notebookCount) | Reads: \(item.maxReads.map { "\(item.readCount)/\($0)" } ?? "\(item.readCount)") | Expires: \(item.expiresAt ?? "Never")")
                                    .font(.system(size: 12))
                                    .foregroundStyle(palette.foreground)

                                if currentStatus == "active" {
                                    HStack(spacing: 8) {
                                        if item.visibility == "public" {
                                            Button("Copy URL") {
                                                let url = "\(loopbackBaseURL)/s/\(item.id)"
                                                NSPasteboard.general.clearContents()
                                                NSPasteboard.general.setString(url, forType: .string)
                                                statusMessage = "Copied Public URL: \(url)"
                                            }
                                            .buttonStyle(MonochromeButtonStyle(isSelected: false))
                                        } else {
                                            Button("Rotate Link") {
                                                if let newPath = linkStore.rotatePrivateToken(id: item.id) {
                                                    let newURL = "\(loopbackBaseURL)\(newPath)"
                                                    NSPasteboard.general.clearContents()
                                                    NSPasteboard.general.setString(newURL, forType: .string)
                                                    statusMessage = "Rotated Private Link (copied to clipboard; old link invalidated): \(newURL)"
                                                    reload()
                                                }
                                            }
                                            .buttonStyle(MonochromeButtonStyle(isSelected: false))
                                        }

                                        Button("Never Expire") {
                                            linkStore.updateExpiry(id: item.id, expiresAt: nil)
                                            statusMessage = "Updated expiry to Never Expire for \(item.title)."
                                            reload()
                                        }
                                        .buttonStyle(MonochromeButtonStyle(isSelected: item.expiresAt == nil))

                                        Button("Delete / Revoke") {
                                            linkStore.revokeAndDelete(id: item.id)
                                            statusMessage = "Revoked & wiped \(item.title) (now returns HTTP 410 Gone)."
                                            reload()
                                        }
                                        .buttonStyle(MonochromeButtonStyle(isSelected: false))
                                    }
                                }
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.foreground, lineWidth: 2))
                        }
                    }
                }
            }
        }
        .padding(20)
        .background(palette.background)
        .frame(minWidth: 880, maxWidth: .infinity, minHeight: 580, maxHeight: .infinity)
        .onAppear { reload() }
    }
}
