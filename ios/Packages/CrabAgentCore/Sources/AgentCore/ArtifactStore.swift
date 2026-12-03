import Foundation
import WorkStore

/// Writes artifacts into the app container under
/// `Artifacts/<conversationID>/<slug>.<ext>` with a per-name version
/// counter: the first write is `v1`, the next `v2`, and so on. The model
/// never sees a path — it passes `filename` (slug) and `format`, and the
/// store returns an `Artifact` whose `relativePath` stays inside the
/// container.
public struct ArtifactStore: Sendable {
    public enum Failure: Error, Equatable {
        case invalidFilename(String)
        case unsupportedFormat(String)
        case emptyContent
        case tooLarge(Int)
        case writeFailed(String)
    }

    public static let supportedFormats: [String: String] = ["md": "md", "json": "json"]
    public static let maxBytes = 2 * 1024 * 1024

    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    /// Validate and normalize a model-supplied filename: lowercase, ASCII
    /// letters/digits/`-`/`_`, ≤ 48 chars, extension stripped. Refuses
    /// separators, dots-only names and anything path-like.
    public static func normalizeFilename(_ raw: String) -> String? {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let dot = name.lastIndex(of: "."), supportedFormats[String(name[name.index(after: dot)...])] != nil {
            name = String(name[..<dot])
        }
        guard !name.isEmpty, name != ".", name != ".." else { return nil }
        guard !name.contains("/"), !name.contains("\\"), !name.contains("..") else { return nil }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-_")
        guard name.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        return String(name.prefix(48))
    }

    public static func validateJSON(_ text: String) -> Bool {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) != nil
    }

    /// Determine the next version for a given conversation + filename by
    /// looking at what is already on disk. Version numbers only ever go up;
    /// a deleted file does not free its number.
    public func nextVersion(conversationID: String, filename: String, ext: String) -> Int {
        let dir = directory(conversationID: conversationID)
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        let prefix = filename + ".v"
        let versions = files.compactMap { f -> Int? in
            guard f.hasPrefix(prefix), f.hasSuffix("." + ext) else { return nil }
            let middle = f.dropFirst(prefix.count).dropLast(ext.count + 1)
            return Int(middle)
        }
        return (versions.max() ?? 0) + 1
    }

    /// Write content and return the artifact record. `taskID` and
    /// `executionID` come from the invocation so the completion judge can
    /// tie the file to the run that produced it.
    public func write(
        conversationID: String, taskID: String, executionID: String,
        filename rawFilename: String, format: String, content: String, now: Date = Date()
    ) throws -> Artifact {
        guard let ext = Self.supportedFormats[format.lowercased()] else { throw Failure.unsupportedFormat(format) }
        guard let filename = Self.normalizeFilename(rawFilename) else { throw Failure.invalidFilename(rawFilename) }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw Failure.emptyContent }
        guard content.utf8.count <= Self.maxBytes else { throw Failure.tooLarge(content.utf8.count) }
        if ext == "json", !Self.validateJSON(content) { throw Failure.unsupportedFormat("json must be valid JSON") }

        let version = nextVersion(conversationID: conversationID, filename: filename, ext: ext)
        let dir = directory(conversationID: conversationID)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fileName = "\(filename).v\(version).\(ext)"
        let dest = dir.appendingPathComponent(fileName)
        let data = Data(content.utf8)
        do {
            try data.write(to: dest, options: Self.writeOptions)
        } catch {
            throw Failure.writeFailed(String(describing: error))
        }
        let relative = "Artifacts/\(conversationID)/\(fileName)"
        return Artifact(
            id: "\(conversationID)/\(filename)#v\(version)", taskID: taskID, executionID: executionID,
            relativePath: relative, contentDigest: Digest.sha256Hex(content), format: ext,
            version: version, byteCount: data.count
        )
    }

    public func url(for artifact: Artifact) -> URL {
        root.appendingPathComponent(artifact.relativePath)
    }

    public func read(_ artifact: Artifact) throws -> String {
        try String(contentsOf: url(for: artifact), encoding: .utf8)
    }

    private func directory(conversationID: String) -> URL {
        // Conversation ids are app-generated (`conv-<uuid>`); sanitize
        // anyway so a hand-edited record cannot escape the container.
        let safe = conversationID.replacingOccurrences(of: "/", with: "_")
        return root.appendingPathComponent("Artifacts", isDirectory: true).appendingPathComponent(safe, isDirectory: true)
    }

    private static var writeOptions: Data.WritingOptions {
        #if os(iOS)
        [.atomic, .completeFileProtection]
        #else
        [.atomic]
        #endif
    }
}
