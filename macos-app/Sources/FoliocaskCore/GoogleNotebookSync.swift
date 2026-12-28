import Foundation

public struct SyncedNotebookPayload: Codable, Equatable, Sendable {
    public let id: String?
    public let title: String
    public let url: String?
    public let summary: String?
    public let updatedAt: String?
    public let sources: [NotebookSource]?
}

public enum GoogleNotebookSyncParser {
    /// Safe, read-only DOM extraction script executed ONLY when the user explicitly
    /// clicks "Sync Visible Notebooks" inside their signed-in Google Notebook WebView.
    public static let domExtractionScript: String = #"""
    (() => {
      const selectors = [
        '[data-notebook-id]',
        'project-button',
        'a[href*="/notebook/"]',
        'tr[role="row"]',
        '[role="listitem"]',
        'mat-card'
      ];
      const matched = new Set();
      const out = [];
      for (const sel of selectors) {
        const nodes = document.querySelectorAll(sel);
        for (const el of nodes) {
          let nested = false;
          for (const existing of matched) {
            if (existing.contains(el) || el.contains(existing)) {
              nested = true;
              break;
            }
          }
          if (nested) continue;
          const link = el.matches('a[href]') ? el : el.querySelector('a[href*="/notebook/"], a[href]');
          const href = link ? (link.href || link.getAttribute('href') || '') : '';
          const heading = el.querySelector('h1, h2, h3, h4, [role="heading"], .project-button-title, .title');
          const rawTitle = (heading ? heading.textContent : el.textContent) || '';
          const title = rawTitle.replace(/\s+/g, ' ').trim();
          if (!title || title.length < 2) continue;
          if (!href && !el.hasAttribute('data-notebook-id') && el.tagName.toLowerCase() !== 'project-button') continue;
          const idAttr = el.getAttribute('data-notebook-id') || '';
          const descEl = el.querySelector('p, .subtitle, .description');
          const summary = descEl ? (descEl.textContent || '').replace(/\s+/g, ' ').trim() : (el.getAttribute('aria-label') || '').trim();
          const timeEl = el.querySelector('time');
          const updatedAt = timeEl ? (timeEl.getAttribute('datetime') || '').trim() : '';
          matched.add(el);
          out.push({
            id: idAttr || null,
            title: title.slice(0, 180),
            url: href,
            summary: summary.slice(0, 500),
            updatedAt: updatedAt || null
          });
        }
      }
      return JSON.stringify(out);
    })();
    """#

    /// IDs must be the same on every sync, whatever order the page lists notebooks in.
    public static func deriveID(explicitID: String?, url: String?, title: String) -> String {
        if let exp = explicitID?.trimmingCharacters(in: .whitespacesAndNewlines), !exp.isEmpty {
            return exp.hasPrefix("nb_") ? exp : "nb_\(exp)"
        }
        if let u = url, let range = u.range(of: #"/notebook/([A-Za-z0-9_-]+)"#, options: .regularExpression) {
            let suffix = u[range].replacingOccurrences(of: "/notebook/", with: "")
            if !suffix.isEmpty { return "nb_\(suffix)" }
        }
        let slug = title.lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return "nb_\(slug.isEmpty ? "item" : String(slug.prefix(40)))_\(CryptoEngine.sha256Hex(title).prefix(8))"
    }

    static func isWebURL(_ text: String) -> Bool {
        text.range(of: #"^https?://[^\s/]+"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Parses the paste box: either a JSON array, or notebook URLs / titles separated by lines.
    /// URLs may also be separated by spaces, because a one-line field can flatten line breaks.
    public static func parsePasted(_ text: String) throws -> [NotebookItem] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("[") || trimmed.hasPrefix("{") {
            return try parse(jsonString: trimmed)
        }
        var seen = Set<String>()
        return trimmed.components(separatedBy: .newlines)
            .flatMap { line -> [String] in
                let words = line.split(whereSeparator: \.isWhitespace).map(String.init)
                return !words.isEmpty && words.allSatisfy(isWebURL) ? words : [words.joined(separator: " ")]
            }
            .filter { !$0.isEmpty }
            .compactMap { entry in
                let isURL = isWebURL(entry)
                let id = deriveID(explicitID: nil, url: entry, title: entry)
                guard seen.insert(id).inserted else { return nil }
                let title = isURL ? "Google Notebook (\(id))" : entry
                return NotebookItem(
                    id: id,
                    title: title,
                    sourceUrl: isURL ? entry : "",
                    summary: "Added from browser session",
                    sources: isURL ? [NotebookSource(title: title, url: entry, type: "google-notebook")] : [],
                    tags: ["google-notebook"]
                )
            }
    }

    public static func parse(jsonString: String) throws -> [NotebookItem] {
        guard let data = jsonString.data(using: .utf8) else { return [] }
        let rawList = try JSONDecoder().decode([SyncedNotebookPayload].self, from: data)
        var seen = Set<String>()
        var result: [NotebookItem] = []
        let nowISO = ISO8601DateFormatter().string(from: Date())

        for raw in rawList {
            let cleanTitle = raw.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanTitle.isEmpty else { continue }
            let rawURL = (raw.url ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanURL = isWebURL(rawURL) ? rawURL : ""
            let id = deriveID(explicitID: raw.id, url: cleanURL, title: cleanTitle)
            guard !seen.contains(id) else { continue }
            seen.insert(id)

            let sources = raw.sources ?? (cleanURL.isEmpty ? [] : [NotebookSource(title: cleanTitle, url: cleanURL, type: "google-notebook")])
            result.append(NotebookItem(
                id: id,
                title: cleanTitle,
                sourceUrl: cleanURL,
                summary: (raw.summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                notes: [],
                sources: sources,
                tags: ["google-notebook"],
                nested: false,
                updatedAt: (raw.updatedAt?.isEmpty == false ? raw.updatedAt! : nowISO)
            ))
        }
        return result
    }

    /// Merge newly synced notebooks into existing library, updating matching IDs/URLs
    /// and prepending new ones without duplicates.
    public static func merge(existing: [NotebookItem], synced: [NotebookItem]) -> (merged: [NotebookItem], addedCount: Int, updatedCount: Int) {
        var output = existing
        var newItems: [NotebookItem] = []
        var added = 0
        var updated = 0

        for item in synced {
            // Only a URL that names one notebook identifies it; the shared landing page does not.
            let hasOwnURL = item.sourceUrl.contains("/notebook/")
            if let idx = output.firstIndex(where: { $0.id == item.id || (hasOwnURL && $0.sourceUrl == item.sourceUrl) }) {
                output[idx].title = item.title
                if !item.sourceUrl.isEmpty { output[idx].sourceUrl = item.sourceUrl }
                if !item.summary.isEmpty { output[idx].summary = item.summary }
                let known = Set(output[idx].sources.map(\.url))
                output[idx].sources += item.sources.filter { !known.contains($0.url) }
                output[idx].updatedAt = item.updatedAt
                updated += 1
            } else {
                newItems.append(item)
                added += 1
            }
        }
        return (newItems + output, added, updated)
    }
}
