import Foundation

/// A reusable agent skill stored in standard `SKILL.md` format (YAML frontmatter
/// with `name` + `description`, followed by Markdown instructions), compatible
/// with desktop CrabAgent's `core/agent/skill/loader.py`.
public struct Skill: Codable, Equatable, Sendable, Identifiable {
    public enum Source: String, Codable, Equatable, Sendable {
        case local
        case desktop
    }

    public var id: String { name }
    public let name: String
    public let description: String
    public let content: String
    public let source: Source
    public let updatedAt: Date

    public init(
        name: String,
        description: String,
        content: String,
        source: Source = .local,
        updatedAt: Date = Date()
    ) {
        self.name = name
        self.description = description
        self.content = content
        self.source = source
        self.updatedAt = updatedAt
    }

    /// Canonical `SKILL.md` text suitable for saving, sharing, or desktop import.
    public var rawMarkdown: String {
        SkillStore.formatMarkdown(name: name, description: description, content: content, source: source)
    }
}

/// File-backed skill repository under `<root>/Skills/<name>/SKILL.md`.
/// Matches desktop CrabAgent's `SKILL.md` convention so skills are directly
/// portable between iPhone and Mac.
public struct SkillStore: Sendable {
    public enum Failure: Error, Equatable, LocalizedError {
        case invalidName(String)
        case emptyDescription
        case emptyContent
        case tooLarge(Int)
        case invalidMarkdown
        case writeFailed(String)

        public var errorDescription: String? {
            switch self {
            case .invalidName(let raw):
                return "技能名称无效（\(raw)）：请使用小写字母、数字和连字符，如 weekly-report。"
            case .emptyDescription:
                return "请填写技能简介（用于让助手判断何时启用）。"
            case .emptyContent:
                return "技能指令内容不能为空。"
            case .tooLarge(let bytes):
                return "技能内容过大（\(bytes) 字节，上限 \(SkillStore.maxBytes / 1024) KB）。"
            case .invalidMarkdown:
                return "无法解析 SKILL.md：需要包含 name 和 description 的 YAML frontmatter（--- 开头）。"
            case .writeFailed(let detail):
                return "保存技能失败：\(detail)"
            }
        }
    }

    public static let maxNameLength = 64
    public static let maxDescriptionLength = 1024
    public static let maxBytes = 256 * 1024

    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    public var skillsDirectory: URL {
        root.appendingPathComponent("Skills", isDirectory: true)
    }

    public func skillDirectory(for name: String) -> URL {
        skillsDirectory.appendingPathComponent(name, isDirectory: true)
    }

    public func fileURL(for name: String) -> URL {
        skillDirectory(for: name).appendingPathComponent("SKILL.md")
    }

    private var disabledStateURL: URL {
        skillsDirectory.appendingPathComponent(".disabled.json")
    }

    /// Names of skills currently disabled on this device. Stored alongside the
    /// skill folders as a hidden file so desktop re-syncs never clobber user
    /// enable/disable preferences.
    public func disabledSkillNames() -> Set<String> {
        guard let data = try? Data(contentsOf: disabledStateURL),
              let names = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return Set(names.filter { Self.isValidName($0) })
    }

    public func isEnabled(name: String) -> Bool {
        !disabledSkillNames().contains(name)
    }

    public func setEnabled(_ enabled: Bool, name: String) throws {
        guard Self.isValidName(name) else { throw Failure.invalidName(name) }
        var disabled = disabledSkillNames()
        if enabled {
            disabled.remove(name)
        } else {
            disabled.insert(name)
        }
        try persistDisabledNames(disabled)
    }

    private func persistDisabledNames(_ names: Set<String>) throws {
        let fm = FileManager.default
        if names.isEmpty {
            if fm.fileExists(atPath: disabledStateURL.path) {
                try? fm.removeItem(at: disabledStateURL)
            }
            return
        }
        do {
            try fm.createDirectory(at: skillsDirectory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(Array(names).sorted())
            try data.write(to: disabledStateURL, options: Self.writeOptions)
        } catch {
            throw Failure.writeFailed(error.localizedDescription)
        }
    }

    /// Matches desktop `_SKILL_NAME_RE = r"^[a-z0-9]+(-[a-z0-9]+)*$"`.
    public static func isValidName(_ raw: String) -> Bool {
        guard !raw.isEmpty, raw.count <= maxNameLength else { return false }
        let scalars = Array(raw.unicodeScalars)
        guard let first = scalars.first, let last = scalars.last,
              isLowerASCIIAlnum(first), isLowerASCIIAlnum(last) else { return false }
        var prevHyphen = false
        for s in scalars {
            if s == "-" {
                if prevHyphen { return false }
                prevHyphen = true
            } else if isLowerASCIIAlnum(s) {
                prevHyphen = false
            } else {
                return false
            }
        }
        return true
    }

    /// Best-effort normalization for user/model input: lowercases, turns spaces
    /// and underscores into hyphens, collapses repeated hyphens. Returns nil if
    /// the result still violates the desktop slug rule.
    public static func normalizeName(_ raw: String) -> String? {
        let lowered = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var mapped = ""
        var prevHyphen = false
        for scalar in lowered.unicodeScalars {
            if isLowerASCIIAlnum(scalar) {
                mapped.unicodeScalars.append(scalar)
                prevHyphen = false
            } else if scalar == "-" || scalar == "_" || scalar == " " {
                if !mapped.isEmpty && !prevHyphen {
                    mapped.append("-")
                    prevHyphen = true
                }
            } else {
                return nil
            }
        }
        while mapped.hasSuffix("-") { mapped.removeLast() }
        let clipped = String(mapped.prefix(maxNameLength)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return isValidName(clipped) ? clipped : nil
    }

    private static func isLowerASCIIAlnum(_ scalar: UnicodeScalar) -> Bool {
        (scalar >= "a" && scalar <= "z") || (scalar >= "0" && scalar <= "9")
    }

    /// Formats a `SKILL.md` document compatible with desktop `parse_skill_md`.
    public static func formatMarkdown(
        name: String,
        description: String,
        content: String,
        source: Skill.Source = .local
    ) -> String {
        let singleLineDesc = description
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let escapedDesc = singleLineDesc.replacingOccurrences(of: "\"", with: "\\\"")
        var lines = [
            "---",
            "name: \(name)",
            "description: \"\(escapedDesc)\"",
        ]
        if source == .desktop {
            lines.append("source: desktop")
        }
        lines.append("---")
        lines.append("")
        lines.append(content.trimmingCharacters(in: .whitespacesAndNewlines))
        lines.append("")
        return lines.joined(separator: "\n")
    }

    /// Parses a `SKILL.md` string with `--- ... ---` frontmatter.
    public static func parse(markdown raw: String, fallbackUpdatedAt: Date = Date()) -> Skill? {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        guard normalized.hasPrefix("---") else { return nil }
        let lines = normalized.components(separatedBy: "\n")
        guard lines.count >= 3, lines[0].trimmingCharacters(in: .whitespaces) == "---" else { return nil }

        var closingIndex: Int?
        for idx in 1..<lines.count {
            if lines[idx].trimmingCharacters(in: .whitespaces) == "---" {
                closingIndex = idx
                break
            }
        }
        guard let endIdx = closingIndex else { return nil }

        var name = ""
        var description = ""
        var source: Skill.Source = .local

        for idx in 1..<endIdx {
            let line = lines[idx].trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("name:") {
                name = unquoteYAML(String(line.dropFirst("name:".count)))
            } else if line.hasPrefix("description:") {
                description = unquoteYAML(String(line.dropFirst("description:".count)))
            } else if line.hasPrefix("source:") {
                let val = unquoteYAML(String(line.dropFirst("source:".count))).lowercased()
                if val == "desktop" { source = .desktop }
            }
        }

        guard isValidName(name), !description.isEmpty else { return nil }
        let clippedDesc = String(description.prefix(maxDescriptionLength))
        let body = lines[(endIdx + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return nil }

        return Skill(
            name: name,
            description: clippedDesc,
            content: body,
            source: source,
            updatedAt: fallbackUpdatedAt
        )
    }

    private static func unquoteYAML(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.count >= 2, s.hasPrefix("\""), s.hasSuffix("\"") {
            s = String(s.dropFirst().dropLast()).replacingOccurrences(of: "\\\"", with: "\"")
        } else if s.count >= 2, s.hasPrefix("'"), s.hasSuffix("'") {
            s = String(s.dropFirst().dropLast())
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Formats a skill's instructions for injection into the model's tool receipt,
    /// matching desktop `format_skill_content`.
    public static func formatForPrompt(_ skill: Skill) -> String {
        """
        <skill_content name="\(skill.name)">
        # Skill: \(skill.name)

        \(skill.content)
        </skill_content>
        """
    }

    /// Lists all valid skills stored on disk, sorted alphabetically by name.
    public func listAll() -> [Skill] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: skillsDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        var results: [Skill] = []
        for dir in entries {
            let mdURL = dir.appendingPathComponent("SKILL.md")
            guard fm.fileExists(atPath: mdURL.path),
                  let text = try? String(contentsOf: mdURL, encoding: .utf8) else {
                continue
            }
            let attrs = try? fm.attributesOfItem(atPath: mdURL.path)
            let mtime = (attrs?[.modificationDate] as? Date) ?? Date()
            if let skill = Self.parse(markdown: text, fallbackUpdatedAt: mtime) {
                results.append(skill)
            }
        }
        return results.sorted { $0.name < $1.name }
    }

    /// Lists only currently enabled skills, sorted alphabetically by name.
    public func listEnabled() -> [Skill] {
        let disabled = disabledSkillNames()
        guard !disabled.isEmpty else { return listAll() }
        return listAll().filter { !disabled.contains($0.name) }
    }

    public func load(name: String) -> Skill? {
        guard Self.isValidName(name) else { return nil }
        let mdURL = fileURL(for: name)
        guard let text = try? String(contentsOf: mdURL, encoding: .utf8) else { return nil }
        let attrs = try? FileManager.default.attributesOfItem(atPath: mdURL.path)
        let mtime = (attrs?[.modificationDate] as? Date) ?? Date()
        return Self.parse(markdown: text, fallbackUpdatedAt: mtime)
    }

    @discardableResult
    public func save(
        name rawName: String,
        description rawDescription: String,
        content rawContent: String,
        source: Skill.Source = .local,
        now: Date = Date()
    ) throws -> Skill {
        guard let name = Self.normalizeName(rawName) else {
            throw Failure.invalidName(rawName)
        }
        let desc = rawDescription
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !desc.isEmpty else { throw Failure.emptyDescription }
        let clippedDesc = String(desc.prefix(Self.maxDescriptionLength))
        let body = rawContent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { throw Failure.emptyContent }

        let markdown = Self.formatMarkdown(name: name, description: clippedDesc, content: body, source: source)
        let data = Data(markdown.utf8)
        guard data.count <= Self.maxBytes else { throw Failure.tooLarge(data.count) }

        let dir = skillDirectory(for: name)
        let dest = fileURL(for: name)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try data.write(to: dest, options: Self.writeOptions)
        } catch {
            throw Failure.writeFailed(error.localizedDescription)
        }
        return Skill(name: name, description: clippedDesc, content: body, source: source, updatedAt: now)
    }

    @discardableResult
    public func importMarkdown(_ raw: String, source: Skill.Source = .local, now: Date = Date()) throws -> Skill {
        guard let parsed = Self.parse(markdown: raw, fallbackUpdatedAt: now) else {
            throw Failure.invalidMarkdown
        }
        return try save(
            name: parsed.name,
            description: parsed.description,
            content: parsed.content,
            source: source,
            now: now
        )
    }

    public func delete(name: String) throws {
        guard Self.isValidName(name) else { throw Failure.invalidName(name) }
        let dir = skillDirectory(for: name)
        if FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.removeItem(at: dir)
        }
        var disabled = disabledSkillNames()
        if disabled.remove(name) != nil {
            try? persistDisabledNames(disabled)
        }
    }

    private static var writeOptions: Data.WritingOptions {
        #if os(iOS)
        return [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        #else
        return [.atomic]
        #endif
    }
}
