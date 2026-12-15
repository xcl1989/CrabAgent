import Foundation

/// Zero-dependency RFC 5322 `.eml` text extractor for shared email files.
/// Extracts core headers (Subject/From/To/Date with RFC 2047 decoding) and
/// prefers `text/plain` parts, falling back to stripped `text/html`.
public enum EmailTextExtractor: Sendable {
    public static let maxOutputChars = 60_000

    public static func extract(from url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        return extract(data: data)
    }

    public static func extract(data: Data) -> String {
        let raw = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
            ?? String(decoding: data, as: UTF8.self)
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let (headers, body) = splitHeadersAndBody(normalized)
        var out: [String] = []
        if let subject = headers["subject"].map(decodeRFC2047), !subject.isEmpty {
            out.append("主题：\(subject)")
        }
        if let from = headers["from"].map(decodeRFC2047), !from.isEmpty {
            out.append("发件人：\(from)")
        }
        if let to = headers["to"].map(decodeRFC2047), !to.isEmpty {
            out.append("收件人：\(to)")
        }
        if let date = headers["date"], !date.isEmpty {
            out.append("日期：\(date)")
        }

        let extractedBody = extractBody(headers: headers, body: body)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !extractedBody.isEmpty {
            if !out.isEmpty { out.append("") }
            out.append(extractedBody)
        }
        return String(out.joined(separator: "\n").prefix(maxOutputChars))
    }

    private static func splitHeadersAndBody(_ raw: String) -> ([String: String], String) {
        let separatorRange = raw.range(of: "\n\n")
        let headerBlock = separatorRange.map { String(raw[..<$0.lowerBound]) } ?? raw
        let body = separatorRange.map { String(raw[$0.upperBound...]) } ?? ""

        // Unfold RFC 5322 folded header lines (leading space/tab continues previous header).
        var unfolded: [String] = []
        for line in headerBlock.split(separator: "\n", omittingEmptySubsequences: false) {
            let s = String(line)
            if (s.hasPrefix(" ") || s.hasPrefix("\t")), let last = unfolded.popLast() {
                unfolded.append(last + " " + s.trimmingCharacters(in: .whitespaces))
            } else {
                unfolded.append(s)
            }
        }
        var dict: [String: String] = [:]
        for line in unfolded {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty, dict[key] == nil { dict[key] = val }
        }
        return (dict, body)
    }

    private static func extractBody(headers: [String: String], body: String) -> String {
        let contentType = headers["content-type"] ?? "text/plain"
        let lowerCT = contentType.lowercased()

        if lowerCT.contains("multipart/"), let boundary = extractParam(named: "boundary", from: contentType) {
            let delimiter = "--" + boundary
            let parts = body.components(separatedBy: delimiter)
            var plainParts: [String] = []
            var htmlParts: [String] = []
            for part in parts.dropFirst() {
                let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty || trimmed.hasPrefix("--") { continue }
                let cleanPart = part.hasPrefix("\n") ? String(part.dropFirst()) : part
                let (pHeaders, pBody) = splitHeadersAndBody(cleanPart)
                let pCT = (pHeaders["content-type"] ?? "text/plain").lowercased()
                let disp = (pHeaders["content-disposition"] ?? "").lowercased()
                if disp.contains("attachment") { continue }
                if pCT.contains("multipart/") {
                    let nested = extractBody(headers: pHeaders, body: pBody)
                    if !nested.isEmpty { plainParts.append(nested) }
                } else if pCT.contains("text/plain") {
                    let decoded = decodeTransfer(pBody, encoding: pHeaders["content-transfer-encoding"], charset: extractParam(named: "charset", from: pHeaders["content-type"] ?? ""))
                    if !decoded.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        plainParts.append(decoded)
                    }
                } else if pCT.contains("text/html") {
                    let decoded = decodeTransfer(pBody, encoding: pHeaders["content-transfer-encoding"], charset: extractParam(named: "charset", from: pHeaders["content-type"] ?? ""))
                    let stripped = stripHTML(decoded)
                    if !stripped.isEmpty { htmlParts.append(stripped) }
                }
            }
            if !plainParts.isEmpty { return plainParts.joined(separator: "\n\n") }
            if !htmlParts.isEmpty { return htmlParts.joined(separator: "\n\n") }
            return ""
        }

        let decoded = decodeTransfer(
            body,
            encoding: headers["content-transfer-encoding"],
            charset: extractParam(named: "charset", from: contentType)
        )
        return lowerCT.contains("text/html") ? stripHTML(decoded) : decoded
    }

    private static func extractParam(named name: String, from header: String) -> String? {
        let pattern = "(?i)\\b\(NSRegularExpression.escapedPattern(for: name))\\s*=\\s*(?:\"([^\"]+)\"|([^;\\s]+))"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: header, range: NSRange(header.startIndex..., in: header)) else {
            return nil
        }
        for idx in 1...2 {
            if let r = Range(match.range(at: idx), in: header) {
                return String(header[r])
            }
        }
        return nil
    }

    private static func decodeTransfer(_ body: String, encoding: String?, charset: String?) -> String {
        let enc = (encoding ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let stringEncoding = resolveEncoding(charset)
        switch enc {
        case "base64":
            let compact = body.filter { !$0.isWhitespace }
            guard let data = Data(base64Encoded: compact) else { return body }
            return String(data: data, encoding: stringEncoding) ?? String(decoding: data, as: UTF8.self)
        case "quoted-printable":
            let data = decodeQuotedPrintable(body)
            return String(data: data, encoding: stringEncoding) ?? String(decoding: data, as: UTF8.self)
        default:
            return body
        }
    }

    private static func decodeQuotedPrintable(_ input: String) -> Data {
        let cleaned = input.replacingOccurrences(of: "=\n", with: "")
        var bytes: [UInt8] = []
        bytes.reserveCapacity(cleaned.utf8.count)
        let scalars = Array(cleaned.utf8)
        var i = 0
        while i < scalars.count {
            if scalars[i] == 0x3D, i + 2 < scalars.count,
               let hi = hexVal(scalars[i + 1]), let lo = hexVal(scalars[i + 2]) {
                bytes.append((hi << 4) | lo)
                i += 3
            } else {
                bytes.append(scalars[i])
                i += 1
            }
        }
        return Data(bytes)
    }

    private static func hexVal(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 0x30...0x39: byte - 0x30
        case 0x41...0x46: byte - 0x41 + 10
        case 0x61...0x66: byte - 0x61 + 10
        default: nil
        }
    }

    private static func decodeRFC2047(_ value: String) -> String {
        guard value.contains("=?") else { return value }
        let pattern = #"=\?([^?]+)\?([BbQq])\?([^?]+)\?="#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return value }
        let ns = value as NSString
        let matches = regex.matches(in: value, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return value }
        var result = value
        for match in matches.reversed() {
            guard let fullRange = Range(match.range, in: result),
                  let csRange = Range(match.range(at: 1), in: result),
                  let modeRange = Range(match.range(at: 2), in: result),
                  let payloadRange = Range(match.range(at: 3), in: result) else { continue }
            let charset = String(result[csRange])
            let mode = result[modeRange].uppercased()
            let payload = String(result[payloadRange])
            let enc = resolveEncoding(charset)
            let decodedData: Data?
            if mode == "B" {
                decodedData = Data(base64Encoded: payload)
            } else {
                decodedData = decodeQuotedPrintable(payload.replacingOccurrences(of: "_", with: " "))
            }
            if let decodedData,
               let text = String(data: decodedData, encoding: enc) ?? String(data: decodedData, encoding: .utf8) {
                result.replaceSubrange(fullRange, with: text)
            }
        }
        return result
    }

    private static func resolveEncoding(_ charset: String?) -> String.Encoding {
        let lower = (charset ?? "utf-8").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch lower {
        case "utf-8", "utf8": return .utf8
        case "iso-8859-1", "latin1": return .isoLatin1
        case "gbk", "gb2312", "gb18030":
            let cfEnc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
            return String.Encoding(rawValue: cfEnc)
        default: return .utf8
        }
    }

    private static func stripHTML(_ html: String) -> String {
        var text = html
        // Drop script/style blocks.
        if let rx = try? NSRegularExpression(pattern: #"(?is)<(script|style)[^>]*>.*?</\1>"#) {
            text = rx.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        }
        // Replace block/break tags with newlines.
        if let rx = try? NSRegularExpression(pattern: #"(?i)<\s*(br|p|div|li|tr|h[1-6])[^>]*>"#) {
            text = rx.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "\n")
        }
        // Strip remaining tags.
        if let rx = try? NSRegularExpression(pattern: #"<[^>]+>"#) {
            text = rx.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        }
        text = text
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return lines.joined(separator: "\n")
    }
}
