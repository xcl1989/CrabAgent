import Compression
import Foundation

/// Zero-dependency OOXML (`.docx` / `.xlsx` / `.pptx`) text extractor.
/// Parses the ZIP Central Directory, inflates XML entries using Apple's
/// `Compression` framework (`COMPRESSION_ZLIB`), and reads text via
/// `Foundation.XMLParser`. Keeps memory bounded (max 200 rows per sheet,
/// max 120 slides, max 60,000 chars total).
public enum OfficeTextExtractor: Sendable {
    public static let maxOutputChars = 60_000
    public static let maxSheetRows = 200
    public static let maxSlides = 120

    public static func extractDocx(from url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        return try extractDocx(data: data)
    }

    public static func extractDocx(data: Data) throws -> String {
        let entries = try unzipEntries(data: data, matching: { $0 == "word/document.xml" })
        guard let xmlData = entries["word/document.xml"] else {
            throw ContainerError.extractionFailed
        }
        let parser = DocxXMLDelegate()
        let xml = XMLParser(data: xmlData)
        xml.delegate = parser
        _ = xml.parse()
        let text = parser.paragraphs.filter { !$0.isEmpty }.joined(separator: "\n")
        return String(text.prefix(maxOutputChars))
    }

    public static func extractXlsx(from url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        return try extractXlsx(data: data)
    }

    public static func extractXlsx(data: Data) throws -> String {
        let entries = try unzipEntries(data: data, matching: { name in
            name == "xl/sharedStrings.xml" || (name.hasPrefix("xl/worksheets/sheet") && name.hasSuffix(".xml"))
        })
        let sharedStrings: [String] = {
            guard let sst = entries["xl/sharedStrings.xml"] else { return [] }
            let del = SharedStringsDelegate()
            let p = XMLParser(data: sst)
            p.delegate = del
            _ = p.parse()
            return del.strings
        }()
        let sheetNames = entries.keys.filter { $0.hasPrefix("xl/worksheets/sheet") }.sorted()
        guard !sheetNames.isEmpty else { throw ContainerError.extractionFailed }

        var sections: [String] = []
        for (idx, name) in sheetNames.enumerated() {
            guard let sheetData = entries[name] else { continue }
            let del = SheetXMLDelegate(sharedStrings: sharedStrings, maxRows: maxSheetRows)
            let p = XMLParser(data: sheetData)
            p.delegate = del
            _ = p.parse()
            if !del.rows.isEmpty {
                let header = sheetNames.count > 1 ? "## Sheet \(idx + 1)\n" : ""
                let body = del.rows.map { $0.joined(separator: "\t") }.joined(separator: "\n")
                sections.append(header + body)
            }
        }
        return String(sections.joined(separator: "\n\n").prefix(maxOutputChars))
    }

    public static func extractPptx(from url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        return try extractPptx(data: data)
    }

    public static func extractPptx(data: Data) throws -> String {
        let entries = try unzipEntries(data: data, matching: { name in
            (name.hasPrefix("ppt/slides/slide") && name.hasSuffix(".xml"))
                || (name.hasPrefix("ppt/notesSlides/notesSlide") && name.hasSuffix(".xml"))
        })
        let slideNumbers = entries.keys
            .compactMap { Self.slideIndex(from: $0, prefix: "ppt/slides/slide") }
            .sorted()
            .prefix(maxSlides)
        guard !slideNumbers.isEmpty else { throw ContainerError.extractionFailed }

        var sections: [String] = []
        for num in slideNumbers {
            guard let slideData = entries["ppt/slides/slide\(num).xml"] else { continue }
            let slideDel = PptxXMLDelegate()
            let slideParser = XMLParser(data: slideData)
            slideParser.delegate = slideDel
            _ = slideParser.parse()

            var parts: [String] = []
            if !slideDel.paragraphs.isEmpty {
                parts.append(slideDel.paragraphs.joined(separator: "\n"))
            }
            if let notesData = entries["ppt/notesSlides/notesSlide\(num).xml"] {
                let notesDel = PptxXMLDelegate()
                let notesParser = XMLParser(data: notesData)
                notesParser.delegate = notesDel
                _ = notesParser.parse()
                let notesText = notesDel.paragraphs.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !notesText.isEmpty {
                    parts.append("【备注】\n\(notesText)")
                }
            }
            if !parts.isEmpty {
                sections.append("## Slide \(num)\n" + parts.joined(separator: "\n"))
            }
        }
        return String(sections.joined(separator: "\n\n").prefix(maxOutputChars))
    }

    private static func slideIndex(from path: String, prefix: String) -> Int? {
        guard path.hasPrefix(prefix), path.hasSuffix(".xml") else { return nil }
        let start = path.index(path.startIndex, offsetBy: prefix.count)
        let end = path.index(path.endIndex, offsetBy: -4)
        guard start < end else { return nil }
        return Int(path[start..<end])
    }

    // MARK: - Minimal ZIP reader (Stored + Deflate)

    static func unzipEntries(data: Data, matching predicate: (String) -> Bool) throws -> [String: Data] {
        // Locate End of Central Directory (PK\x05\x06) scanning from end (max 64KB comment).
        let count = data.count
        guard count >= 22 else { throw ContainerError.extractionFailed }
        let searchStart = max(0, count - 65_557)
        var eocdOffset = -1
        for i in stride(from: count - 22, through: searchStart, by: -1) {
            if data[i] == 0x50 && data[i + 1] == 0x4B && data[i + 2] == 0x05 && data[i + 3] == 0x06 {
                eocdOffset = i
                break
            }
        }
        guard eocdOffset >= 0 else { throw ContainerError.extractionFailed }

        let totalEntries = Int(readUInt16(data, eocdOffset + 10))
        let cdOffset = Int(readUInt32(data, eocdOffset + 16))
        guard cdOffset >= 0, cdOffset < count else { throw ContainerError.extractionFailed }

        var result: [String: Data] = [:]
        var pos = cdOffset
        for _ in 0..<totalEntries {
            guard pos + 46 <= count,
                  data[pos] == 0x50, data[pos + 1] == 0x4B, data[pos + 2] == 0x01, data[pos + 3] == 0x02 else { break }
            let method = readUInt16(data, pos + 10)
            let compSize = Int(readUInt32(data, pos + 20))
            let uncompSize = Int(readUInt32(data, pos + 24))
            let nameLen = Int(readUInt16(data, pos + 28))
            let extraLen = Int(readUInt16(data, pos + 30))
            let commentLen = Int(readUInt16(data, pos + 32))
            let localHeaderOffset = Int(readUInt32(data, pos + 42))

            let nameStart = pos + 46
            guard nameStart + nameLen <= count else { break }
            let name = String(decoding: data[nameStart..<(nameStart + nameLen)], as: UTF8.self)
            pos = nameStart + nameLen + extraLen + commentLen

            guard predicate(name), uncompSize <= 10 * 1024 * 1024 else { continue }
            guard localHeaderOffset + 30 <= count,
                  data[localHeaderOffset] == 0x50, data[localHeaderOffset + 1] == 0x4B,
                  data[localHeaderOffset + 2] == 0x03, data[localHeaderOffset + 3] == 0x04 else { continue }
            let lNameLen = Int(readUInt16(data, localHeaderOffset + 26))
            let lExtraLen = Int(readUInt16(data, localHeaderOffset + 28))
            let payloadStart = localHeaderOffset + 30 + lNameLen + lExtraLen
            guard payloadStart + compSize <= count else { continue }
            let compressed = data.subdata(in: payloadStart..<(payloadStart + compSize))

            if method == 0 {
                result[name] = compressed
            } else if method == 8 {
                if let inflated = inflateRawDeflate(compressed, expectedSize: max(uncompSize, compSize * 4)) {
                    result[name] = inflated
                }
            }
        }
        return result
    }

    private static func inflateRawDeflate(_ compressed: Data, expectedSize: Int) -> Data? {
        let dstCapacity = max(4096, min(expectedSize + 1024, 16 * 1024 * 1024))
        var dst = Data(count: dstCapacity)
        let decodedSize = compressed.withUnsafeBytes { srcPtr -> Int in
            guard let srcBase = srcPtr.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return dst.withUnsafeMutableBytes { dstPtr -> Int in
                guard let dstBase = dstPtr.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(dstBase, dstCapacity, srcBase, compressed.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard decodedSize > 0 else { return nil }
        dst.count = decodedSize
        return dst
    }

    private static func readUInt16(_ data: Data, _ offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readUInt32(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    // MARK: - XML Delegates

    private final class DocxXMLDelegate: NSObject, XMLParserDelegate {
        var paragraphs: [String] = []
        private var current = ""
        private var inText = false

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String] = [:]) {
            let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
            if local == "p" { current = "" }
            else if local == "t" { inText = true }
            else if local == "tab" { current += "\t" }
            else if local == "br" { current += "\n" }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if inText { current += string }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
            if local == "t" { inText = false }
            else if local == "p" {
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { paragraphs.append(trimmed) }
                current = ""
            }
        }
    }

    private final class SharedStringsDelegate: NSObject, XMLParserDelegate {
        var strings: [String] = []
        private var current = ""
        private var inSI = false
        private var inT = false

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String] = [:]) {
            let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
            if local == "si" { inSI = true; current = "" }
            else if local == "t", inSI { inT = true }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if inT { current += string }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
            if local == "t" { inT = false }
            else if local == "si" {
                strings.append(current)
                inSI = false
                current = ""
            }
        }
    }

    private final class SheetXMLDelegate: NSObject, XMLParserDelegate {
        let sharedStrings: [String]
        let maxRows: Int
        var rows: [[String]] = []
        private var currentRow: [String] = []
        private var cellType: String = ""
        private var cellValue = ""
        private var capture = false

        init(sharedStrings: [String], maxRows: Int) {
            self.sharedStrings = sharedStrings
            self.maxRows = maxRows
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String] = [:]) {
            guard rows.count < maxRows else { return }
            let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
            if local == "row" { currentRow = [] }
            else if local == "c" {
                cellType = attributes["t"] ?? ""
                cellValue = ""
            } else if local == "v" || local == "t" {
                capture = true
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if capture { cellValue += string }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            guard rows.count < maxRows else { return }
            let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
            if local == "v" || local == "t" {
                capture = false
            } else if local == "c" {
                let resolved: String
                if cellType == "s", let idx = Int(cellValue.trimmingCharacters(in: .whitespacesAndNewlines)),
                   sharedStrings.indices.contains(idx) {
                    resolved = sharedStrings[idx]
                } else {
                    resolved = cellValue.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if !resolved.isEmpty { currentRow.append(resolved) }
                cellValue = ""
            } else if local == "row" {
                if !currentRow.isEmpty { rows.append(currentRow) }
                currentRow = []
            }
        }
    }

    private final class PptxXMLDelegate: NSObject, XMLParserDelegate {
        var paragraphs: [String] = []
        private var current = ""
        private var inText = false

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String] = [:]) {
            let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
            if local == "p" { current = "" }
            else if local == "t" { inText = true }
            else if local == "br" { current += "\n" }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if inText { current += string }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
            if local == "t" { inText = false }
            else if local == "p" {
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { paragraphs.append(trimmed) }
                current = ""
            }
        }
    }
}
