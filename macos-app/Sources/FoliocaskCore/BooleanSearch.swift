import Foundation

/// Native Swift MIT Libraries Boolean & Standard Search Operators Engine
/// Supports: AND (explicit/implicit), OR, NOT / AND NOT / -term, (...), "...",
/// wildcards (*, ?, #), proximity (NEAR/n, W/n), and field qualifiers (title:, source:, note:, tag:, nested:, date:).
public enum BooleanSearch {
    private static let knownFields: Set<String> = ["title", "source", "note", "tag", "nested", "date"]

    /// Longer queries are cut here, which also bounds parser and evaluator recursion.
    private static let maxTokens = 500

    /// One word of a query, compiled once so that matching does not rebuild the regex per notebook.
    private struct WordPattern {
        let text: String
        let regex: NSRegularExpression?
        /// Bare terms also match inside longer words; words in a phrase must match whole words.
        let allowsSubstring: Bool

        func matches(_ word: String) -> Bool {
            if let regex {
                return regex.firstMatch(in: word, range: NSRange(word.startIndex..<word.endIndex, in: word)) != nil
            }
            return allowsSubstring ? word.contains(text) : word == text
        }
    }

    private enum Token {
        case lparen
        case rparen
        case and
        case or
        case not
        case proximity(ordered: Bool, distance: Int)
        case words([WordPattern])
        /// Applies a word field (title:, source:, note:, tag:) to the term, phrase or group that follows.
        case scope(field: String)
        /// nested: and date: take a plain value.
        case field(name: String, value: String)
    }

    private indirect enum AST {
        case and(AST, AST)
        case or(AST, AST)
        case not(AST)
        case words([WordPattern])
        case proximity(ordered: Bool, distance: Int, left: [WordPattern], right: [WordPattern])
        case scoped(field: String, AST)
        case field(name: String, value: String)
    }

    public struct FilterOutput: Sendable {
        public let results: [NotebookItem]
        public let warnings: [String]
    }

    public static func filter(_ notebooks: [NotebookItem], query: String) -> FilterOutput {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return FilterOutput(results: notebooks, warnings: [])
        }
        var warnings: [String] = []
        let tokens = tokenize(trimmed, warnings: &warnings)
        guard !tokens.isEmpty else {
            return FilterOutput(results: notebooks, warnings: warnings)
        }
        var pos = 0
        let ast = parseOr(tokens: tokens, pos: &pos, warnings: &warnings)
        while pos < tokens.count {
            pos += 1
            warnings.append("Ignored unexpected trailing token.")
        }
        guard let root = ast else {
            return FilterOutput(results: notebooks, warnings: warnings)
        }
        let matched = notebooks.filter { eval(root, notebook: NormalizedNotebook($0)) }
        return FilterOutput(results: matched, warnings: warnings)
    }

    // MARK: - Tokenizer
    private static func tokenize(_ query: String, warnings: inout [String]) -> [Token] {
        var tokens: [Token] = []
        // macOS and web pages often turn straight quotes into curly ones.
        let chars = query.map { "\u{201C}\u{201D}\u{201E}".contains($0) ? "\"" : $0 }
        var i = 0

        while i < chars.count {
            guard tokens.count < maxTokens else {
                warnings.append("Query is too long; only the first \(maxTokens) terms were used.")
                break
            }
            let ch = chars[i]
            if ch.isWhitespace {
                i += 1
                continue
            }
            if ch == "(" {
                tokens.append(.lparen)
                i += 1
                continue
            }
            if ch == ")" {
                tokens.append(.rparen)
                i += 1
                continue
            }
            if ch == "-" && i + 1 < chars.count && !chars[i + 1].isWhitespace {
                tokens.append(.not)
                i += 1
                continue
            }
            if ch == "\"" {
                let start = i + 1
                var end = start
                var closed = false
                while end < chars.count {
                    if chars[end] == "\"" {
                        closed = true
                        break
                    }
                    end += 1
                }
                let phrase = String(chars[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !closed {
                    warnings.append("Unclosed quotation mark; treated remainder of query as phrase.")
                }
                let patterns = phrasePatterns(phrase)
                if !patterns.isEmpty {
                    tokens.append(.words(patterns))
                }
                i = closed ? end + 1 : chars.count
                continue
            }

            let start = i
            while i < chars.count && !chars[i].isWhitespace && chars[i] != "(" && chars[i] != ")" && chars[i] != "\"" {
                i += 1
            }
            let word = String(chars[start..<i])
            if word.isEmpty {
                i += 1
                continue
            }

            if let colonIdx = word.firstIndex(of: ":"), colonIdx > word.startIndex {
                let fieldName = String(word[..<colonIdx]).lowercased()
                if knownFields.contains(fieldName) {
                    var fieldVal = String(word[word.index(after: colonIdx)...])
                    var isPhrase = false
                    if fieldVal.isEmpty && i < chars.count && chars[i] == "\"" {
                        let pStart = i + 1
                        var pEnd = pStart
                        var closed = false
                        while pEnd < chars.count {
                            if chars[pEnd] == "\"" {
                                closed = true
                                break
                            }
                            pEnd += 1
                        }
                        fieldVal = String(chars[pStart..<pEnd]).trimmingCharacters(in: .whitespacesAndNewlines)
                        isPhrase = true
                        if !closed {
                            warnings.append("Unclosed quotation mark in \(fieldName): qualifier.")
                        }
                        i = closed ? pEnd + 1 : chars.count
                    }
                    let isWordField = fieldName != "nested" && fieldName != "date"
                    if !isWordField, !fieldVal.isEmpty {
                        tokens.append(.field(name: fieldName, value: fieldVal))
                        continue
                    }
                    if isWordField, fieldVal.isEmpty, !isPhrase, i < chars.count, chars[i] == "(" {
                        tokens.append(.scope(field: fieldName))
                        continue
                    }
                    let patterns = isPhrase ? phrasePatterns(fieldVal) : termPatterns(fieldVal)
                    if isWordField, !patterns.isEmpty {
                        tokens.append(.scope(field: fieldName))
                        tokens.append(.words(patterns))
                        continue
                    }
                    warnings.append("Ignored \(fieldName): because it has no value.")
                    continue
                }
            }

            if word == "AND" { tokens.append(.and); continue }
            if word == "OR" { tokens.append(.or); continue }
            if word == "NOT" { tokens.append(.not); continue }

            if word.hasPrefix("NEAR/"), let dist = Int(word.dropFirst(5)), dist >= 0 {
                tokens.append(.proximity(ordered: false, distance: dist))
                continue
            }
            if word.hasPrefix("W/"), let dist = Int(word.dropFirst(2)), dist >= 0 {
                tokens.append(.proximity(ordered: true, distance: dist))
                continue
            }

            let patterns = termPatterns(word)
            if patterns.isEmpty {
                warnings.append("Ignored \"\(word)\" because it contains no letters or digits.")
            } else {
                tokens.append(.words(patterns))
            }
        }

        return tokens
    }

    // MARK: - Recursive Descent Parser
    private static func canStartPrimary(_ tok: Token?) -> Bool {
        guard let tok else { return false }
        switch tok {
        case .words, .scope, .field, .lparen, .not: return true
        default: return false
        }
    }

    private static func parseOr(tokens: [Token], pos: inout Int, warnings: inout [String]) -> AST? {
        var left = parseAnd(tokens: tokens, pos: &pos, warnings: &warnings)
        while pos < tokens.count, case .or = tokens[pos] {
            pos += 1
            let right = parseAnd(tokens: tokens, pos: &pos, warnings: &warnings)
            if let l = left, let r = right {
                left = .or(l, r)
            } else if left == nil {
                left = right
            } else {
                warnings.append("Trailing OR operator ignored.")
            }
        }
        return left
    }

    private static func parseAnd(tokens: [Token], pos: inout Int, warnings: inout [String]) -> AST? {
        var left = parseNot(tokens: tokens, pos: &pos, warnings: &warnings)
        while pos < tokens.count {
            let next = tokens[pos]
            if case .and = next {
                pos += 1
                let right = parseNot(tokens: tokens, pos: &pos, warnings: &warnings)
                if let l = left, let r = right {
                    left = .and(l, r)
                } else if left == nil {
                    left = right
                } else {
                    warnings.append("Trailing AND operator ignored.")
                }
            } else if canStartPrimary(next) {
                let right = parseNot(tokens: tokens, pos: &pos, warnings: &warnings)
                if let l = left, let r = right {
                    left = .and(l, r)
                } else if left == nil {
                    left = right
                }
            } else {
                break
            }
        }
        return left
    }

    private static func parseNot(tokens: [Token], pos: inout Int, warnings: inout [String]) -> AST? {
        if pos < tokens.count, case .not = tokens[pos] {
            pos += 1
            guard let operand = parseNot(tokens: tokens, pos: &pos, warnings: &warnings) else {
                warnings.append("Trailing NOT operator ignored.")
                return nil
            }
            return .not(operand)
        }
        return parseProximity(tokens: tokens, pos: &pos, warnings: &warnings)
    }

    private static func parseProximity(tokens: [Token], pos: inout Int, warnings: inout [String]) -> AST? {
        var left = parsePrimary(tokens: tokens, pos: &pos, warnings: &warnings)
        while pos < tokens.count, case let .proximity(ordered, distance) = tokens[pos] {
            pos += 1
            let right = parsePrimary(tokens: tokens, pos: &pos, warnings: &warnings)
            if case let .words(l)? = left, case let .words(r)? = right {
                left = .proximity(ordered: ordered, distance: distance, left: l, right: r)
            } else {
                warnings.append("Proximity operator requires two terms or phrases; treated as AND.")
                if let l = left, let r = right {
                    left = .and(l, r)
                } else {
                    left = left ?? right
                }
            }
        }
        return left
    }

    private static func parsePrimary(tokens: [Token], pos: inout Int, warnings: inout [String]) -> AST? {
        guard pos < tokens.count else { return nil }
        let tok = tokens[pos]
        switch tok {
        case .lparen:
            pos += 1
            let inner = parseOr(tokens: tokens, pos: &pos, warnings: &warnings)
            if pos < tokens.count, case .rparen = tokens[pos] {
                pos += 1
            } else {
                warnings.append("Unclosed opening parenthesis; auto-closed at end of query.")
            }
            return inner
        case .rparen:
            pos += 1
            warnings.append("Unexpected closing parenthesis ignored.")
            return parsePrimary(tokens: tokens, pos: &pos, warnings: &warnings)
        case .words(let patterns):
            pos += 1
            return .words(patterns)
        case .scope(let field):
            pos += 1
            return parsePrimary(tokens: tokens, pos: &pos, warnings: &warnings).map { .scoped(field: field, $0) }
        case .field(let name, let value):
            pos += 1
            return .field(name: name, value: value)
        default:
            pos += 1
            warnings.append("Unexpected operator ignored.")
            return parsePrimary(tokens: tokens, pos: &pos, warnings: &warnings)
        }
    }

    // MARK: - Evaluator
    private struct NormalizedNotebook {
        let titleWords: [String]
        let sourceWords: [String]
        let noteWords: [String]
        let tagWords: [String]
        let allWords: [String]
        /// The words that unqualified terms search: everything, or one field inside a field qualifier.
        var activeWords: [String]
        let nested: Bool
        let date: String

        init(_ nb: NotebookItem) {
            let srcStr = nb.sources.map { "\($0.title) \($0.url)" }.joined(separator: " ")
            let noteStr = nb.notes.map { "\($0.title) \($0.body)" }.joined(separator: " ")
            let tagStr = nb.tags.joined(separator: " ")
            self.titleWords = BooleanSearch.extractWords(nb.title)
            self.sourceWords = BooleanSearch.extractWords(srcStr)
            self.noteWords = BooleanSearch.extractWords("\(nb.summary) \(noteStr)")
            self.tagWords = BooleanSearch.extractWords(tagStr)
            self.allWords = BooleanSearch.extractWords("\(nb.title) \(nb.summary) \(noteStr) \(srcStr) \(tagStr)")
            self.activeWords = allWords
            self.nested = nb.nested
            self.date = nb.updatedAt
        }
    }

    private static let wordRegex = try! NSRegularExpression(pattern: #"[\p{L}\p{M}\p{N}_-]+"#)
    private static let patternRegex = try! NSRegularExpression(pattern: #"[\p{L}\p{M}\p{N}_*?#-]+"#)

    /// Lowercased, canonically composed words, so "é" matches however it was typed.
    private static func extractWords(_ text: String, using regex: NSRegularExpression = wordRegex) -> [String] {
        let lower = text.lowercased().precomposedStringWithCanonicalMapping
        return regex.matches(in: lower, range: NSRange(lower.startIndex..<lower.endIndex, in: lower)).compactMap {
            Range($0.range, in: lower).map { String(lower[$0]) }
        }
    }

    private static func compile(_ word: String, allowsSubstring: Bool) -> WordPattern? {
        guard word.contains(where: { $0 != "-" }) else { return nil }
        guard word.contains(where: { "*?#".contains($0) }) else {
            return WordPattern(text: word, regex: nil, allowsSubstring: allowsSubstring)
        }
        let wordChar = #"[\p{L}\p{M}\p{N}_-]"#
        let body = word.map { ch -> String in
            switch ch {
            case "*": return wordChar + "*"
            case "?": return wordChar
            case "#": return wordChar + "?"
            default: return NSRegularExpression.escapedPattern(for: String(ch))
            }
        }.joined()
        return WordPattern(text: word, regex: try? NSRegularExpression(pattern: "^\(body)$"), allowsSubstring: false)
    }

    /// Whole-word patterns for a phrase. A "?" that ends a word is punctuation here, not a wildcard.
    private static func phrasePatterns(_ phrase: String) -> [WordPattern] {
        extractWords(phrase, using: patternRegex).compactMap { word in
            compile(String(word.reversed().drop(while: { $0 == "?" }).reversed()), allowsSubstring: false)
        }
    }

    /// A bare term is one pattern. Punctuation splits it, and the parts must then appear together like a phrase.
    private static func termPatterns(_ term: String) -> [WordPattern] {
        let normalized = term.lowercased().precomposedStringWithCanonicalMapping
        let parts = extractWords(term, using: patternRegex)
        if parts == [normalized] {
            return compile(normalized, allowsSubstring: true).map { [$0] } ?? []
        }
        return phrasePatterns(term)
    }

    private static func spans(of patterns: [WordPattern], in words: [String]) -> [(Int, Int)] {
        guard !patterns.isEmpty, words.count >= patterns.count else { return [] }
        return (0...(words.count - patterns.count)).compactMap { start in
            patterns.indices.allSatisfy { patterns[$0].matches(words[start + $0]) } ? (start, start + patterns.count - 1) : nil
        }
    }

    private static func matchProximity(ordered: Bool, distance: Int, left: [WordPattern], right: [WordPattern], words: [String]) -> Bool {
        let lSpans = spans(of: left, in: words)
        let rSpans = spans(of: right, in: words)
        for l in lSpans {
            for r in rSpans {
                if r.0 > l.1 && (r.0 - l.1 - 1) <= distance { return true }
                if !ordered && l.0 > r.1 && (l.0 - r.1 - 1) <= distance { return true }
            }
        }
        return false
    }

    private static func matchDate(filter: String, recordDate: String) -> Bool {
        let trimmed = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !recordDate.isEmpty, !trimmed.isEmpty else { return false }
        let ops = [">=", "<=", ">", "<", "="]
        var op = "="
        var target = trimmed
        for candidate in ops where trimmed.hasPrefix(candidate) {
            op = candidate
            target = String(trimmed.dropFirst(candidate.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            break
        }
        if op == "=" && recordDate.hasPrefix(target) { return true }
        // Compare at the precision that was typed: 2026 covers that whole year, 2026-12 that whole month.
        let tgtPrefix = String(target.prefix(10))
        guard tgtPrefix.range(of: #"^\d{4}(-\d{2}(-\d{2})?)?$"#, options: .regularExpression) != nil else { return false }
        let recPrefix = String(recordDate.prefix(tgtPrefix.count))
        switch op {
        case ">=": return recPrefix >= tgtPrefix
        case "<=": return recPrefix <= tgtPrefix
        case ">": return recPrefix > tgtPrefix
        case "<": return recPrefix < tgtPrefix
        default: return recPrefix == tgtPrefix
        }
    }

    private static func eval(_ node: AST, notebook: NormalizedNotebook) -> Bool {
        switch node {
        case .and(let l, let r):
            return eval(l, notebook: notebook) && eval(r, notebook: notebook)
        case .or(let l, let r):
            return eval(l, notebook: notebook) || eval(r, notebook: notebook)
        case .not(let inner):
            return !eval(inner, notebook: notebook)
        case .words(let patterns):
            return !spans(of: patterns, in: notebook.activeWords).isEmpty
        case .proximity(let ordered, let dist, let l, let r):
            return matchProximity(ordered: ordered, distance: dist, left: l, right: r, words: notebook.activeWords)
        case .scoped(let field, let inner):
            var scoped = notebook
            switch field {
            case "title": scoped.activeWords = notebook.titleWords
            case "source": scoped.activeWords = notebook.sourceWords
            case "note": scoped.activeWords = notebook.noteWords
            default: scoped.activeWords = notebook.tagWords
            }
            return eval(inner, notebook: scoped)
        case .field("nested", let val):
            let lower = val.lowercased()
            if ["true", "yes", "1"].contains(lower) { return notebook.nested }
            if ["false", "no", "0"].contains(lower) { return !notebook.nested }
            return false
        case .field(_, let val):
            return matchDate(filter: val, recordDate: notebook.date)
        }
    }
}
