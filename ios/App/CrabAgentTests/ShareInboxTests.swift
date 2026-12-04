import Foundation
import Testing
@testable import CrabAgent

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
