import Foundation

/// Native Swift MIT Libraries Boolean & Standard Search Operators Engine
/// Supports: AND (explicit/implicit), OR, NOT / AND NOT / -term, (...), "...",
/// wildcards (*, ?, #), proximity (NEAR/n, W/n), and field qualifiers (title:, source:, note:, tag:, nested:, date:).
public enum BooleanSearch {
    private static let knownFields: Set<String> = ["title", "source", "note", "tag", "nested", "date"]

    private enum Token: Equatable {
        case lparen
        case rparen
        case and
        case or
        case not
        case proximity(ordered: Bool, distance: Int)
        case phrase(String)
        case field(name: String, value: String, isPhrase: Bool)
        case term(String)
    }

    private indirect enum AST {
        case and(AST, AST)
        case or(AST, AST)
        case not(AST)
        case term(String)
        case phrase(String)
        case proximity(ordered: Bool, distance: Int, left: AST, right: AST)
        case field(name: String, value: String, isPhrase: Bool)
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
        let chars = Array(query)
        var i = 0

        while i < chars.count {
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
                if !phrase.isEmpty {
                    tokens.append(.phrase(phrase))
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
                    if !fieldVal.isEmpty {
                        tokens.append(.field(name: fieldName, value: fieldVal, isPhrase: isPhrase))
                        continue
                    }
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

            tokens.append(.term(word))
        }

        return tokens
    }

    // MARK: - Recursive Descent Parser
    private static func canStartPrimary(_ tok: Token?) -> Bool {
        guard let tok else { return false }
        switch tok {
        case .term, .phrase, .field, .lparen, .not: return true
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

    private static func isLeaf(_ node: AST?) -> Bool {
        guard let node else { return false }
        switch node {
        case .term, .phrase: return true
        default: return false
        }
    }

    private static func parseProximity(tokens: [Token], pos: inout Int, warnings: inout [String]) -> AST? {
        var left = parsePrimary(tokens: tokens, pos: &pos, warnings: &warnings)
        while pos < tokens.count, case let .proximity(ordered, distance) = tokens[pos] {
            pos += 1
            let right = parsePrimary(tokens: tokens, pos: &pos, warnings: &warnings)
            if let l = left, let r = right, isLeaf(l), isLeaf(r) {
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
        case .term(let val):
            pos += 1
            return .term(val)
        case .phrase(let val):
            pos += 1
            return .phrase(val)
        case .field(let name, let value, let isPhrase):
            pos += 1
            return .field(name: name, value: value, isPhrase: isPhrase)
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
            self.nested = nb.nested
            self.date = nb.updatedAt
        }
    }

    private static func extractWords(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        let lower = text.lowercased()
        let pattern = #"[a-z0-9_\-]+"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(lower.startIndex..<lower.endIndex, in: lower)
        return regex.matches(in: lower, range: range).compactMap {
            Range($0.range, in: lower).map { String(lower[$0]) }
        }
    }

    private static func wildcardRegex(_ pattern: String) -> NSRegularExpression? {
        let escaped = NSRegularExpression.escapedPattern(for: pattern.lowercased())
            .replacingOccurrences(of: "\\*", with: "[a-z0-9_-]*")
            .replacingOccurrences(of: "\\?", with: "[a-z0-9_-]")
            .replacingOccurrences(of: "#", with: "[a-z0-9_-]?")
        return try? NSRegularExpression(pattern: "^\(escaped)$")
    }

    private static func matchWord(_ pattern: String, in words: [String]) -> Bool {
        if pattern.contains("*") || pattern.contains("?") || pattern.contains("#") {
            guard let re = wildcardRegex(pattern) else { return false }
            return words.contains { w in
                re.firstMatch(in: w, range: NSRange(w.startIndex..<w.endIndex, in: w)) != nil
            }
        }
        let needle = pattern.lowercased()
        return words.contains { $0 == needle || $0.contains(needle) }
    }

    private static func matchPhrase(_ phrase: String, in words: [String]) -> Bool {
        let pWords = extractWords(phrase)
        guard !pWords.isEmpty, words.count >= pWords.count else { return false }
        for i in 0...(words.count - pWords.count) {
            var ok = true
            for j in 0..<pWords.count {
                if !matchWord(pWords[j], in: [words[i + j]]) {
                    ok = false
                    break
                }
            }
            if ok { return true }
        }
        return false
    }

    private static func leafSpans(_ node: AST, in words: [String]) -> [(Int, Int)] {
        var spans: [(Int, Int)] = []
        switch node {
        case .term(let val):
            for (idx, w) in words.enumerated() where matchWord(val, in: [w]) {
                spans.append((idx, idx))
            }
        case .phrase(let val):
            let pWords = extractWords(val)
            guard !pWords.isEmpty, words.count >= pWords.count else { return [] }
            for i in 0...(words.count - pWords.count) {
                var ok = true
                for j in 0..<pWords.count {
                    if !matchWord(pWords[j], in: [words[i + j]]) {
                        ok = false
                        break
                    }
                }
                if ok { spans.append((i, i + pWords.count - 1)) }
            }
        default:
            break
        }
        return spans
    }

    private static func matchProximity(ordered: Bool, distance: Int, left: AST, right: AST, words: [String]) -> Bool {
        let lSpans = leafSpans(left, in: words)
        let rSpans = leafSpans(right, in: words)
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
        let recPrefix = String(recordDate.prefix(10))
        let tgtPrefix = String(target.prefix(10))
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
        case .term(let val):
            return matchWord(val, in: notebook.allWords)
        case .phrase(let val):
            return matchPhrase(val, in: notebook.allWords)
        case .proximity(let ordered, let dist, let l, let r):
            return matchProximity(ordered: ordered, distance: dist, left: l, right: r, words: notebook.allWords)
        case .field(let name, let val, let isPhrase):
            if name == "nested" {
                let lower = val.lowercased()
                if lower == "true" || lower == "yes" || lower == "1" { return notebook.nested }
                if lower == "false" || lower == "no" || lower == "0" { return !notebook.nested }
                return false
            }
            if name == "date" {
                return matchDate(filter: val, recordDate: notebook.date)
            }
            let targetWords: [String]
            switch name {
            case "title": targetWords = notebook.titleWords
            case "source": targetWords = notebook.sourceWords
            case "note": targetWords = notebook.noteWords
            case "tag": targetWords = notebook.tagWords
            default: targetWords = notebook.allWords
            }
            return isPhrase ? matchPhrase(val, in: targetWords) : matchWord(val, in: targetWords)
        }
    }
}
