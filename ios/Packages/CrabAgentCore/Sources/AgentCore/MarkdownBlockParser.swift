import Foundation

/// Lightweight, zero-dependency block-level Markdown parser (upgrade design Phase 1.2).
///
/// Splits assistant output into stable structural blocks so SwiftUI can render
/// headings, lists, blockquotes, horizontal rules, fenced code blocks (with
/// copyable source), and GFM pipe tables cleanly — including partial/unclosed
/// blocks while streaming.
public enum MarkdownBlockParser: Sendable {
    public enum Block: Equatable, Sendable {
        case heading(level: Int, text: String)
        case paragraph(String)
        case bulletList([String])
        case orderedList([(Int, String)])
        case blockquote(String)
        case codeBlock(language: String?, code: String, closed: Bool)
        case table(headers: [String], rows: [[String]])
        case image(alt: String, url: String)
        case thematicBreak

        public static func == (lhs: Block, rhs: Block) -> Bool {
            switch (lhs, rhs) {
            case (.heading(let l1, let t1), .heading(let l2, let t2)): return l1 == l2 && t1 == t2
            case (.paragraph(let a), .paragraph(let b)): return a == b
            case (.bulletList(let a), .bulletList(let b)): return a == b
            case (.orderedList(let a), .orderedList(let b)):
                guard a.count == b.count else { return false }
                return zip(a, b).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
            case (.blockquote(let a), .blockquote(let b)): return a == b
            case (.codeBlock(let l1, let c1, let cl1), .codeBlock(let l2, let c2, let cl2)):
                return l1 == l2 && c1 == c2 && cl1 == cl2
            case (.table(let h1, let r1), .table(let h2, let r2)): return h1 == h2 && r1 == r2
            case (.image(let a1, let u1), .image(let a2, let u2)): return a1 == a2 && u1 == u2
            case (.thematicBreak, .thematicBreak): return true
            default: return false
            }
        }
    }

    public static func parse(_ markdown: String) -> [Block] {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var blocks: [Block] = []
        var i = 0

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                i += 1
                continue
            }

            // 1. Fenced code block (``` or ~~~)
            if let fence = parseFenceOpen(trimmed) {
                var codeLines: [String] = []
                i += 1
                var closed = false
                while i < lines.count {
                    let candidate = lines[i].trimmingCharacters(in: .whitespaces)
                    if candidate.hasPrefix(fence.marker),
                       candidate.dropFirst(fence.marker.count).trimmingCharacters(in: .whitespaces).isEmpty {
                        closed = true
                        i += 1
                        break
                    }
                    codeLines.append(lines[i])
                    i += 1
                }
                blocks.append(.codeBlock(language: fence.language, code: codeLines.joined(separator: "\n"), closed: closed))
                continue
            }

            // 2. Thematic break (---, ***, ___)
            if isThematicBreak(trimmed) {
                blocks.append(.thematicBreak)
                i += 1
                continue
            }

            // 3. ATX Heading (# .. ######)
            if let (level, text) = parseHeading(trimmed) {
                blocks.append(.heading(level: level, text: text))
                i += 1
                continue
            }

            // 3b. Standalone Markdown image ![alt](url)
            if let (alt, url) = parseStandaloneImage(trimmed) {
                blocks.append(.image(alt: alt, url: url))
                i += 1
                continue
            }

            // 4. GFM Table (header row + separator row)
            if i + 1 < lines.count,
               let headers = parseTableRow(trimmed),
               isTableSeparator(lines[i + 1].trimmingCharacters(in: .whitespaces), expectedColumns: headers.count) {
                var rows: [[String]] = []
                i += 2
                while i < lines.count {
                    let rowTrimmed = lines[i].trimmingCharacters(in: .whitespaces)
                    guard !rowTrimmed.isEmpty, let cells = parseTableRow(rowTrimmed) else { break }
                    var padded = cells
                    while padded.count < headers.count { padded.append("") }
                    rows.append(Array(padded.prefix(headers.count)))
                    i += 1
                }
                blocks.append(.table(headers: headers, rows: rows))
                continue
            }

            // 5. Blockquote (>)
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard t.hasPrefix(">") else { break }
                    let rest = t.dropFirst()
                    quoteLines.append(rest.hasPrefix(" ") ? String(rest.dropFirst()) : String(rest))
                    i += 1
                }
                blocks.append(.blockquote(quoteLines.joined(separator: "\n")))
                continue
            }

            // 6. Unordered list (-, *, +)
            if let first = parseBullet(trimmed) {
                var items: [String] = [first]
                i += 1
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    if let next = parseBullet(t) {
                        items.append(next)
                        i += 1
                    } else if !t.isEmpty && (lines[i].hasPrefix("  ") || lines[i].hasPrefix("\t")) {
                        items[items.count - 1] += "\n" + t
                        i += 1
                    } else {
                        break
                    }
                }
                blocks.append(.bulletList(items))
                continue
            }

            // 7. Ordered list (1. / 2. ...)
            if let first = parseOrdered(trimmed) {
                var items: [(Int, String)] = [first]
                i += 1
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    if let next = parseOrdered(t) {
                        items.append(next)
                        i += 1
                    } else if !t.isEmpty && (lines[i].hasPrefix("  ") || lines[i].hasPrefix("\t")) {
                        items[items.count - 1].1 += "\n" + t
                        i += 1
                    } else {
                        break
                    }
                }
                blocks.append(.orderedList(items))
                continue
            }

            // 8. Paragraph — consume until blank line or start of another block construct
            var paraLines: [String] = [line]
            i += 1
            while i < lines.count {
                let nextLine = lines[i]
                let nextTrimmed = nextLine.trimmingCharacters(in: .whitespaces)
                if nextTrimmed.isEmpty
                    || parseFenceOpen(nextTrimmed) != nil
                    || isThematicBreak(nextTrimmed)
                    || parseHeading(nextTrimmed) != nil
                    || parseStandaloneImage(nextTrimmed) != nil
                    || nextTrimmed.hasPrefix(">")
                    || parseBullet(nextTrimmed) != nil
                    || parseOrdered(nextTrimmed) != nil {
                    break
                }
                if i + 1 < lines.count,
                   let h = parseTableRow(nextTrimmed),
                   isTableSeparator(lines[i + 1].trimmingCharacters(in: .whitespaces), expectedColumns: h.count) {
                    break
                }
                paraLines.append(nextLine)
                i += 1
            }
            blocks.append(.paragraph(paraLines.joined(separator: "\n")))
        }

        return blocks
    }

    private static func parseFenceOpen(_ trimmed: String) -> (marker: String, language: String?)? {
        for ch in ["`", "~"] {
            let prefix = String(repeating: ch, count: 3)
            if trimmed.hasPrefix(prefix) {
                let count = trimmed.prefix { String($0) == ch }.count
                let marker = String(repeating: ch, count: count)
                let lang = String(trimmed.dropFirst(count)).trimmingCharacters(in: .whitespaces)
                return (marker, lang.isEmpty ? nil : lang)
            }
        }
        return nil
    }

    private static func isThematicBreak(_ trimmed: String) -> Bool {
        let stripped = trimmed.replacingOccurrences(of: " ", with: "")
        guard stripped.count >= 3 else { return false }
        return stripped.allSatisfy({ $0 == "-" }) || stripped.allSatisfy({ $0 == "*" }) || stripped.allSatisfy({ $0 == "_" })
    }

    private static func parseHeading(_ trimmed: String) -> (Int, String)? {
        guard trimmed.hasPrefix("#") else { return nil }
        let hashes = trimmed.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes) else { return nil }
        let rest = trimmed.dropFirst(hashes)
        guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
        let title = rest.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return nil }
        return (hashes, title)
    }

    /// Parse a standalone Markdown image line: `![alt](url)` or `![alt](<url> "title")`.
    /// Rejects dangerous schemes like `javascript:`.
    private static func parseStandaloneImage(_ trimmed: String) -> (String, String)? {
        guard trimmed.hasPrefix("!["), trimmed.hasSuffix(")") else { return nil }
        guard let closeBracket = trimmed.range(of: "](") else { return nil }
        let altStart = trimmed.index(trimmed.startIndex, offsetBy: 2)
        let alt = String(trimmed[altStart..<closeBracket.lowerBound])
        var target = String(trimmed[closeBracket.upperBound..<trimmed.index(before: trimmed.endIndex)])
            .trimmingCharacters(in: .whitespaces)
        guard !target.isEmpty else { return nil }
        if target.hasPrefix("<"), let closeAngle = target.firstIndex(of: ">") {
            target = String(target[target.index(after: target.startIndex)..<closeAngle])
        } else if let spaceIdx = target.firstIndex(where: { $0.isWhitespace }) {
            // Strip optional Markdown image title: `url "caption"`
            target = String(target[..<spaceIdx])
        }
        guard !target.isEmpty else { return nil }
        let lower = target.lowercased()
        let allowed = lower.hasPrefix("https://")
            || lower.hasPrefix("http://")
            || lower.hasPrefix("data:image/")
            || lower.hasPrefix("/api/")
            || lower.hasPrefix("api/")
        guard allowed else { return nil }
        return (alt, target)
    }

    private static func parseBullet(_ trimmed: String) -> String? {
        guard trimmed.count >= 2 else { return nil }
        let first = trimmed.first!
        guard first == "-" || first == "*" || first == "+" else { return nil }
        let second = trimmed[trimmed.index(after: trimmed.startIndex)]
        guard second == " " || second == "\t" else { return nil }
        return String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
    }

    private static func parseOrdered(_ trimmed: String) -> (Int, String)? {
        let digits = trimmed.prefix { $0.isNumber }
        guard !digits.isEmpty, digits.count <= 4, let num = Int(digits) else { return nil }
        let after = trimmed.dropFirst(digits.count)
        guard (after.hasPrefix(". ") || after.hasPrefix(") ") || after.hasPrefix(".\t")) else { return nil }
        let text = String(after.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        return (num, text)
    }

    private static func parseTableRow(_ trimmed: String) -> [String]? {
        guard trimmed.contains("|") else { return nil }
        var inner = trimmed
        if inner.hasPrefix("|") { inner.removeFirst() }
        if inner.hasSuffix("|") { inner.removeLast() }
        let cells = inner.split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard cells.count >= 2 else { return nil }
        return cells
    }

    private static func isTableSeparator(_ trimmed: String, expectedColumns: Int) -> Bool {
        guard let cells = parseTableRow(trimmed), cells.count >= expectedColumns else { return false }
        return cells.allSatisfy { cell in
            let stripped = cell.replacingOccurrences(of: ":", with: "")
            return stripped.count >= 3 && stripped.allSatisfy { $0 == "-" }
        }
    }
}
