import Foundation
import UniformTypeIdentifiers

/// Files appear in the inbox only after the payload and manifest are complete.
/// The extension never opens the app or touches its database.
struct ShareInbox: Sendable {
    static let groupID = "group.com.crabagent.ios"
    static let byteLimit = 20 * 1024 * 1024
    static let maxBatchCount = 10

    enum Kind: String, Codable, Sendable {
        case pdf, image, text, docx, xlsx, pptx, eml, url

        private static let docxType = UTType(filenameExtension: "docx") ?? UTType("org.openxmlformats.wordprocessingml.document")
        private static let xlsxType = UTType(filenameExtension: "xlsx") ?? UTType("org.openxmlformats.spreadsheetml.sheet")
        private static let pptxType = UTType(filenameExtension: "pptx") ?? UTType("org.openxmlformats.presentationml.presentation")
        private static let emlType = UTType(filenameExtension: "eml") ?? UTType("com.apple.mail.email")

        init?(type: UTType) {
            if type.conforms(to: .pdf) { self = .pdf }
            else if let docxType = Self.docxType, type.conforms(to: docxType) { self = .docx }
            else if let xlsxType = Self.xlsxType, type.conforms(to: xlsxType) { self = .xlsx }
            else if let pptxType = Self.pptxType, type.conforms(to: pptxType) { self = .pptx }
            else if let emlType = Self.emlType, type.conforms(to: emlType) { self = .eml }
            else if type.identifier == "public.email-message" || type.identifier == "com.apple.mail.email" { self = .eml }
            else if type.conforms(to: .image) { self = .image }
            else if type.conforms(to: .url) && !type.conforms(to: .fileURL) { self = .url }
            else if type.conforms(to: .plainText) { self = .text }
            else { return nil }
        }

        var fileExtension: String {
            switch self {
            case .pdf: "pdf"
            case .image: "image" // ImageIO detects the format from contents.
            case .text: "txt"
            case .docx: "docx"
            case .xlsx: "xlsx"
            case .pptx: "pptx"
            case .eml: "eml"
            case .url: "url"
            }
        }
    }

    struct Entry: Codable, Sendable {
        let id: UUID
        let name: String
        let kind: Kind
        /// Present when multiple items were shared together (e.g. multi-image).
        /// Single-item shares leave this nil for backward compatibility.
        let batchItems: [BatchEntry]?

        init(id: UUID, name: String, kind: Kind, batchItems: [BatchEntry]? = nil) {
            self.id = id
            self.name = name
            self.kind = kind
            self.batchItems = batchItems
        }
    }

    struct BatchEntry: Codable, Sendable {
        let filename: String
        let name: String
        let kind: Kind
    }

    struct BatchPayload: Sendable {
        let data: Data
        let kind: Kind
        let name: String
    }

    struct ResolvedItem: Sendable {
        let name: String
        let kind: Kind
        let url: URL
    }

    enum Failure: Error, Equatable { case unavailable, tooLarge, invalid }

    let root: URL

    static func shared() throws -> Self {
        guard let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID) else {
            throw Failure.unavailable
        }
        return Self(root: group.appendingPathComponent("ShareInbox", isDirectory: true))
    }

    func enqueue(file: URL, kind: Kind, name: String) throws {
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true else { throw Failure.invalid }
        guard (values.fileSize ?? 0) <= Self.byteLimit else { throw Failure.tooLarge }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        try enqueue(data: handle.read(upToCount: Self.byteLimit + 1) ?? Data(), kind: kind, name: name)
    }

    func enqueue(data: Data, kind: Kind, name: String) throws {
        guard !data.isEmpty else { throw Failure.invalid }
        guard data.count <= Self.byteLimit else { throw Failure.tooLarge }
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        let id = UUID()
        let temporary = root.appendingPathComponent(".\(id.uuidString)", isDirectory: true)
        try manager.createDirectory(at: temporary, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: temporary) }
        let entry = Entry(id: id, name: Self.displayName(name, kind: kind), kind: kind)
        try data.write(to: payload(in: temporary, kind: kind), options: [.atomic, .completeFileProtection])
        try JSONEncoder().encode(entry).write(to: manifest(in: temporary), options: [.atomic, .completeFileProtection])
        try manager.moveItem(at: temporary, to: directory(id))
    }

    /// Atomically publishes 1...maxBatchCount shared payloads as a single
    /// inbox entry so multi-image shares land in one conversation together.
    func enqueueBatch(_ items: [BatchPayload]) throws {
        guard !items.isEmpty, items.count <= Self.maxBatchCount else { throw Failure.invalid }
        if items.count == 1, let only = items.first {
            try enqueue(data: only.data, kind: only.kind, name: only.name)
            return
        }
        var totalBytes = 0
        for item in items {
            guard !item.data.isEmpty else { throw Failure.invalid }
            guard item.data.count <= Self.byteLimit else { throw Failure.tooLarge }
            totalBytes += item.data.count
        }
        guard totalBytes <= Self.byteLimit * 2 else { throw Failure.tooLarge }

        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        let id = UUID()
        let temporary = root.appendingPathComponent(".\(id.uuidString)", isDirectory: true)
        try manager.createDirectory(at: temporary, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: temporary) }

        var manifestItems: [BatchEntry] = []
        for (idx, item) in items.enumerated() {
            let filename = "item-\(idx).\(item.kind.fileExtension)"
            let safeName = Self.displayName(item.name, kind: item.kind)
            try item.data.write(to: temporary.appendingPathComponent(filename), options: [.atomic, .completeFileProtection])
            manifestItems.append(BatchEntry(filename: filename, name: safeName, kind: item.kind))
        }
        let lead = items[0]
        let batchTitle = Self.displayName(lead.name, kind: lead.kind) + " 等 \(items.count) 份"
        let entry = Entry(id: id, name: batchTitle, kind: lead.kind, batchItems: manifestItems)
        try JSONEncoder().encode(entry).write(to: manifest(in: temporary), options: [.atomic, .completeFileProtection])
        try manager.moveItem(at: temporary, to: directory(id))
    }

    func pending() throws -> [UUID] {
        let items: [URL]
        do {
            items = try FileManager.default.contentsOfDirectory(
                at: root, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles]
            )
        } catch let error as CocoaError where [.fileNoSuchFile, .fileReadNoSuchFile].contains(error.code) { return [] }
        return items.compactMap { url -> (UUID, Date)? in
            guard let id = UUID(uuidString: url.lastPathComponent) else { return nil }
            let date = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
            return (id, date)
        }.sorted { ($0.1, $0.0.uuidString) < ($1.1, $1.0.uuidString) }.map(\.0)
    }

    func read(_ id: UUID) throws -> (Entry, URL) {
        let folder = directory(id)
        let entry = try JSONDecoder().decode(Entry.self, from: Data(contentsOf: manifest(in: folder)))
        guard entry.id == id else { throw Failure.invalid }
        return (Entry(id: id, name: Self.displayName(entry.name, kind: entry.kind), kind: entry.kind, batchItems: entry.batchItems),
                payload(in: folder, kind: entry.kind))
    }

    /// Reads single-item or multi-item inbox entries uniformly.
    func readBatch(_ id: UUID) throws -> (title: String, items: [ResolvedItem]) {
        let folder = directory(id)
        let entry = try JSONDecoder().decode(Entry.self, from: Data(contentsOf: manifest(in: folder)))
        guard entry.id == id else { throw Failure.invalid }
        if let batch = entry.batchItems, !batch.isEmpty {
            let resolved = batch.map { item in
                ResolvedItem(
                    name: Self.displayName(item.name, kind: item.kind),
                    kind: item.kind,
                    url: folder.appendingPathComponent(item.filename)
                )
            }
            return (entry.name, resolved)
        }
        let singleName = Self.displayName(entry.name, kind: entry.kind)
        return (singleName, [ResolvedItem(name: singleName, kind: entry.kind, url: payload(in: folder, kind: entry.kind))])
    }

    func remove(_ id: UUID) throws {
        try FileManager.default.removeItem(at: directory(id))
    }

    private func directory(_ id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    private func manifest(in folder: URL) -> URL {
        folder.appendingPathComponent("entry.json")
    }

    private func payload(in folder: URL, kind: Kind) -> URL {
        folder.appendingPathComponent("payload.\(kind.fileExtension)")
    }

    private static func displayName(_ name: String, kind: Kind) -> String {
        let basename = name.replacingOccurrences(of: "\\", with: "/").split(separator: "/").last ?? ""
        let safe = String(basename.filter { !$0.isNewline && !$0.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return safe.isEmpty || safe == "." || safe == ".." ? "shared.\(kind.fileExtension)" : String(safe.prefix(160))
    }
}
