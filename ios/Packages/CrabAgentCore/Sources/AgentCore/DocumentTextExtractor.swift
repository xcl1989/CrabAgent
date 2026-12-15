import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import Vision

/// OCR is device-local. Downsample before recognition and bound scanned pages
/// so one large attachment cannot monopolize processing.
enum DocumentTextExtractor {
    private static let imageSize = 2048
    private static let scannedPageLimit = 12

    static func extract(from url: URL) async throws -> String {
        try await _Concurrency.Task.detached(priority: .userInitiated) {
            let ext = url.pathExtension.lowercased()
            switch ext {
            case "pdf": return try pdf(at: url)
            case "image", "jpg", "jpeg", "png", "heic", "heif", "webp": return try image(at: url)
            case "docx": return try OfficeTextExtractor.extractDocx(from: url)
            case "xlsx": return try OfficeTextExtractor.extractXlsx(from: url)
            case "pptx": return try OfficeTextExtractor.extractPptx(from: url)
            case "eml": return try EmailTextExtractor.extract(from: url)
            case "txt", "md", "markdown", "csv", "json", "log", "":
                let data = try Data(contentsOf: url)
                if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]),
                   let text = String(data: data, encoding: .utf16) { return text }
                return String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            default: throw ContainerError.unsupportedType(ext)
            }
        }.value
    }

    private static func image(at url: URL) throws -> String {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: imageSize,
              ] as CFDictionary) else { throw ContainerError.extractionFailed }
        return try recognize(image)
    }

    private static func pdf(at url: URL) throws -> String {
        guard let document = PDFDocument(url: url), !document.isLocked else { throw ContainerError.extractionFailed }
        var scanned = 0
        var skipped = false
        var pages: [String] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            if let text = page.string, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                pages.append(text)
            } else if scanned < scannedPageLimit {
                scanned += 1
                if let raster = render(page) {
                    let text = try recognize(raster)
                    if !text.isEmpty { pages.append(text) }
                }
            } else {
                skipped = true
            }
        }
        if skipped { pages.append("[仅对前 \(scannedPageLimit) 个无文本页做了 OCR；其余扫描页未识别。]") }
        return pages.joined(separator: "\n\n")
    }

    private static func render(_ page: PDFPage) -> CGImage? {
        guard let ref = page.pageRef else { return nil }
        let bounds = page.bounds(for: .cropBox)
        let longest = max(bounds.width, bounds.height)
        guard longest.isFinite, bounds.width > 0, bounds.height > 0 else { return nil }
        let width = max(1, Int((bounds.width / longest * CGFloat(imageSize)).rounded()))
        let height = max(1, Int((bounds.height / longest * CGFloat(imageSize)).rounded()))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let frame = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(frame)
        context.concatenate(ref.getDrawingTransform(.cropBox, rect: frame, rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(ref)
        return context.makeImage()
    }

    private static func recognize(_ image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let supported = try request.supportedRecognitionLanguages()
        let languages = ["zh-Hans", "en-US"].filter(supported.contains)
        if !languages.isEmpty { request.recognitionLanguages = languages }
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}
