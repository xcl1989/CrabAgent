import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import WorkStore

/// Manages multimodal image attachments stored inside `Attachments/<conversationID>/`.
///
/// Images are downscaled to at most `maxDimension` px and re-encoded as JPEG
/// with EXIF/GPS metadata stripped so sensitive location tags never leave the
/// device. Works on both iOS and macOS (unit tests) via `ImageIO`.
public struct ImageAttachmentStore: Sendable {
    public static let maxDimension: Int = 1536
    public static let maxEncodedBytes: Int = 2 * 1024 * 1024
    public static let jpegQuality: CGFloat = 0.78

    public enum Failure: Error, Equatable {
        case invalidImage
        case encodingFailed
        case tooLarge
    }

    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    private var attachmentsRoot: URL {
        root.appendingPathComponent("Attachments", isDirectory: true)
    }

    private static var writeOptions: Data.WritingOptions {
        #if os(iOS)
        [.atomic, .completeFileProtection]
        #else
        [.atomic]
        #endif
    }

    /// Downscale, strip EXIF/GPS, encode as JPEG and persist under
    /// `Attachments/<conversationID>/<id>.jpg`.
    public func saveImage(data: Data, conversationID: String) throws -> MessageAttachment {
        let (jpeg, width, height) = try Self.prepareJPEG(from: data)
        guard jpeg.count <= Self.maxEncodedBytes else { throw Failure.tooLarge }
        let safeConv = conversationID.replacingOccurrences(of: "/", with: "_")
        let dir = attachmentsRoot.appendingPathComponent(safeConv, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let id = "att-\(UUID().uuidString.lowercased())"
        let filename = "\(id).jpg"
        let dest = dir.appendingPathComponent(filename)
        try jpeg.write(to: dest, options: Self.writeOptions)
        return MessageAttachment(
            id: id, kind: .image,
            relativePath: "Attachments/\(safeConv)/\(filename)",
            mimeType: "image/jpeg",
            width: width, height: height, byteCount: jpeg.count
        )
    }

    /// Resolve an attachment's container-relative path to a local file URL.
    public func url(for attachment: MessageAttachment) -> URL? {
        let parts = attachment.relativePath.split(separator: "/").map(String.init)
        guard parts.first == "Attachments", !parts.contains("..") else { return nil }
        return root.appendingPathComponent(attachment.relativePath)
    }

    public func loadData(for attachment: MessageAttachment) -> Data? {
        guard let url = url(for: attachment) else { return nil }
        return try? Data(contentsOf: url)
    }

    public func loadBase64(for attachment: MessageAttachment) -> String? {
        loadData(for: attachment)?.base64EncodedString()
    }

    /// Delete container-relative paths under `Attachments/`.
    public func remove(relativePaths: [String]) {
        for relative in relativePaths {
            let parts = relative.split(separator: "/").map(String.init)
            guard parts.first == "Attachments", !parts.contains("..") else { continue }
            let fileURL = root.appendingPathComponent(relative)
            try? FileManager.default.removeItem(at: fileURL)
        }
    }

    /// Pure image normalization pipeline (exposed for unit testing).
    public static func prepareJPEG(
        from rawData: Data, maxDimension: Int = ImageAttachmentStore.maxDimension, quality: CGFloat = ImageAttachmentStore.jpegQuality
    ) throws -> (data: Data, width: Int, height: Int) {
        guard let source = CGImageSourceCreateWithData(rawData as CFData, nil) else {
            throw Failure.invalidImage
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            throw Failure.invalidImage
        }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw Failure.encodingFailed
        }
        // Only write compression quality — no EXIF/GPS dictionaries copied.
        let encodeOptions: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality,
        ]
        CGImageDestinationAddImage(destination, cgImage, encodeOptions as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw Failure.encodingFailed
        }
        return (out as Data, cgImage.width, cgImage.height)
    }
}
