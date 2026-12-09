import Foundation

/// Executes a skill's own scripts inside an embedded interpreter on this device.
///
/// `AgentCore` does not link the interpreter; the app target injects a concrete
/// implementation. This keeps the package buildable and testable without the
/// native framework, and makes the execution contract explicit.
public protocol ScriptRunner: Sendable {
    /// Runs one script and returns what it printed.
    ///
    /// Implementations must set the working directory to `workingDirectory`
    /// and `sys.argv` to `[scriptPath] + arguments`, so unmodified skill
    /// scripts that resolve sibling modules via `__file__` keep working.
    func run(
        scriptPath: String, arguments: [String], workingDirectory: String,
        environment: [String: String], timeout: TimeInterval
    ) async throws -> ScriptRunResult
}

public struct ScriptRunResult: Sendable, Equatable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public init(exitCode: Int32, stdout: String, stderr: String) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

public enum ScriptRunnerError: Error, Equatable, LocalizedError {
    case runtimeUnavailable
    case timedOut(TimeInterval)
    case busy
    case launchFailed(String)

    public var errorDescription: String? {
        switch self {
        case .runtimeUnavailable: return "此构建未包含脚本运行时"
        case .timedOut(let seconds): return "脚本运行超过 \(Int(seconds)) 秒，已停止"
        case .busy: return "另一个脚本正在运行，请稍后再试"
        case .launchFailed(let reason): return "无法启动脚本运行时：\(reason)"
        }
    }
}

/// A runnable entry point declared by a skill's `scripts/` directory.
public struct SkillScript: Sendable, Equatable, Identifiable {
    public var id: String { "\(skillName):\(relativePath)" }
    public let skillName: String
    public let relativePath: String
    public let summary: String
    public let arguments: String

    public init(skillName: String, relativePath: String, summary: String, arguments: String) {
        self.skillName = skillName
        self.relativePath = relativePath
        self.summary = summary
        self.arguments = arguments
    }
}

/// A file bundled alongside `SKILL.md` inside an installed skill package.
public struct SkillPackageFile: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable, Equatable {
        case script
        case reference
        case config
        case other
    }

    public var id: String { relativePath }
    public let relativePath: String
    public let byteCount: Int
    public let kind: Kind
    public let isSensitive: Bool

    public init(relativePath: String, byteCount: Int, kind: Kind, isSensitive: Bool) {
        self.relativePath = relativePath
        self.byteCount = byteCount
        self.kind = kind
        self.isSensitive = isSensitive
    }
}

/// On-device store for complete skill packages (`SKILL.md` + `scripts/` +
/// `references/`). The regular `SkillStore` only keeps the Markdown body,
/// which is enough for instructions but not for running anything.
public struct SkillPackageStore: Sendable {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    public func directory(for skill: String) -> URL {
        root.appendingPathComponent(skill, isDirectory: true)
    }

    public func scriptURL(skill: String, relativePath: String) -> URL? {
        guard SkillPackageStore.isSafeSkillName(skill),
              SkillPackageStore.isSafeRelativePath(relativePath) else { return nil }
        return directory(for: skill).appendingPathComponent(relativePath)
    }

    public func isInstalled(skill: String) -> Bool {
        guard SkillPackageStore.isSafeSkillName(skill) else { return false }
        return FileManager.default.fileExists(atPath: directory(for: skill).appendingPathComponent("SKILL.md").path)
    }

    public func installedSkills() -> [String] {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey]
        ) else { return [] }
        return entries
            .filter { !$0.lastPathComponent.hasPrefix(".") }
            .filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("SKILL.md").path) }
            .map(\.lastPathComponent)
            .sorted()
    }

    /// Installs an uncompressed tar downloaded from the desktop. If the new
    /// archive does not carry an `api_config.json`, any existing local one is
    /// preserved across re-syncs; if the archive includes `api_config.json`,
    /// the synced copy takes precedence.
    public func install(skill: String, archive: Data) throws {
        guard Self.isSafeSkillName(skill) else { throw Failure.unsafePath }
        let target = directory(for: skill)
        let staging = root.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        try TarReader.extract(archive, to: staging)
        guard FileManager.default.fileExists(atPath: staging.appendingPathComponent("SKILL.md").path) else {
            throw Failure.invalidArchive
        }
        let existingConfig = target.appendingPathComponent("api_config.json")
        let incomingConfig = staging.appendingPathComponent("api_config.json")
        let previousConfig = (!FileManager.default.fileExists(atPath: incomingConfig.path)
            && FileManager.default.fileExists(atPath: existingConfig.path))
            ? try? Data(contentsOf: existingConfig) : nil
        if FileManager.default.fileExists(atPath: target.path) {
            try FileManager.default.removeItem(at: target)
        }
        try FileManager.default.moveItem(at: staging, to: target)
        if let previousConfig {
            try? previousConfig.write(to: existingConfig, options: .atomic)
        }
    }

    public func remove(skill: String) throws {
        guard Self.isSafeSkillName(skill) else { throw Failure.unsafePath }
        let target = directory(for: skill)
        if FileManager.default.fileExists(atPath: target.path) {
            try FileManager.default.removeItem(at: target)
        }
    }

    /// Entry points under `scripts/`: a file qualifies when it has a
    /// `__main__` guard or an `argparse` parser, so helper modules are skipped.
    public func entryPoints(skill: String) -> [SkillScript] {
        guard Self.isSafeSkillName(skill) else { return [] }
        let scriptsDir = directory(for: skill).appendingPathComponent("scripts", isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(at: scriptsDir, includingPropertiesForKeys: nil) else {
            return []
        }
        return files
            .filter { $0.pathExtension == "py" && !$0.lastPathComponent.hasPrefix("_") && !$0.lastPathComponent.hasPrefix(".") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { url -> SkillScript? in
                guard let text = try? String(contentsOf: url, encoding: .utf8),
                      Self.isRunnableScript(text)
                else { return nil }
                return SkillScript(
                    skillName: skill,
                    relativePath: "scripts/\(url.lastPathComponent)",
                    summary: Self.firstDocstringLine(text) ?? url.deletingPathExtension().lastPathComponent,
                    arguments: Self.argumentHint(text)
                )
            }
    }

    /// Lists auxiliary files inside an installed skill package (excluding `SKILL.md`,
    /// `__pycache__`, `.DS_Store`, and compiled `.pyc` artifacts).
    public func listAuxiliaryFiles(skill: String) -> [SkillPackageFile] {
        guard Self.isSafeSkillName(skill) else { return [] }
        let rootDir = directory(for: skill)
        let fm = FileManager.default
        guard fm.fileExists(atPath: rootDir.path),
              let enumerator = fm.enumerator(
                at: rootDir,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                options: []
              ) else {
            return []
        }
        let baseComponents = rootDir.standardizedFileURL.pathComponents
        var results: [SkillPackageFile] = []
        while let item = enumerator.nextObject() as? URL {
            let name = item.lastPathComponent
            if name == "__pycache__" || name == ".DS_Store" || item.pathExtension == "pyc" {
                if name == "__pycache__" { enumerator.skipDescendants() }
                continue
            }
            guard let vals = try? item.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  vals.isRegularFile == true else {
                continue
            }
            let itemComponents = item.standardizedFileURL.pathComponents
            guard itemComponents.count > baseComponents.count else { continue }
            let rel = itemComponents.dropFirst(baseComponents.count).joined(separator: "/")
            if rel == "SKILL.md" || !Self.isSafeRelativePath(rel) { continue }
            let lowerName = name.lowercased()
            let isSensitive = lowerName == ".env"
                || lowerName.hasPrefix(".env.")
                || lowerName == "api_config.json"
                || lowerName.contains("secret")
                || lowerName.contains("token")
                || lowerName.contains("credential")
            let kind: SkillPackageFile.Kind
            if rel.hasPrefix("scripts/") && item.pathExtension.lowercased() == "py" {
                kind = .script
            } else if rel.hasPrefix("references/") || item.pathExtension.lowercased() == "md" {
                kind = .reference
            } else if isSensitive || ["json", "yaml", "yml", "toml", "ini", "cfg"].contains(item.pathExtension.lowercased()) {
                kind = .config
            } else {
                kind = .other
            }
            results.append(SkillPackageFile(
                relativePath: rel,
                byteCount: vals.fileSize ?? 0,
                kind: kind,
                isSensitive: isSensitive
            ))
        }
        return results.sorted { $0.relativePath < $1.relativePath }
    }

    /// Reads a UTF-8 text file inside an installed skill package (for read-only inspection).
    public func readTextFile(skill: String, relativePath: String, maxBytes: Int = 128 * 1024) -> String? {
        guard let url = scriptURL(skill: skill, relativePath: relativePath),
              let data = try? Data(contentsOf: url),
              data.count <= maxBytes else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    /// Splits a command-line argument string into argv tokens respecting single and double quotes.
    public static func parseCommandArguments(_ raw: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inToken = false
        var activeQuote: Character?
        var escaped = false

        for ch in raw {
            if escaped {
                current.append(ch)
                inToken = true
                escaped = false
                continue
            }
            if ch == "\\", activeQuote != "'" {
                escaped = true
                inToken = true
                continue
            }
            if let q = activeQuote {
                if ch == q {
                    activeQuote = nil
                } else {
                    current.append(ch)
                }
                continue
            }
            if ch == "\"" || ch == "'" {
                activeQuote = ch
                inToken = true
                continue
            }
            if ch.isWhitespace {
                if inToken {
                    tokens.append(current)
                    current = ""
                    inToken = false
                }
            } else {
                current.append(ch)
                inToken = true
            }
        }
        if escaped {
            current.append("\\")
        }
        if inToken {
            tokens.append(current)
        }
        return tokens
    }

    public enum Failure: Error, Equatable, LocalizedError {
        case invalidArchive
        case unsafePath

        public var errorDescription: String? {
            switch self {
            case .invalidArchive: return "技能包格式无效：缺少 SKILL.md"
            case .unsafePath: return "技能包包含不安全的路径"
            }
        }
    }

    /// Rejects empty names, dots, path separators, or null bytes in skill folder names.
    static func isSafeSkillName(_ name: String) -> Bool {
        guard !name.isEmpty, name != ".", name != "..",
              !name.hasPrefix("."), !name.contains("/"), !name.contains("\\"),
              !name.contains("\0") else { return false }
        return true
    }

    /// Rejects absolute paths, `..` traversal and backslashes so a malicious
    /// bundle cannot write outside the skill directory.
    static func isSafeRelativePath(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"), !path.contains("\0") else { return false }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return !parts.isEmpty && parts.allSatisfy { $0 != ".." && $0 != "." && !$0.isEmpty }
    }

    private static func isRunnableScript(_ source: String) -> Bool {
        source.contains("if __name__ == \"__main__\"")
            || source.contains("if __name__ == '__main__'")
            || source.contains("argparse")
    }

    private static func firstDocstringLine(_ source: String) -> String? {
        let lines = source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        var idx = 0
        while idx < lines.count {
            let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                idx += 1
                continue
            }
            for quote in ["\"\"\"", "'''"] {
                guard trimmed.hasPrefix(quote) else { continue }
                let afterOpen = trimmed.dropFirst(3)
                if let sameLineClose = afterOpen.range(of: quote) {
                    let text = afterOpen[..<sameLineClose.lowerBound].trimmingCharacters(in: .whitespaces)
                    return text.isEmpty ? nil : text
                }
                let first = afterOpen.trimmingCharacters(in: .whitespaces)
                if !first.isEmpty { return first }
                var nextIdx = idx + 1
                while nextIdx < lines.count {
                    let candidate = lines[nextIdx].trimmingCharacters(in: .whitespaces)
                    if candidate.hasPrefix(quote) { return nil }
                    if !candidate.isEmpty {
                        if let close = candidate.range(of: quote) {
                            let piece = candidate[..<close.lowerBound].trimmingCharacters(in: .whitespaces)
                            return piece.isEmpty ? nil : piece
                        }
                        return candidate
                    }
                    nextIdx += 1
                }
                return nil
            }
            return nil
        }
        return nil
    }

    private static func argumentHint(_ source: String) -> String {
        var hints: [String] = []
        let marker = ".add_argument("
        var searchStart = source.startIndex

        while let callRange = source.range(of: marker, range: searchStart..<source.endIndex) {
            searchStart = callRange.upperBound
            // Skip occurrences inside commented-out lines.
            let lineStart = source[..<callRange.lowerBound].lastIndex(of: "\n")
                .map { source.index(after: $0) } ?? source.startIndex
            let linePrefix = source[lineStart..<callRange.lowerBound].trimmingCharacters(in: .whitespaces)
            if linePrefix.hasPrefix("#") { continue }

            for segment in splitTopLevelArguments(source, from: callRange.upperBound) {
                let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty { continue }
                if isKeywordArgument(trimmed) { break }
                if let literal = unquoteSingleStringLiteral(trimmed),
                   literal.hasPrefix("--"), literal.count > 2,
                   !hints.contains(literal) {
                    hints.append(literal)
                }
            }
        }
        return hints.joined(separator: " ")
    }

    /// Splits the argument list of a Python call starting immediately after `(`.
    /// Strips `#` comments outside strings and respects nested delimiters and quotes.
    private static func splitTopLevelArguments(_ source: String, from start: String.Index) -> [String] {
        var segments: [String] = []
        var current = ""
        var depth = 1
        var inQuote: Character?
        var tripleQuote = false
        var escaped = false
        var inComment = false
        var i = start

        while i < source.endIndex {
            let ch = source[i]
            if inComment {
                if ch == "\n" {
                    inComment = false
                    current.append(" ")
                }
                i = source.index(after: i)
                continue
            }
            if let q = inQuote {
                if escaped {
                    escaped = false
                    current.append(ch)
                    i = source.index(after: i)
                    continue
                }
                if ch == "\\" {
                    escaped = true
                    current.append(ch)
                    i = source.index(after: i)
                    continue
                }
                if tripleQuote, matchesTripleQuote(source, at: i, quote: q) {
                    current.append(contentsOf: [q, q, q])
                    inQuote = nil
                    tripleQuote = false
                    i = source.index(i, offsetBy: 3)
                    continue
                }
                if !tripleQuote, ch == q {
                    inQuote = nil
                }
                current.append(ch)
                i = source.index(after: i)
                continue
            }

            if ch == "#" {
                inComment = true
                i = source.index(after: i)
                continue
            }
            if ch == "\"" || ch == "'" {
                if matchesTripleQuote(source, at: i, quote: ch) {
                    inQuote = ch
                    tripleQuote = true
                    current.append(contentsOf: [ch, ch, ch])
                    i = source.index(i, offsetBy: 3)
                    continue
                }
                inQuote = ch
                tripleQuote = false
                current.append(ch)
                i = source.index(after: i)
                continue
            }
            if ch == "(" || ch == "[" || ch == "{" {
                depth += 1
                current.append(ch)
            } else if ch == ")" || ch == "]" || ch == "}" {
                depth -= 1
                if depth == 0 {
                    segments.append(current)
                    return segments
                }
                current.append(ch)
            } else if ch == ",", depth == 1 {
                segments.append(current)
                current = ""
            } else {
                current.append(ch)
            }
            i = source.index(after: i)
        }
        if !current.isEmpty { segments.append(current) }
        return segments
    }

    private static func matchesTripleQuote(_ source: String, at index: String.Index, quote: Character) -> Bool {
        guard let i1 = source.index(index, offsetBy: 1, limitedBy: source.endIndex), i1 < source.endIndex,
              let i2 = source.index(index, offsetBy: 2, limitedBy: source.endIndex), i2 < source.endIndex else {
            return false
        }
        return source[index] == quote && source[i1] == quote && source[i2] == quote
    }

    private static func isKeywordArgument(_ segment: String) -> Bool {
        for ch in segment {
            if ch == "\"" || ch == "'" { return false }
            if ch == "=" { return true }
        }
        return false
    }

    private static func unquoteSingleStringLiteral(_ segment: String) -> String? {
        guard segment.count >= 2, let quote = segment.first,
              (quote == "\"" || quote == "'"), segment.last == quote else {
            return nil
        }
        let inner = segment.dropFirst().dropLast()
        // Reject compound expressions like `"a" + "b"` that contain an unescaped quote inside.
        var escaped = false
        for ch in inner {
            if escaped { escaped = false; continue }
            if ch == "\\" { escaped = true; continue }
            if ch == quote { return nil }
        }
        return String(inner)
    }
}

/// Reader for the uncompressed USTAR archives the desktop serves. Only regular
/// files are handled; directories are implied by their children.
enum TarReader {
    private static let blockSize = 512

    static func extract(_ data: Data, to directory: URL) throws {
        var offset = 0
        var pending: [(name: String, content: Data)] = []
        while offset + blockSize <= data.count {
            let header = data.subdata(in: offset..<(offset + blockSize))
            if header.allSatisfy({ $0 == 0 }) { break }
            let rawName = Self.string(header, 0, 100)
            let prefix = Self.string(header, 345, 155)
            var name = prefix.isEmpty ? rawName : "\(prefix)/\(rawName)"
            while name.hasPrefix("./") {
                name = String(name.dropFirst(2))
            }
            let size = Self.octal(header, 124, 12)
            let typeflag = header[156]
            offset += blockSize
            let padded = (Int(size) + blockSize - 1) / blockSize * blockSize
            guard offset + padded <= data.count else { throw SkillPackageStore.Failure.invalidArchive }
            let isRegular = typeflag == 0x30 || typeflag == 0x00
            if isRegular, !name.isEmpty {
                guard SkillPackageStore.isSafeRelativePath(name) else {
                    throw SkillPackageStore.Failure.unsafePath
                }
                pending.append((name, data.subdata(in: offset..<(offset + Int(size)))))
            }
            offset += padded
        }
        // Write only after every entry has passed validation, so a malformed or
        // malicious archive never leaves a half-installed skill behind.
        for entry in pending {
            let destination = directory.appendingPathComponent(entry.name)
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try entry.content.write(to: destination, options: .atomic)
        }
    }

    private static func string(_ data: Data, _ start: Int, _ length: Int) -> String {
        let slice = data.subdata(in: start..<(start + length))
        let bytes = [UInt8](slice)
        let end = bytes.firstIndex(of: 0) ?? bytes.count
        return String(decoding: bytes[..<end], as: UTF8.self)
    }

    private static func octal(_ data: Data, _ start: Int, _ length: Int) -> UInt64 {
        let text = string(data, start, length).trimmingCharacters(in: .whitespaces)
        return UInt64(text, radix: 8) ?? 0
    }
}
