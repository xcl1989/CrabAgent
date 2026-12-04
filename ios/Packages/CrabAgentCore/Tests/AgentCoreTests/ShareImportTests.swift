import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import AgentCore
import WorkStore

@Test @MainActor
func shareImportIsIsolatedAndIdempotentAcrossDatabaseReopen() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let container = AppContainer(root: root)
    let model = AppModel(container: container)
    await model.bootstrapConversations()
    let originalID = try #require(model.activeConversationID)
    model.draft = "original unsent draft"
    let file = root.appendingPathComponent("payload.txt")
    try Data("only in shared conversation".utf8).write(to: file)
    let id = UUID()
    let doc = try #require(await model.importShare(id: id, from: file, displayName: "sample.txt"))
    let sharedID = try #require(model.activeConversationID)
    #expect(originalID != sharedID)
    // SQLite stores ISO 8601 timestamps at whole-second precision.
    #expect(model.documents.map(\.id) == [doc.id])
    #expect(model.documents.first?.displayName == "sample.txt")
    #expect(model.transcript.isEmpty)
    #expect(model.draft.isEmpty)
    await model.activate(originalID)
    #expect(model.documents.isEmpty)
    #expect(model.draft == "original unsent draft")

    let reopened = AppModel(container: AppContainer(root: root))
    await reopened.bootstrapConversations()
    #expect(reopened.activeConversationID == sharedID)
    #expect(reopened.documents.map(\.id) == [doc.id])
    #expect(reopened.documents.first?.textDigest == doc.textDigest)
    #expect(try await reopened.importShare(id: id, from: file, displayName: "sample.txt") == nil)
    #expect(reopened.conversations.count == 2)
    #expect(try await reopened.container.text(of: doc) == "only in shared conversation")
}

@Test @MainActor
func corruptShareDoesNotCreateConversationOrLeaveSnapshot() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let container = AppContainer(root: root)
    let model = AppModel(work: InMemoryWorkStore(), container: container)
    await model.bootstrapConversations()
    let original = model.activeConversationID
    let file = root.appendingPathComponent("payload.image")
    try Data("not an image".utf8).write(to: file)
    await #expect(throws: ContainerError.extractionFailed) {
        try await model.importShare(id: UUID(), from: file, displayName: "broken.png")
    }
    #expect(model.activeConversationID == original)
    #expect(model.conversations.count == 1)
    #expect(try FileManager.default.contentsOfDirectory(atPath: container.importsDirectory.path).isEmpty)
}

@Test(arguments: ["image", "pdf"])
func recognizesImageAndImageOnlyPDFAndPersistsOCR(_ ext: String) async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let container = AppContainer(root: root)
    let file = root.appendingPathComponent("fixture.\(ext)")
    try writeOCRFixture(to: file, renderPDF: ext == "pdf")
    let doc = try await container.importDocument(from: file, conversationID: "ocr-test")
    let reopened = AppContainer(root: root)
    #expect(try await reopened.text(of: doc).contains("INVOICE 8426"))
    let snapshot = root.appendingPathComponent(doc.relativePath)
    let ocr = snapshot.appendingPathExtension("ocr")
    #expect(FileManager.default.fileExists(atPath: ocr.path))
    reopened.removeImported(relativePaths: [doc.relativePath])
    #expect(!FileManager.default.fileExists(atPath: ocr.path))
    #expect(!FileManager.default.fileExists(atPath: snapshot.path))
}

private func writeOCRFixture(to file: URL, renderPDF: Bool) throws {
    var frame = CGRect(x: 0, y: 0, width: 840, height: 240)
    let context = try #require(CGContext(
        data: nil, width: Int(frame.width), height: Int(frame.height), bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ))
    context.setFillColor(gray: 1, alpha: 1)
    context.fill(frame)
    let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 62, nil)
    let line = CTLineCreateWithAttributedString(NSAttributedString(
        string: "INVOICE 8426", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]
    ))
    context.textPosition = CGPoint(x: 45, y: 95)
    CTLineDraw(line, context)
    let image = try #require(context.makeImage())
    if renderPDF {
        let pdf = try #require(CGContext(file as CFURL, mediaBox: &frame, nil))
        pdf.beginPDFPage(nil)
        pdf.draw(image, in: frame)
        pdf.endPDFPage()
        pdf.closePDF()
    } else {
        let destination = try #require(CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
    }
}
