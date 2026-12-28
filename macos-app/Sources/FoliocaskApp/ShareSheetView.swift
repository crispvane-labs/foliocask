import AppKit
import SwiftUI
import UniformTypeIdentifiers
import FoliocaskCore

public struct ShareSheetView: View {
    @Environment(\.colorScheme) private var colorScheme
    public let notebooks: [NotebookItem]
    public let linkStore: LocalLinkStore
    /// Nil while the loopback server is not running.
    public let loopbackBaseURL: String?
    public let onClose: () -> Void
    public let onOpenLinksManager: () -> Void

    @State private var bundleTitle: String
    @State private var visibility: String = "private"
    @State private var expiryPreset: ExpiryPreset = .oneDay
    @State private var maxDepth: Int = 3
    @State private var maxReadsText: String = ""
    @State private var e2eeEnabled: Bool = false
    @State private var passphrase: String = ""
    @State private var redactPii: Bool

    @State private var generatedURL: String = ""
    @State private var copiedLink: Bool = false
    @State private var copiedMarkdown: Bool = false
    @State private var statusMessage: String = ""

    private let piiReport: PiiScanReport

    public init(
        notebooks: [NotebookItem],
        linkStore: LocalLinkStore,
        loopbackBaseURL: String?,
        onClose: @escaping () -> Void,
        onOpenLinksManager: @escaping () -> Void
    ) {
        self.notebooks = notebooks
        self.linkStore = linkStore
        self.loopbackBaseURL = loopbackBaseURL
        self.onClose = onClose
        self.onOpenLinksManager = onOpenLinksManager

        let report = PiiScanner.scan(notebooks)
        self.piiReport = report
        let defaultTitle = notebooks.count == 1
            ? notebooks[0].title
            : "\(notebooks.count) Bundled Notebooks (\(notebooks.first?.title ?? "Foliocask"))"
        self._bundleTitle = State(initialValue: defaultTitle)
        self._redactPii = State(initialValue: report.hasSecrets)
    }

    /// The title is prefilled from a notebook title, so it needs the same redaction as the content.
    private var sharedTitle: String {
        let title = redactPii ? PiiScanner.redactText(bundleTitle) : bundleTitle
        return title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Foliocask Bundle" : title
    }

    private func withArtifacts(_ action: (_ markdown: String, _ html: String) -> Void) {
        do {
            let art = try buildArtifacts()
            action(art.markdown, art.html)
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func createLink() {
        guard let baseURL = loopbackBaseURL else {
            statusMessage = "The local 127.0.0.1 server is not running, so no link was created. Reopen Foliocask and try again."
            return
        }
        do {
            let isPrivate = visibility == "private"
            let maxReads = isPrivate ? try LocalLinkStore.parseMaxReads(maxReadsText) : nil
            let art = try buildArtifacts()
            let envelope = isPrivate && e2eeEnabled
                ? try CryptoEngine.encrypt(plaintext: art.markdown, passphrase: passphrase)
                : nil
            let created = linkStore.createLink(
                title: sharedTitle,
                visibility: visibility,
                e2ee: envelope != nil,
                notebookCount: art.bundle.notebooks.count,
                expiresAt: art.expiresAt,
                maxReads: maxReads,
                markdown: art.markdown,
                bundleJSON: art.json,
                ciphertext: envelope
            )
            generatedURL = "\(baseURL)\(created.sharePath)"
            copiedLink = false
            statusMessage = "Created local 127.0.0.1 link (\(visibility.uppercased()))."
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func buildArtifacts() throws -> (bundle: MatryoshkaBundle, markdown: String, html: String, json: String, expiresAt: String?) {
        let sourceNotebooks = redactPii ? PiiScanner.redact(notebooks) : notebooks
        let expiresAt = try CryptoEngine.computeExpiryISO(preset: expiryPreset)
        let built = MatryoshkaBundler.build(
            notebooks: sourceNotebooks,
            visibility: visibility,
            expiresAt: expiresAt,
            maxDepth: maxDepth
        )
        let md = MatryoshkaBundler.renderMarkdown(built.bundle)
        let html = MatryoshkaBundler.renderStandaloneHTML(title: sharedTitle, bundle: built.bundle, markdown: md)
        let jsonData = try JSONEncoder().encode(built.bundle)
        let jsonStr = String(data: jsonData, encoding: .utf8) ?? "{}"
        return (built.bundle, md, html, jsonStr, expiresAt)
    }

    private func exportFile(extension ext: String, content: String, utType: UTType) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [utType]
        let safeName = sharedTitle
            .replacingOccurrences(of: "[^A-Za-z0-9_-]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        panel.nameFieldStringValue = "\(safeName.isEmpty ? "foliocask-bundle" : safeName).\(ext)"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try content.write(to: url, atomically: true, encoding: .utf8)
                statusMessage = "Exported offline .\(ext) file: \(url.lastPathComponent)"
            } catch {
                statusMessage = "Export failed: \(error.localizedDescription)"
            }
        }
    }

    public var body: some View {
        let palette = MonochromePalette(colorScheme: colorScheme)

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Share Offline Matryoshka Bundle (\(notebooks.count))")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(palette.foreground)
                    Spacer()
                    Button("Close") { onClose() }
                        .buttonStyle(MonochromeButtonStyle(isSelected: false))
                }

                // Bundle Title
                VStack(alignment: .leading, spacing: 4) {
                    Text("Bundle Title")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(palette.foreground)
                    MonochromeTextField("Bundle Title", text: $bundleTitle, padding: 8)
                }

                // Local Pre-Share PII/Secret Scan
                if piiReport.totalFindings > 0 {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Local Pre-Share Scan: \(piiReport.totalFindings) potential PII/secret item(s) found")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(palette.foreground)
                        let types = Array(Set(piiReport.findings.map(\.type))).sorted().joined(separator: ", ")
                        Text("Detected: \(types)")
                            .font(.system(size: 12))
                            .foregroundStyle(palette.foreground)
                        Button("Redact Detected PII & Secrets") {
                            redactPii.toggle()
                        }
                        .buttonStyle(MonochromeButtonStyle(isSelected: redactPii))
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.foreground, lineWidth: 2))
                }

                // Visibility
                VStack(alignment: .leading, spacing: 6) {
                    Text("Local Link Visibility (127.0.0.1 Only)")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(palette.foreground)
                    HStack(spacing: 8) {
                        Button("Private (256-bit Link)") { visibility = "private" }
                            .buttonStyle(MonochromeButtonStyle(isSelected: visibility == "private"))
                        Button("Public (Short Link)") {
                            visibility = "public"
                            e2eeEnabled = false
                        }
                        .buttonStyle(MonochromeButtonStyle(isSelected: visibility == "public"))
                    }
                }

                // Expiry & Depth
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Expiry (API-Key Style)")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(palette.foreground)
                        Picker("Expiry", selection: $expiryPreset) {
                            ForEach([ExpiryPreset.oneHour, .oneDay, .sevenDays, .thirtyDays, .never], id: \.self) { p in
                                Text(p.label).tag(p)
                            }
                        }
                        .labelsHidden()
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Matryoshka Max Depth")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(palette.foreground)
                        Picker("Depth", selection: $maxDepth) {
                            ForEach(1...5, id: \.self) { d in
                                Text(d == 3 ? "3 levels (Recommended)" : "\(d) level\(d == 1 ? "" : "s")").tag(d)
                            }
                        }
                        .labelsHidden()
                    }
                }

                // Private Options
                if visibility == "private" {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Optional Max-Read Cap (blank = Unlimited)")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(palette.foreground)
                        MonochromeTextField("e.g. 5", text: $maxReadsText, padding: 8)

                        Button("Optional E2EE Passphrase Mode (AES-256-GCM)") {
                            e2eeEnabled.toggle()
                        }
                        .buttonStyle(MonochromeButtonStyle(isSelected: e2eeEnabled))

                        if e2eeEnabled {
                            MonochromeSecureField("Passphrase (min 8 chars)", text: $passphrase)
                            Text("Encrypts the 127.0.0.1 link only. Exported files and copied Markdown are not encrypted. To read an encrypted link, open Links and choose Decrypt.")
                                .font(.system(size: 12))
                                .foregroundStyle(palette.foreground)
                        }
                    }
                    .padding(12)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.foreground, lineWidth: 2))
                }

                // Offline Actions
                VStack(alignment: .leading, spacing: 8) {
                    Text("100% Offline Outputs (Never Leaves Your Mac)")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(palette.foreground)
                    HStack(spacing: 8) {
                        Button("Create 127.0.0.1 Link") { createLink() }
                        .buttonStyle(MonochromeButtonStyle(isSelected: !generatedURL.isEmpty))

                        Button("Export .md File") {
                            withArtifacts { markdown, _ in
                                exportFile(extension: "md", content: markdown, utType: UTType(filenameExtension: "md") ?? .plainText)
                            }
                        }
                        .buttonStyle(MonochromeButtonStyle(isSelected: false))

                        Button("Export .html File") {
                            withArtifacts { _, html in
                                exportFile(extension: "html", content: html, utType: .html)
                            }
                        }
                        .buttonStyle(MonochromeButtonStyle(isSelected: false))

                        Button(copiedMarkdown ? "Copied Markdown" : "Copy Markdown") {
                            withArtifacts { markdown, _ in
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(markdown, forType: .string)
                                copiedMarkdown = true
                                statusMessage = "Copied Matryoshka Markdown digest to clipboard."
                            }
                        }
                        .buttonStyle(MonochromeButtonStyle(isSelected: copiedMarkdown))
                    }
                }

                // Generated Local 127.0.0.1 Link Box
                if !generatedURL.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Local 127.0.0.1 Loopback Link (Ready for Local AI Tools & Browser)")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(palette.foreground)
                        Text(generatedURL)
                            .font(.system(size: 12, design: .monospaced))
                            .textSelection(.enabled)
                            .foregroundStyle(palette.foreground)
                        HStack(spacing: 8) {
                            Button(copiedLink ? "Copied Link" : "Copy Link") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(generatedURL, forType: .string)
                                copiedLink = true
                            }
                            .buttonStyle(MonochromeButtonStyle(isSelected: copiedLink))

                            Button("Open in Browser") {
                                if let u = URL(string: generatedURL) {
                                    NSWorkspace.shared.open(u)
                                }
                            }
                            .buttonStyle(MonochromeButtonStyle(isSelected: false))

                            Button("Manage Links") {
                                onOpenLinksManager()
                            }
                            .buttonStyle(MonochromeButtonStyle(isSelected: false))
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.foreground, lineWidth: 2))
                }

                if !statusMessage.isEmpty {
                    Text(statusMessage)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                }
            }
            .padding(20)
        }
        .frame(minWidth: 700, maxWidth: .infinity, minHeight: 600, maxHeight: .infinity)
        .background(palette.background)
    }
}
