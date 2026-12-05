import Foundation
import Testing

@testable import AgentCore
import WorkStore

// MARK: - URL detection

@Test("firstURL finds a link in prose and ignores punctuation after it")
func firstURLDetection() {
    let a = HTMLTextExtractor.firstURL(in: "刚看到这篇 https://mp.weixin.qq.com/s/AbC123 觉得不错")
    #expect(a?.absoluteString == "https://mp.weixin.qq.com/s/AbC123")
    let b = HTMLTextExtractor.firstURL(in: "看这个（https://example.com/post?a=1&b=2），有空读读")
    #expect(b?.absoluteString == "https://example.com/post?a=1&b=2", "closing paren belongs to the prose")
    let c = HTMLTextExtractor.firstURL(in: "结尾有句号。https://example.com/x. 还有后文")
    #expect(c?.host == "example.com")
    #expect(HTMLTextExtractor.firstURL(in: "没有链接") == nil)
    #expect(HTMLTextExtractor.firstURL(in: "ftp://x.y") == nil)
}

// MARK: - HTML → text

private let weChatLikeHTML = """
<!DOCTYPE html><html><head><meta property="og:title" content="Q1 预算怎么分 &amp; 为什么">
<script>var a = 1; document.write("噪声噪声噪声噪声噪声噪声噪声噪声噪声噪声噪声噪声");</script>
<style>.x{color:red}</style></head>
<body><nav>首页 登录 关于我们 扫码关注</nav>
<div class="wrapper"><div class="side">热门文章 推荐阅读 二维码</div>
<div id="js_content"><p>这是正文的第一段，讲了预算的总盘子大约两百万，以及为什么要先出方案，还提到了整体节奏和时间线的大致安排，读完后能对全局有一个基本的判断。</p>
<p>第二段说明各团队的分配比例：研发四成、市场三成、其余留给基础设施和备用金，并解释了为什么备用金不能少于总量的百分之十，这一点在往年的执行中曾经被忽略。</p>
<p>第三段提到下周要和李经理对接口文档，再把法务的付款周期确认一遍，避免合同条款和实际执行出现偏差，最后给出了一份可以照着做的检查清单。</p>
<p>第四段是结尾，强调数字还会微调，但优先级不变：先方案，再预算，最后才是人员和设备的补充。</p></div>
</div><footer>关注我们 &copy; 2026 点击在看</footer></body></html>
"""

@Test("extract prefers an article container and strips script/style/nav/footer")
func extractArticle() {
    let page = HTMLTextExtractor.extract(html: weChatLikeHTML, url: "https://mp.weixin.qq.com/s/x")
    let p = try! #require(page)
    #expect(p.title == "Q1 预算怎么分 & 为什么", "og:title wins over <title>, entities decoded")
    #expect(p.text.contains("预算的总盘子大约两百万"))
    #expect(p.text.contains("先方案，再预算"))
    #expect(!p.text.contains("噪声噪声"), "script content is noise")
    #expect(!p.text.contains("扫码关注"), "nav is noise")
    #expect(!p.text.contains("点击在看"), "footer is noise")
    #expect(!p.text.contains("热门文章"), "sidebar is not the article")
}

@Test("extract falls back to the densest block when there is no <article>")
func extractDensestBlock() {
    let html = """
    <html><body>
    <div class="menu">首页 产品 关于 联系 加入我们 更多更多更多</div>
    <div class="post">
      <p>这是一个没有 article 标签的普通网页，但正文足够长，应该被密度算法选中，因为它和菜单、推广位相比文字占比最高。</p>
      <p>第二段继续补充细节，让文本量超过两百个字符的门槛，否则会退回到无法识别，那样用户就会看到一个失败的提示。</p>
      <p>第三段再写一点，确保整个块的文字密度明显高于菜单和其他装饰性元素的总和，这样打分的时候才会稳赢。</p>
      <p>第四段收尾，再补一句凑长度的话，保证整体超过两百字，这样才不会被门槛挡掉。</p>
      <p>第五段继续补充一些背景信息，说明为什么这个页面值得被完整提取出来而不是只留一个标题，以及后续还会怎么更新。</p>
    </div>
    <div class="ads">广告 广告 广告 广告 广告 广告 广告 广告 广告 广告</div>
    </body></html>
    """
    let page = try! #require(HTMLTextExtractor.extract(html: html, url: "https://example.com/a"))
    #expect(page.text.contains("密度算法选中"))
    #expect(!page.text.contains("广告"))
    #expect(page.title == "https://example.com/a", "no title → url")
}

@Test("extract returns nil for pages with no readable text")
func extractUnreadable() {
    #expect(HTMLTextExtractor.extract(html: "<html><body><p>短</p></body></html>", url: "u") == nil)
    #expect(HTMLTextExtractor.extract(html: "<html><script>only</script></html>", url: "u") == nil)
}

@Test("numeric entities decode")
func entityDecoding() {
    let html = "<article><p>\u{201C}引号\u{201D} &#20013;&#x6587; " + String(repeating: "字", count: 220) + "</p></article>"
    let page = try! #require(HTMLTextExtractor.extract(html: html, url: "u"))
    #expect(page.text.hasPrefix("“引号” 中文"))
}

// MARK: - Import into a conversation

@MainActor
@Test("importWebPage writes a text document with the source URL and title")
func importWebPage() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let container = AppContainer(root: root)
    let model = AppModel(work: InMemoryWorkStore(), container: container)
    await model.bootstrapConversations()
    let doc = try await model.importWebPage(WebPage(title: "预算说明", text: "正文".padding(toLength: 300, withPad: "。", startingAt: 0), url: "https://mp.weixin.qq.com/s/x"))
    #expect(doc.displayName == "预算说明.txt")
    #expect(model.documents.map(\.id) == [doc.id])
    let text = try await container.text(of: doc)
    #expect(text.hasPrefix("来源：https://mp.weixin.qq.com/s/x\n\n正文"))
}

@MainActor
@Test("importWebPage refuses without an active conversation")
func importWebPageNoConversation() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let model = AppModel(work: InMemoryWorkStore(), container: AppContainer(root: root))
    await #expect(throws: ContainerError.noActiveConversation) {
        try await model.importWebPage(WebPage(title: "t", text: "x", url: "u"))
    }
}

// MARK: - Network (URLProtocol stub)

private final class StubProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let handler = Self.handler else { return }
        let (status, data) = handler(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "text/html; charset=utf-8"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private func stubbedFetcher() -> WebPageFetcher {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StubProtocol.self]
    return WebPageFetcher(session: URLSession(configuration: config))
}

@Suite(.serialized) struct FetchTests {}

extension FetchTests {
@Test("fetch sends a browser UA and returns the parsed page")
func fetchParses() async throws {
    StubProtocol.handler = { request in
        #expect(request.value(forHTTPHeaderField: "User-Agent")?.contains("iPhone") == true)
        return (200, Data(weChatLikeHTML.utf8))
    }
    let page = try await stubbedFetcher().fetch(URL(string: "https://mp.weixin.qq.com/s/x")!)
    #expect(page.title == "Q1 预算怎么分 & 为什么")
}

@Test("fetch maps HTTP errors, oversized bodies and unreadable pages")
func fetchFailures() async throws {
    StubProtocol.handler = { _ in (404, Data("nope".utf8)) }
    await #expect(throws: WebPageFetcher.Failure.http(404)) {
        try await stubbedFetcher().fetch(URL(string: "https://example.com/missing")!)
    }
    StubProtocol.handler = { _ in (200, Data("<html><body>empty</body></html>".utf8)) }
    await #expect(throws: WebPageFetcher.Failure.unreadable) {
        try await stubbedFetcher().fetch(URL(string: "https://example.com/empty")!)
    }
    await #expect(throws: WebPageFetcher.Failure.badURL) {
        try await stubbedFetcher().fetch(URL(string: "file:///etc/passwd")!)
    }
    StubProtocol.handler = { _ in (200, Data(repeating: 65, count: 6 * 1024 * 1024)) }
    await #expect(throws: WebPageFetcher.Failure.tooLarge) {
        try await stubbedFetcher().fetch(URL(string: "https://example.com/big")!)
    }
}

@Test("extract handles div/table portal pages without article or p tags and extracts <title>")
func extractDivPortalAndTitle() throws {
    let portalHTML = """
    <html><head><meta charset="utf-8"><title>上海天气预报 - 天气网</title></head>
    <body>
      <nav>首页 导航</nav>
      <div class="weather-box">
        <div class="city">上海市今天天气预报</div>
        <table><tr><td>今日温度</td><td>12°C ~ 19°C</td></tr><tr><td>空气质量</td><td>良 62 东北风 3 级</td></tr></table>
        <div class="tip">早晚温差较大，外出建议携带薄外套，夜间局部有短时阵雨。</div>
      </div>
    </body></html>
    """
    let page = try #require(HTMLTextExtractor.extract(html: portalHTML, url: "https://weather.example.com/sh"))
    #expect(page.title == "上海天气预报 - 天气网")
    #expect(page.text.contains("12°C ~ 19°C"))
    #expect(page.text.contains("早晚温差较大"))
    #expect(!page.text.contains("导航"))
}

@Test("web_fetch tool seamlessly falls back when on-device fetch fails")
func webFetchToolFallsBackToDesktop() async {
    StubProtocol.handler = { _ in (403, Data("blocked".utf8)) }
    var reg = ToolRegistry()
    reg.register(ToolRegistry.webFetchTool(fetcher: stubbedFetcher()) { url in
        WebPage(title: "桌面代抓正文", text: "由桌面端通过代理成功读取的页面内容。", url: url.absoluteString)
    })
    let receipt = await reg.execute(name: "web_fetch", argumentsJSON: #"{"url":"https://blocked.example.com/post"}"#)
    #expect(receipt.ok)
    #expect(receipt.output.contains("桌面代抓正文"))
    #expect(receipt.output.contains("由桌面端通过代理成功读取"))
}
}
