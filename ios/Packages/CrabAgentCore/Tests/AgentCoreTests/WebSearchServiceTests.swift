import AgentCore
import Foundation
import Testing

private final class SearchStubProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let handler = Self.handler else { return }
        let (status, data) = handler(request)
        let response = HTTPURLResponse(
            url: request.url!, statusCode: status, httpVersion: nil,
            headerFields: ["Content-Type": "text/html; charset=utf-8"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private func stubbedSearchService() -> WebSearchService {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [SearchStubProtocol.self]
    return WebSearchService(session: URLSession(configuration: config))
}

private let sampleBingHTML: String = {
    // Base64URL("https://example.com/unwrapped") = aHR0cHM6Ly9leGFtcGxlLmNvbS91bndyYXBwZWQ
    let wrapped = "https://www.bing.com/ck/a?!&amp;&amp;p=1&amp;u=a1aHR0cHM6Ly9leGFtcGxlLmNvbS91bndyYXBwZWQ&amp;ntb=1"
    return """
    <html><body><ol id="b_results">
      <li class="b_algo"><style type="text/css">.x{color:red}
      body{margin:0}</style>
        <h2><a href="\(wrapped)">上海天气 &amp; 预报</a></h2>
        <div class="b_caption"><p>今天晴转多云，<strong>18°C</strong>。</p></div>
      </li>
      <li class="b_algo">
        <h2><a href="https://www.bing.com/aclick?ld=123">Sponsored Ad</a></h2>
        <p>Ad copy</p>
      </li>
      <li class="b_algo">
        <h2><a href="https://weather.com.cn/shanghai">中国天气网</a></h2>
        <p>上海未来 7 天天气趋势。</p>
      </li>
    </ol></body></html>
    """
}()

private let sampleDuckDuckGoHTML = """
<html><body>
  <div class="result results_links web-result">
    <div class="links_main result__body">
      <h2 class="result__title">
        <a rel="nofollow" class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fdeveloper.apple.com%2Fswiftui%2F&amp;rut=abc">SwiftUI &#x27;Docs&#x27;</a>
      </h2>
      <a class="result__snippet" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fdeveloper.apple.com%2Fswiftui%2F">Build apps across all Apple platforms.</a>
    </div>
  </div>
  <div class="result results_links web-result">
    <div class="links_main result__body">
      <h2 class="result__title">
        <a class="result__a" href="https://duckduckgo.com/y.js?ad=1">Ad Result</a>
      </h2>
      <a class="result__snippet">Skip me</a>
    </div>
  </div>
</body></html>
"""

@Suite("WebSearchService hybrid search & HTML parser", .serialized)
struct WebSearchServiceTests {
    @Test("parseBing extracts titles, unwraps ck/a redirect URLs, strips style and skips ads")
    func parsesBingHTML() {
        let hits = WebSearchHTMLParser.parseBing(html: sampleBingHTML, limit: 5)
        #expect(hits.count == 2)
        #expect(hits[0].title == "上海天气 & 预报")
        #expect(hits[0].url == "https://example.com/unwrapped")
        #expect(hits[0].snippet == "今天晴转多云， 18°C 。")
        #expect(hits[1].url == "https://weather.com.cn/shanghai")
    }

    @Test("parseDuckDuckGo unwraps uddg redirect URLs, decodes entities and skips y.js ads")
    func parsesDuckDuckGoHTML() {
        let hits = WebSearchHTMLParser.parseDuckDuckGo(html: sampleDuckDuckGoHTML, limit: 5)
        #expect(hits.count == 1)
        #expect(hits[0].title == "SwiftUI 'Docs'")
        #expect(hits[0].url == "https://developer.apple.com/swiftui/")
        #expect(hits[0].snippet == "Build apps across all Apple platforms.")
    }

    @Test("prefers desktop results when desktop succeeds and skips phone engines")
    func prefersDesktopWhenAvailable() async throws {
        var phoneCalled = false
        SearchStubProtocol.handler = { _ in
            phoneCalled = true
            return (200, Data(sampleBingHTML.utf8))
        }
        let service = stubbedSearchService()
        let hits = try await service.search(query: "crabagent", limit: 5) { _, _ in
            [DesktopWebSearchHit(title: "Desktop Hit", url: "https://desktop.example", snippet: "from mac")]
        }
        #expect(hits.count == 1)
        #expect(hits[0].title == "Desktop Hit")
        #expect(!phoneCalled)
    }

    @Test("seamlessly falls back to phone search when desktop fails or returns empty")
    func fallsBackWhenDesktopFailsOrEmpty() async throws {
        SearchStubProtocol.handler = { req in
            if req.url?.host == "cn.bing.com" {
                return (200, Data(sampleBingHTML.utf8))
            }
            return (500, Data())
        }
        let service = stubbedSearchService()

        // 1. Desktop throws (e.g., offline or 502)
        let afterError = try await service.search(query: "上海天气", limit: 5) { _, _ in
            throw DesktopLinkError.unreachable("offline")
        }
        #expect(afterError.count == 2)
        #expect(afterError[0].url == "https://example.com/unwrapped")

        // 2. Desktop returns empty
        let afterEmpty = try await service.search(query: "上海天气", limit: 5) { _, _ in [] }
        #expect(afterEmpty.count == 2)
    }

    @Test("falls back from Bing CN to DuckDuckGo HTML when Bing fails")
    func fallsBackAcrossPhoneEngines() async throws {
        SearchStubProtocol.handler = { req in
            if req.url?.host == "cn.bing.com" {
                return (503, Data())
            }
            if req.url?.host == "html.duckduckgo.com" {
                return (200, Data(sampleDuckDuckGoHTML.utf8))
            }
            return (500, Data())
        }
        let service = stubbedSearchService()
        let hits = try await service.search(query: "SwiftUI", limit: 5, desktopSearch: nil)
        #expect(hits.count == 1)
        #expect(hits[0].url == "https://developer.apple.com/swiftui/")
    }
}
