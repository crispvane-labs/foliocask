import Foundation

public struct PiiFinding: Equatable, Sendable {
    public let type: String
    public let severity: String
    public let notebookID: String
    public let notebookTitle: String
    public let field: String
    public let count: Int
}

public struct PiiScanReport: Equatable, Sendable {
    public let findings: [PiiFinding]
    public let totalFindings: Int
    public let hasSecrets: Bool
}

public enum PiiScanner {
    private struct Rule {
        let type: String
        let severity: String
        let replacement: String
        let pattern: String
    }

    private static let rules: [Rule] = [
        Rule(
            type: "private_key",
            severity: "secret",
            replacement: "[REDACTED_PRIVATE_KEY]",
            pattern: #"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z0-9 ]*PRIVATE KEY-----"#
        ),
        Rule(
            type: "api_key",
            severity: "secret",
            replacement: "[REDACTED_SECRET]",
            pattern: #"\b(?:AIza[0-9A-Za-z_-]{32,45}|sk-[0-9A-Za-z_-]{20,}|ghp_[0-9A-Za-z]{36}|gho_[0-9A-Za-z]{36}|xox[baprs]-[0-9A-Za-z-]{10,}|AKIA[0-9A-Z]{16})\b"#
        ),
        Rule(
            type: "bearer_token",
            severity: "secret",
            replacement: "Bearer [REDACTED_TOKEN]",
            pattern: #"\bBearer\s+[A-Za-z0-9._-]{20,}\b"#
        ),
        Rule(
            type: "jwt",
            severity: "secret",
            replacement: "[REDACTED_JWT]",
            pattern: #"\beyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b"#
        ),
        Rule(
            type: "local_path",
            severity: "pii",
            replacement: "[REDACTED_PATH]",
            pattern: "(?:" + "/" + #"(?:Users|home)/[A-Za-z0-9._-]+(?:/[^\s"'<>|)]*)*|[A-Za-z]:\\Users\\[A-Za-z0-9._-]+(?:\\[^\s"'<>|)]*)*)"#
        ),
        Rule(
            type: "email",
            severity: "pii",
            replacement: "[REDACTED_EMAIL]",
            pattern: #"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b"#
        ),
        Rule(
            type: "phone",
            severity: "pii",
            replacement: "[REDACTED_PHONE]",
            pattern: #"(?<!\w)(?:\+?\d{1,3}[\s.-]?)?(?:\(\d{2,4}\)|\d{2,4})[\s.-]\d{3,4}[\s.-]\d{3,4}(?!\w)"#
        )
    ]

    public static func scan(_ notebooks: [NotebookItem]) -> PiiScanReport {
        var findings: [PiiFinding] = []

        func scanField(_ text: String, nb: NotebookItem, field: String) {
            guard !text.isEmpty else { return }
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            for rule in rules {
                guard let re = try? NSRegularExpression(pattern: rule.pattern) else { continue }
                let count = re.numberOfMatches(in: text, range: range)
                if count > 0 {
                    findings.append(PiiFinding(
                        type: rule.type,
                        severity: rule.severity,
                        notebookID: nb.id,
                        notebookTitle: nb.title,
                        field: field,
                        count: count
                    ))
                }
            }
        }

        for nb in notebooks {
            scanField(nb.title, nb: nb, field: "title")
            scanField(nb.summary, nb: nb, field: "summary")
            scanField(nb.sourceUrl, nb: nb, field: "sourceUrl")
            for (idx, tag) in nb.tags.enumerated() {
                scanField(tag, nb: nb, field: "tags[\(idx)]")
            }
            for (idx, note) in nb.notes.enumerated() {
                scanField(note.title, nb: nb, field: "notes[\(idx)].title")
                scanField(note.body, nb: nb, field: "notes[\(idx)].body")
            }
            for (idx, src) in nb.sources.enumerated() {
                scanField(src.title, nb: nb, field: "sources[\(idx)].title")
                scanField(src.url, nb: nb, field: "sources[\(idx)].url")
            }
        }

        let total = findings.reduce(0) { $0 + $1.count }
        let hasSecrets = findings.contains { $0.severity == "secret" }
        return PiiScanReport(findings: findings, totalFindings: total, hasSecrets: hasSecrets)
    }

    public static func redactText(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var output = text
        for rule in rules {
            guard let re = try? NSRegularExpression(pattern: rule.pattern) else { continue }
            let range = NSRange(output.startIndex..<output.endIndex, in: output)
            output = re.stringByReplacingMatches(in: output, range: range, withTemplate: rule.replacement)
        }
        return output
    }

    public static func redact(_ notebooks: [NotebookItem]) -> [NotebookItem] {
        notebooks.map { nb in
            var copy = nb
            copy.title = redactText(nb.title)
            copy.summary = redactText(nb.summary)
            copy.sourceUrl = redactText(nb.sourceUrl)
            copy.tags = nb.tags.map(redactText)
            copy.notes = nb.notes.map { NotebookNote(id: $0.id, title: redactText($0.title), body: redactText($0.body)) }
            copy.sources = nb.sources.map { NotebookSource(id: $0.id, title: redactText($0.title), url: redactText($0.url), type: $0.type) }
            return copy
        }
    }
}
