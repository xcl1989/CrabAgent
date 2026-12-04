import Foundation

/// "Read this link" (tools roadmap §2.1 follow-up): the user pastes a URL
/// into the composer — typically an article from WeChat — and the page
/// becomes a document in the conversation, so the digest and the document
/// tools work on it like any other share.
///
/// Split in two so the parsing is pure and testable:
///   - `HTMLTextExtractor` turns markup into `{title, text}` with a small
///     readability heuristic (prefer `<article>`, else the densest block).
///   - `WebPageFetcher` does the network hop and is injectable in tests.
public struct WebPage: Sendable, Equatable {
    public var title: String
    public var text: String
    public var url: String
    public init(title: String, text: String, url: String) { self.title = title; self.text = text; self.url = url }
}

public enum HTMLTextExtractor {
    /// Returns nil when nothing readable is left (bot challenge, empty
    /// page, video-only post).
    public static func extract(html: String, url: String) -> WebPage? {
        let title = contentAttribute(html, name: "og:title")
            ?? firstMatch(html, pattern: #"<title[^>]*>([^<]+)</title>"#)
            ?? url
        let cleaned = title
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let body = readableBody(html) else { return nil }
        return WebPage(title: String(cleaned.prefix(120)), text: body, url: url)
    }

    /// Detect an http(s) link anywhere in the composer text. Returns the
    /// first URL found so the UI can offer "读取网页" before sending.
    public static func firstURL(in text: String) -> URL? {
        let pattern = #"https?://[^\s<>"'\)\]\}，。；、）】]+"#
        guard let range = text.range(of: pattern, options: .regularExpression) else { return nil }
        var candidate = String(text[range]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?"))
        // WeChat and others wrap with a trailing ')' that belongs to prose.
        if candidate.hasSuffix("(") { candidate.removeLast() }
        return URL(string: candidate)
    }

    // MARK: - Body heuristics

    private static func readableBody(_ html: String) -> String? {
        let stripped = stripNoise(html)
        // 1. A real article container.
        for tag in ["article", "main"] {
            if let inner = innermost(stripped, tag: tag), let text = paragraphs(in: inner), text.count >= 200 {
                return text
            }
        }
        // 2. WeChat puts the post in `<div id="js_content">`.
        if let range = stripped.range(of: #"<div[^>]+id=["']js_content["'][^>]*>"#, options: .regularExpression) {
            let after = String(stripped[range.upperBound...])
            if let text = paragraphs(in: after), text.count >= 200 { return text }
        }
        // 3. Paragraph runs. `<p>` elements do not nest, so they can be
        //    matched reliably; group the ones that sit close together in
        //    the markup (an ad block or a comment section is separated by
        //    a longer stretch of chrome), then keep the longest run.
        let paragraphRanges = Self.matches(stripped, pattern: #"<p\b[^>]*>.*?</p>"#)
        var runs: [[String]] = []
        var current: [String] = []
        var lastEnd = stripped.startIndex
        for nsRange in paragraphRanges {
            guard let range = Range(nsRange, in: stripped) else { continue }
            guard let text = paragraphs(in: String(stripped[range])), text.count >= 2 else { continue }
            let gap = stripped.distance(from: lastEnd, to: range.lowerBound)
            if !current.isEmpty, gap > 400 { runs.append(current); current = [] }
            current.append(text)
            lastEnd = range.upperBound
        }
        if !current.isEmpty { runs.append(current) }
        // Prefer the run with the most text; penalise runs made of many
        // very short lines (menus, tag clouds).
        func score(_ run: [String]) -> Int {
            let total = run.reduce(0) { $0 + $1.count }
            let short = run.filter { $0.count < 8 }.count
            return total - short * 20
        }
        guard let best = runs.max(by: { score($0) < score($1) }) else { return nil }
        let joined = best.joined(separator: "\n")
        return joined.count >= 200 ? String(joined.prefix(60_000)) : nil
    }

    private static func stripNoise(_ html: String) -> String {
        var s = html
        for tag in ["script", "style", "noscript", "svg", "nav", "header", "footer", "aside", "form", "iframe"] {
            s = s.replacingOccurrences(of: #"<\#(tag)\b[^>]*>.*?</\#(tag)>"#, with: " ", options: [.regularExpression, .caseInsensitive])
        }
        s = Self.removeAll(s, pattern: #"<!--.*?-->"#)
        return s
    }

    private static func innermost(_ html: String, tag: String) -> String? {
        guard let open = html.range(of: #"<\#(tag)\b[^>]*>"#, options: .regularExpression) else { return nil }
        guard let close = html.range(of: "</\(tag)>", range: open.upperBound..<html.endIndex) else { return nil }
        return String(html[open.upperBound..<close.lowerBound])
    }

    /// Paragraph text inside a chunk: `<p>`, `<br>`-separated lines and
    /// block elements, collapsed, with the title-like first line kept.
    private static func paragraphs(in chunk: String) -> String? {
        var s = chunk
        s = s.replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"</(?:p|div|section|h[1-6]|li|blockquote|tr)>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        s = decodeEntities(s)
        let lines = s.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return nil }
        // Drop lines that are obviously chrome: share prompts, "阅读原文".
        let chrome = ["点击上方", "关注我们", "扫码", "二维码", "分享到", "阅读原文", "喜欢此内容的人还喜欢", "微信扫一扫", "赞", "在看"]
        let kept = lines.filter { line in
            line.count > 1 && !chrome.contains { line.contains($0) }
        }
        let joined = kept.joined(separator: "\n")
        return joined.isEmpty ? nil : String(joined.prefix(60_000))
    }

    private static func decodeEntities(_ s: String) -> String {
        var out = s
        let map = ["&nbsp;": " ", "&amp;": "&", "&quot;": "\"", "&#39;": "'", "&lt;": "<", "&gt;": ">", "&mdash;": "—", "&ndash;": "–", "&hellip;": "…", "&ldquo;": "“", "&rdquo;": "”", "&lsquo;": "‘", "&rsquo;": "’"]
        for (k, v) in map { out = out.replacingOccurrences(of: k, with: v) }
        // Numeric entities: &#12345; and &#x1F600;
        out = replaceEntities(out, pattern: #"&#x([0-9A-Fa-f]+);"#, radix: 16)
        out = replaceEntities(out, pattern: #"&#([0-9]+);"#, radix: 10)
        return out
    }

    private static func replaceEntities(_ s: String, pattern: String, radix: Int) -> String {
        var out = s
        for nsRange in matches(out, pattern: pattern).reversed() {
            guard let range = Range(nsRange, in: out) else { continue }
            // `&#x6587;` → inner is "#x6587"; `&#20013;` → inner is "#20013".
            let inner = out[out.index(after: range.lowerBound)..<out.index(before: range.upperBound)]
            let digits = radix == 16 ? inner.dropFirst(2) : inner.dropFirst()
            if let code = UInt32(digits, radix: radix), let scalar = Unicode.Scalar(code) {
                out.replaceSubrange(range, with: String(scalar))
            }
        }
        return out
    }

    private static func matches(_ s: String, pattern: String) -> [NSRange] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return [] }
        return regex.matches(in: s, range: NSRange(s.startIndex..., in: s)).map(\.range)
    }

    private static func removeAll(_ s: String, pattern: String) -> String {
        var out = s
        for nsRange in matches(out, pattern: pattern).reversed() {
            if let range = Range(nsRange, in: out) { out.replaceSubrange(range, with: " ") }
        }
        return out
    }

    /// `content="…"` of the `<meta>` whose property/name is `name`.
    /// Attribute order varies, so match the whole tag then pull the
    /// attribute out instead of assuming `content` comes last.
    private static func contentAttribute(_ html: String, name: String) -> String? {
        for nsRange in matches(html, pattern: #"<meta\b[^>]*>"#) {
            guard let range = Range(nsRange, in: html) else { continue }
            let tag = String(html[range])
            guard tag.range(of: "(?:property|name)=[\"']\(name)[\"']", options: .regularExpression) != nil else { continue }
            guard let c = tag.range(of: "content=[\"']([^\"']+)[\"']", options: .regularExpression) else { continue }
            // Capture group 1 sits between the quotes after `content=`.
            let inner = tag[c]
            guard let open = inner.firstIndex(of: "\"") ?? inner.firstIndex(of: "'"),
                  let close = inner.lastIndex(of: "\"") ?? inner.lastIndex(of: "'"), open < close else { continue }
            return String(inner[inner.index(after: open)..<close])
        }
        return nil
    }

    private static func firstMatch(_ s: String, pattern: String) -> String? {
        guard let range = s.range(of: pattern, options: .regularExpression) else { return nil }
        let full = String(s[range])
        guard let open = full.firstIndex(of: "\"") ?? full.firstIndex(of: "'"),
              let close = full.lastIndex(of: "\"") ?? full.lastIndex(of: "'"), open < close else { return nil }
        return String(full[full.index(after: open)..<close])
    }
}

/// Network hop. `session` injectable; a plain browser-like User-Agent
/// because some hosts (WeChat included) serve an interstitial to
/// `CFNetwork` default UA.
public struct WebPageFetcher: Sendable {
    public enum Failure: Error, Equatable {
        case badURL
        case http(Int)
        case unreadable
        case tooLarge
    }

    private let session: URLSession
    private let limit: Int

    public init(session: URLSession? = nil, limit: Int = 5 * 1024 * 1024) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.httpCookieStorage = nil
            config.urlCache = nil
            config.timeoutIntervalForRequest = 20
            config.waitsForConnectivity = false
            self.session = URLSession(configuration: config)
        }
        self.limit = limit
    }

    public func fetch(_ url: URL) async throws -> WebPage {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else { throw Failure.badURL }
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        request.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw Failure.unreadable }
        guard (200...299).contains(http.statusCode) else { throw Failure.http(http.statusCode) }
        guard data.count <= limit else { throw Failure.tooLarge }
        let html = Self.decode(data, http: http) ?? String(decoding: data, as: UTF8.self)
        guard let page = HTMLTextExtractor.extract(html: html, url: url.absoluteString), page.text.count >= 200 else { throw Failure.unreadable }
        return page
    }

    static func decode(_ data: Data, http: HTTPURLResponse) -> String? {
        let header = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        func charset(_ s: String) -> String? {
            guard let r = s.range(of: "charset=") else { return nil }
            return String(s[r.upperBound...].prefix(12)).split(whereSeparator: { $0 == ";" || $0 == " " }).first.map(String.init)
        }
        if let cs = charset(header) {
            let enc = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringConvertIANACharSetNameToEncoding(cs as CFString)))
            if let decoded = String(data: data, encoding: enc) { return decoded }
        }
        // Meta charset sniff (first 2 KB).
        let head = String(decoding: data.prefix(2048), as: UTF8.self)
        if let cs = charset(head.lowercased()) {
            let enc = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringConvertIANACharSetNameToEncoding(cs as CFString)))
            if let decoded = String(data: data, encoding: enc) { return decoded }
        }
        return String(data: data, encoding: .utf8)
    }
}
