import Foundation

/// Seamless hybrid web search for iOS:
/// 1. If a paired desktop is available, tries the desktop search proxy first
///    (reusing the Mac's SearXNG / DuckDuckGo & proxy setup).
/// 2. If desktop is unpaired, offline, errors out, or returns no results,
///    transparently falls back to on-device direct search across multiple
///    zero-config engines (Bing CN → DuckDuckGo HTML → Bing Global).
///
/// The caller and the user never have to pick or configure a search backend.
public struct WebSearchService: Sendable {
    public typealias DesktopSearch = @Sendable (String, Int) async throws -> [DesktopWebSearchHit]

    public enum Failure: Error, Equatable {
        case emptyQuery
        case allEnginesFailed(String)
    }

    private let session: URLSession
    private let userAgent: String

    public init(
        session: URLSession? = nil,
        userAgent: String = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
    ) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.httpCookieStorage = nil
            config.urlCache = nil
            config.timeoutIntervalForRequest = 10
            config.timeoutIntervalForResource = 12
            config.waitsForConnectivity = false
            self.session = URLSession(configuration: config)
        }
        self.userAgent = userAgent
    }

    public func search(
        query: String,
        limit: Int = 5,
        desktopSearch: DesktopSearch? = nil
    ) async throws -> [DesktopWebSearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw Failure.emptyQuery }
        let clampedLimit = max(1, min(10, limit))

        // 1. Prefer desktop search when paired and reachable; fail silently to phone search.
        if let desktopSearch {
            if let desktopHits = try? await desktopSearch(trimmed, clampedLimit), !desktopHits.isEmpty {
                return Array(desktopHits.prefix(clampedLimit))
            }
        }

        // 2. On-device zero-config engines: Bing CN works directly in mainland China
        //    without a VPN; DuckDuckGo HTML and Bing Global cover global/proxied networks.
        var lastError: String?
        var anySucceeded = false

        let attempts: [@Sendable () async throws -> [DesktopWebSearchHit]] = [
            { try await searchBing(query: trimmed, limit: clampedLimit, host: "cn.bing.com") },
            { try await searchDuckDuckGo(query: trimmed, limit: clampedLimit) },
            { try await searchBing(query: trimmed, limit: clampedLimit, host: "www.bing.com") },
        ]

        for attempt in attempts {
            if _Concurrency.Task.isCancelled { throw CancellationError() }
            do {
                let hits = try await attempt()
                anySucceeded = true
                if !hits.isEmpty {
                    return Array(hits.prefix(clampedLimit))
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error.localizedDescription
            }
        }

        if anySucceeded {
            return []
        }
        throw Failure.allEnginesFailed(lastError ?? "网络连接不可用")
    }

    // MARK: - On-device engines

    private func searchBing(query: String, limit: Int, host: String) async throws -> [DesktopWebSearchHit] {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = "/search"
        components.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "pq", value: query),
        ]
        guard let url = components.url else { return [] }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw NSError(domain: "WebSearchService", code: code, userInfo: [NSLocalizedDescriptionKey: "Bing HTTP \(code)"])
        }
        let html = WebPageFetcher.decode(data, http: http) ?? String(decoding: data, as: UTF8.self)
        return WebSearchHTMLParser.parseBing(html: html, limit: limit)
    }

    private func searchDuckDuckGo(query: String, limit: Int) async throws -> [DesktopWebSearchHit] {
        guard let url = URL(string: "https://html.duckduckgo.com/html/") else { return [] }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        request.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        request.httpBody = Data(Self.formEncoded([("q", query), ("b", "")]).utf8)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw NSError(domain: "WebSearchService", code: code, userInfo: [NSLocalizedDescriptionKey: "DuckDuckGo HTTP \(code)"])
        }
        let html = WebPageFetcher.decode(data, http: http) ?? String(decoding: data, as: UTF8.self)
        return WebSearchHTMLParser.parseDuckDuckGo(html: html, limit: limit)
    }

    private static func formEncoded(_ pairs: [(String, String)]) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?")
        return pairs.map { key, value in
            let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(k)=\(v)"
        }.joined(separator: "&")
    }
}

// MARK: - Pure HTML parsers (unit-tested independently)

public enum WebSearchHTMLParser {
    /// Parses `<li class="b_algo">` items from Bing search HTML.
    public static func parseBing(html: String, limit: Int) -> [DesktopWebSearchHit] {
        guard limit > 0 else { return [] }
        let cleaned = stripNoise(html)
        let starts = matches(cleaned, pattern: #"<li\b[^>]*class=["'][^"']*\bb_algo\b[^"']*["'][^>]*>"#)
        guard !starts.isEmpty else { return [] }

        var results: [DesktopWebSearchHit] = []
        var seen: Set<String> = []

        for (index, startRange) in starts.enumerated() {
            guard let openRange = Range(startRange, in: cleaned) else { continue }
            let sliceStart = openRange.upperBound
            let sliceEnd: String.Index
            if index + 1 < starts.count, let nextRange = Range(starts[index + 1], in: cleaned) {
                sliceEnd = nextRange.lowerBound
            } else if let listClose = cleaned.range(of: "</ol>", options: .caseInsensitive, range: sliceStart..<cleaned.endIndex) {
                sliceEnd = listClose.lowerBound
            } else {
                sliceEnd = cleaned.endIndex
            }
            let block = String(cleaned[sliceStart..<sliceEnd].prefix(20_000))

            // Prefer `<h2><a ...>title</a></h2>`; fall back to `<a class="tilk" ...>`.
            let linkMatch: (href: String, title: String)? = {
                if let h2 = firstCapture(block, pattern: #"<h2\b[^>]*>(.*?)</h2>"#),
                   let anchor = firstAnchor(in: h2) {
                    return anchor
                }
                if let anchor = firstAnchorWithClass(in: block, className: "tilk") {
                    return anchor
                }
                return nil
            }()
            guard let linkMatch else { continue }

            let rawURL = decodeEntities(linkMatch.href).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !isBingAdURL(rawURL) else { continue }
            let resolvedURL = unwrapBingURL(rawURL) ?? rawURL
            guard isValidHTTPURL(resolvedURL), seen.insert(resolvedURL).inserted else { continue }

            let title = cleanInlineText(linkMatch.title)
            guard !title.isEmpty else { continue }

            let rawSnippet = firstCapture(block, pattern: #"<div\b[^>]*class=["'][^"']*\bb_caption\b[^"']*["'][^>]*>.*?<p\b[^>]*>(.*?)</p>"#)
                ?? firstCapture(block, pattern: #"<p\b[^>]*>(.*?)</p>"#)
                ?? firstCapture(block, pattern: #"<div\b[^>]*class=["'][^"']*\bb_lineclamp\d*\b[^"']*["'][^>]*>(.*?)</div>"#)
                ?? ""
            let snippet = cleanInlineText(rawSnippet)

            results.append(DesktopWebSearchHit(title: title, url: resolvedURL, snippet: snippet))
            if results.count >= limit { break }
        }
        return results
    }

    /// Parses `<div class="... result__body">` items from DuckDuckGo HTML.
    public static func parseDuckDuckGo(html: String, limit: Int) -> [DesktopWebSearchHit] {
        guard limit > 0 else { return [] }
        let cleaned = stripNoise(html)
        let starts = matches(cleaned, pattern: #"<div\b[^>]*class=["'][^"']*\bresult__body\b[^"']*["'][^>]*>"#)
        guard !starts.isEmpty else { return [] }

        var results: [DesktopWebSearchHit] = []
        var seen: Set<String> = []

        for (index, startRange) in starts.enumerated() {
            guard let openRange = Range(startRange, in: cleaned) else { continue }
            let sliceStart = openRange.upperBound
            let sliceEnd: String.Index
            if index + 1 < starts.count, let nextRange = Range(starts[index + 1], in: cleaned) {
                sliceEnd = nextRange.lowerBound
            } else {
                sliceEnd = cleaned.endIndex
            }
            let block = String(cleaned[sliceStart..<sliceEnd].prefix(12_000))

            guard let anchor = firstAnchorWithClass(in: block, className: "result__a") else { continue }
            let rawURL = decodeEntities(anchor.href).trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedURL = unwrapDuckDuckGoURL(rawURL)
            guard !resolvedURL.contains("duckduckgo.com/y.js") else { continue }
            guard isValidHTTPURL(resolvedURL), seen.insert(resolvedURL).inserted else { continue }

            let title = cleanInlineText(anchor.title)
            guard !title.isEmpty else { continue }

            let rawSnippet = firstCapture(
                block,
                pattern: #"<(?:a|div)\b[^>]*class=["'][^"']*\bresult__snippet\b[^"']*["'][^>]*>(.*?)</(?:a|div)>"#
            ) ?? ""
            let snippet = cleanInlineText(rawSnippet)

            results.append(DesktopWebSearchHit(title: title, url: resolvedURL, snippet: snippet))
            if results.count >= limit { break }
        }
        return results
    }

    // MARK: - URL unwrapping

    public static func unwrapBingURL(_ raw: String) -> String? {
        guard let comps = URLComponents(string: raw),
              let host = comps.host?.lowercased(), host.hasSuffix("bing.com"),
              comps.path.hasPrefix("/ck/a"),
              let u = comps.queryItems?.first(where: { $0.name == "u" })?.value,
              u.count > 2 else { return nil }
        var b64 = String(u.dropFirst(2))
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = b64.count % 4
        if rem != 0 { b64 += String(repeating: "=", count: 4 - rem) }
        guard let data = Data(base64Encoded: b64),
              let decoded = String(data: data, encoding: .utf8),
              isValidHTTPURL(decoded) else { return nil }
        return decoded
    }

    public static func unwrapDuckDuckGoURL(_ raw: String) -> String {
        let normalized = raw.hasPrefix("//") ? "https:" + raw : raw
        guard let comps = URLComponents(string: normalized),
              let host = comps.host?.lowercased(), host.hasSuffix("duckduckgo.com"),
              comps.path.hasPrefix("/l/"),
              let uddg = comps.queryItems?.first(where: { $0.name == "uddg" })?.value,
              isValidHTTPURL(uddg) else {
            return normalized
        }
        return uddg
    }

    // MARK: - Helpers

    private static func isBingAdURL(_ url: String) -> Bool {
        guard let comps = URLComponents(string: url),
              let host = comps.host?.lowercased() else { return false }
        return host.hasSuffix("bing.com") && comps.path.hasPrefix("/aclick")
    }

    private static func isValidHTTPURL(_ s: String) -> Bool {
        guard let url = URL(string: s),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else { return false }
        return true
    }

    private static func stripNoise(_ html: String) -> String {
        var out = html
        for pattern in [
            #"<script\b[^>]*>.*?</script>"#,
            #"<style\b[^>]*>.*?</style>"#,
            #"<!--.*?-->"#,
        ] {
            out = replacing(out, pattern: pattern, with: " ")
        }
        return out
    }

    private static func firstAnchor(in html: String) -> (href: String, title: String)? {
        guard let regex = try? NSRegularExpression(
            pattern: #"<a\b([^>]*)>(.*?)</a>"#,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) else { return nil }
        let nsRange = NSRange(html.startIndex..., in: html)
        guard let m = regex.firstMatch(in: html, range: nsRange),
              let attrRange = Range(m.range(at: 1), in: html),
              let bodyRange = Range(m.range(at: 2), in: html),
              let href = extractAttribute("href", from: String(html[attrRange])) else { return nil }
        return (href, String(html[bodyRange]))
    }

    private static func firstAnchorWithClass(in html: String, className: String) -> (href: String, title: String)? {
        guard let regex = try? NSRegularExpression(
            pattern: #"<a\b([^>]*)>(.*?)</a>"#,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) else { return nil }
        let nsRange = NSRange(html.startIndex..., in: html)
        for m in regex.matches(in: html, range: nsRange) {
            guard let attrRange = Range(m.range(at: 1), in: html),
                  let bodyRange = Range(m.range(at: 2), in: html) else { continue }
            let attrs = String(html[attrRange])
            guard let cls = extractAttribute("class", from: attrs),
                  cls.split(whereSeparator: \.isWhitespace).contains(Substring(className)),
                  let href = extractAttribute("href", from: attrs) else { continue }
            return (href, String(html[bodyRange]))
        }
        return nil
    }

    private static func extractAttribute(_ name: String, from attrs: String) -> String? {
        if let val = firstCapture(attrs, pattern: #"\b\#(name)\s*=\s*"([^"]+)""#) { return val }
        if let val = firstCapture(attrs, pattern: #"\b\#(name)\s*=\s*'([^']+)'"#) { return val }
        return nil
    }

    private static func cleanInlineText(_ htmlFragment: String) -> String {
        let stripped = replacing(htmlFragment, pattern: #"<[^>]+>"#, with: " ")
        let decoded = decodeEntities(stripped)
        return decoded
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func decodeEntities(_ s: String) -> String {
        var out = s
        let named = [
            "&nbsp;": " ", "&amp;": "&", "&quot;": "\"", "&#39;": "'", "&#x27;": "'",
            "&apos;": "'", "&lt;": "<", "&gt;": ">", "&mdash;": "—", "&ndash;": "–",
            "&hellip;": "…", "&ldquo;": "“", "&rdquo;": "”", "&lsquo;": "‘", "&rsquo;": "’",
        ]
        for (k, v) in named { out = out.replacingOccurrences(of: k, with: v) }
        out = replaceNumericEntities(out, pattern: #"&#x([0-9A-Fa-f]+);"#, radix: 16)
        out = replaceNumericEntities(out, pattern: #"&#([0-9]+);"#, radix: 10)
        return out
    }

    private static func replaceNumericEntities(_ s: String, pattern: String, radix: Int) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return s }
        var out = s
        let hits = regex.matches(in: out, range: NSRange(out.startIndex..., in: out))
        for m in hits.reversed() {
            guard let fullRange = Range(m.range, in: out),
                  let digitsRange = Range(m.range(at: 1), in: out),
                  let code = UInt32(out[digitsRange], radix: radix),
                  let scalar = Unicode.Scalar(code) else { continue }
            out.replaceSubrange(fullRange, with: String(scalar))
        }
        return out
    }

    private static func matches(_ s: String, pattern: String) -> [NSRange] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return [] }
        return regex.matches(in: s, range: NSRange(s.startIndex..., in: s)).map(\.range)
    }

    private static func firstCapture(_ s: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return nil }
        guard let m = regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              m.numberOfRanges > 1,
              let range = Range(m.range(at: 1), in: s) else { return nil }
        return String(s[range])
    }

    private static func replacing(_ s: String, pattern: String, with replacement: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return s }
        return regex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: replacement)
    }
}
