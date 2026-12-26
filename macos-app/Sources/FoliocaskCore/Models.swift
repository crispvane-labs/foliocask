import Foundation

public enum AppearanceMode: String, Codable, CaseIterable, Sendable {
    case light
    case dark
    case auto

    public var label: String {
        switch self {
        case .light: return "Light mode"
        case .dark: return "Dark mode"
        case .auto: return "Auto mode"
        }
    }
}

public enum ShortcutAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case focusSearch
    case toggleSelectAll
    case openShareSheet
    case toggleSettingsSidebar
    case openLinksManager

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .focusSearch: return "Focus Boolean Search"
        case .toggleSelectAll: return "Select / Deselect All"
        case .openShareSheet: return "Open Share Bundle Sheet"
        case .toggleSettingsSidebar: return "Toggle Settings Window"
        case .openLinksManager: return "Open Local Links Manager"
        }
    }
}

/// All shortcut keys are strictly unassigned (nil) by default.
public struct ShortcutMapping: Codable, Equatable, Sendable {
    public var bindings: [String: String]

    public init(bindings: [String: String] = [:]) {
        self.bindings = bindings
    }

    public func binding(for action: ShortcutAction) -> String? {
        let val = bindings[action.rawValue]?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (val?.isEmpty == false) ? val : nil
    }

    public mutating func setBinding(_ keyCombo: String?, for action: ShortcutAction) {
        let trimmed = keyCombo?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            bindings.removeValue(forKey: action.rawValue)
        } else {
            bindings[action.rawValue] = trimmed
        }
    }
}

public struct HelpTopic: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let body: String

    public init(id: String, title: String, body: String) {
        self.id = id
        self.title = title
        self.body = body
    }

    /// Standardized macOS Help topics: sorted alphabetically below Search Help.
    /// Excludes "About" (placed under the Foliocask app menu on macOS) and excludes
    /// search-operator reference items per Master Blueprint standards.
    public static let standardMacTopics: [HelpTopic] = [
        HelpTopic(
            id: "features-and-usage",
            title: "Features and Usage guide",
            body: "Foliocask for macOS runs 100% offline on your Mac. Add or import notebooks, filter them with MIT Boolean search operators, select rows using left checkboxes (or Select All then uncheck unwanted items) across 8-item pages, and click Share to generate either a local 127.0.0.1 loopback link or a self-contained .md/.html file."
        ),
        HelpTopic(
            id: "legal-and-licenses",
            title: "Legal & Licenses",
            body: "Foliocask source code is licensed under the MIT License. Foliocask is an independent offline macOS utility and is not affiliated with, endorsed by, or sponsored by Alphabet Inc., Google LLC, or Apple Inc. Non-excludable consumer guarantees under the Australian Consumer Law apply."
        ),
        HelpTopic(
            id: "privacy-and-security",
            title: "Privacy & Security",
            body: "100% offline, private, own-use architecture. Zero cloud servers, zero user accounts, zero analytics, and zero telemetry. Your built-in loopback server binds strictly to 127.0.0.1 so notebook data never leaves your Mac."
        ),
        HelpTopic(
            id: "report-a-concern",
            title: "Report a Concern",
            body: "For security vulnerabilities or bug reports, use Private Vulnerability Reporting on the repository or review SECURITY.md."
        ),
        HelpTopic(
            id: "third-party-notices",
            title: "Third Party Notices & Consent",
            body: "Built exclusively with Apple native frameworks (SwiftUI, AppKit, Network, CryptoKit, ServiceManagement) and zero third-party runtime dependencies."
        )
    ]

    public static func filter(_ query: String) -> [HelpTopic] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return standardMacTopics }
        return standardMacTopics.filter {
            $0.title.lowercased().contains(q) || $0.body.lowercased().contains(q)
        }
    }
}
