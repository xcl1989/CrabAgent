import Foundation
import UniformTypeIdentifiers

/// Files appear in the inbox only after the payload and manifest are complete.
/// The extension never opens the app or touches its database.
struct ShareInbox: Sendable {
    static let groupID = "group.com.crabagent.ios"
    static let byteLimit = 20 * 1024 * 1024

    enum Kind: String, Codable, Sendable {
        case pdf, image, text, docx, xlsx

        private static let docxType = UTType(filenameExtension: "docx") ?? UTType("org.openxmlformats.wordprocessingml.document")
        private static let xlsxType = UTType(filenameExtension: "xlsx") ?? UTType("org.openxmlformats.spreadsheetml.sheet")

        init?(type: UTType) {
            if type.conforms(to: .pdf) { self = .pdf }
            else if let docxType = Self.docxType, type.conforms(to: docxType) { self = .docx }
            else if let xlsxType = Self.xlsxType, type.conforms(to: xlsxType) { self = .xlsx }
            else if type.conforms(to: .image) { self = .image }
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
            }
        }
    }

    struct Entry: Codable, Sendable {
        let id: UUID
        let name: String
        let kind: Kind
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
        return (Entry(id: id, name: Self.displayName(entry.name, kind: entry.kind), kind: entry.kind),
                payload(in: folder, kind: entry.kind))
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
