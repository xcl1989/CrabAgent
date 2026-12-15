import Foundation
import Testing
import UniformTypeIdentifiers
@testable import CrabAgent

@Test func shareInboxSupportsOfficeDocxAndXlsx() throws {
    let docxType = try #require(UTType("org.openxmlformats.wordprocessingml.document"))
    let xlsxType = try #require(UTType("org.openxmlformats.spreadsheetml.sheet"))
    #expect(ShareInbox.Kind(type: docxType) == .docx)
    #expect(ShareInbox.Kind(type: xlsxType) == .xlsx)

    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let inbox = ShareInbox(root: root)
    try inbox.enqueue(data: Data("PK\u{03}\u{04}".utf8), kind: .docx, name: "合同.docx")
    let id = try #require(inbox.pending().first)
    let (entry, file) = try inbox.read(id)
    #expect(entry.kind == .docx)
    #expect(file.pathExtension == "docx")
}

@Test func shareInboxRoundTripIgnoresUnpublishedItems() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let inbox = ShareInbox(root: root)
    #expect(try inbox.pending().isEmpty)
    let incomplete = root.appendingPathComponent(".\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: incomplete, withIntermediateDirectories: true)
    #expect(try inbox.pending().isEmpty)
    let payload = Data("example 8426".utf8)
    try inbox.enqueue(data: payload, kind: .text, name: "../my-note.txt")
    let id = try #require(inbox.pending().first)
    let (entry, file) = try inbox.read(id)
    #expect(entry.name == "my-note.txt")
    #expect(entry.kind == .text)
    #expect(try Data(contentsOf: file) == payload)
    try inbox.remove(id)
    #expect(try inbox.pending().isEmpty)
}

@Test func shareInboxRejectsOversizedPayloadBeforePublishing() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let inbox = ShareInbox(root: root)
    #expect(throws: ShareInbox.Failure.tooLarge) {
        try inbox.enqueue(data: Data(count: ShareInbox.byteLimit + 1), kind: .pdf, name: "large.pdf")
    }
    #expect(try inbox.pending().isEmpty)
}

@Test func shareInboxSupportsPptxEmlUrlAndMultiItemBatches() throws {
    let pptxType = try #require(UTType("org.openxmlformats.presentationml.presentation"))
    #expect(ShareInbox.Kind(type: pptxType) == .pptx)
    #expect(ShareInbox.Kind(type: .url) == .url)
    if let emlType = UTType(filenameExtension: "eml") {
        #expect(ShareInbox.Kind(type: emlType) == .eml)
    }

    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let inbox = ShareInbox(root: root)
    try inbox.enqueueBatch([
        .init(data: Data("img1".utf8), kind: .image, name: "shot1.png"),
        .init(data: Data("img2".utf8), kind: .image, name: "shot2.png"),
    ])
    let id = try #require(inbox.pending().first)
    let batch = try inbox.readBatch(id)
    #expect(batch.items.count == 2)
    #expect(batch.items[0].name == "shot1.png")
    #expect(batch.items[1].name == "shot2.png")
    #expect(try Data(contentsOf: batch.items[0].url) == Data("img1".utf8))
    #expect(try Data(contentsOf: batch.items[1].url) == Data("img2".utf8))
}
