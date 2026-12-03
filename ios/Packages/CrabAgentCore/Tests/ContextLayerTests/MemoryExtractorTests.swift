import Foundation
import Testing

@testable import ContextLayer

private func user(_ text: String, _ ref: String = "c1#1") -> MemoryExtractor.ExtractionMessage {
    .user(text, sourceRef: ref)
}

@Test("explicit '记住…' is extracted as asserted with the remainder as content")
func explicitRemember() {
    let out = MemoryExtractor.extract(from: [user("请记住我下周三要去体检", "c1#3")])
    #expect(out.count == 1)
    #expect(out.first?.confidence == .asserted)
    #expect(out.first?.content == "我下周三要去体检")
    #expect(out.first?.layer == .state, "carries a time expression → state")
    #expect(out.first?.sourceRef == "c1#3")
    #expect(out.first?.origin == "rule.explicit")

    // Every documented phrasing is recognised; nothing is missed.
    for phrase in ["请记住X是我同事", "以后记住我喜欢喝美式", "你要记住我住在杭州", "记住：我对花生过敏", "记住我养了一只猫"] {
        let r = MemoryExtractor.extract(from: [user(phrase)])
        #expect(r.count == 1, "missed explicit instruction: \(phrase)")
        #expect(r.first?.confidence == .asserted)
    }
}

@Test("'记住' followed by nothing meaningful is not a memory")
func explicitNeedsContent() {
    #expect(MemoryExtractor.extract(from: [user("记住")]).isEmpty)
    #expect(MemoryExtractor.extract(from: [user("记住：")]).isEmpty)
    #expect(MemoryExtractor.extract(from: [user("请记住。")]).isEmpty)
    // A single trailing particle is not a fact.
    #expect(MemoryExtractor.extract(from: [user("记住啦")]).isEmpty)
}

@Test("self-statements become pending; time-bound ones are state, likes/dislikes are preference")
func selfStatements() {
    let out = MemoryExtractor.extract(from: [user("我是做前端的，在 Acme 工作。", "c1#2")])
    #expect(out.count >= 1)
    #expect(out.allSatisfy { $0.confidence == .pending }, "rules never assert")
    let profile = out.first { $0.layer == .profile }
    #expect(profile?.content == "我是做前端的，在 Acme 工作。", "the whole sentence is the content")
    #expect(profile?.key == "我是", "key comes from the first clause")

    let state = MemoryExtractor.extract(from: [user("我这周要把发票整理完")])
    #expect(state.first?.layer == .state)

    let pref = MemoryExtractor.extract(from: [user("我喜欢回复简短一点")])
    #expect(pref.first?.layer == .preference)
    let dislike = MemoryExtractor.extract(from: [user("我不太喜欢长篇大论")])
    #expect(dislike.first?.layer == .preference)
}

@Test("chit-chat, questions, assistant text and pasted content are not memories")
func noFalsePositives() {
    let out = MemoryExtractor.extract(from: [
        .init(role: "assistant", content: "记住我是你的助手", sourceRef: "c1#1"),
        user("这张发票多少钱？"),
        user("我是不是应该明天去？"),
        user("你好"),
        user("谢谢"),
        user("我是" + String(repeating: "很长的粘贴内容", count: 40)),
    ])
    #expect(out.isEmpty, "got \(out.map(\.content))")
}

@Test("max candidates per message and dedupe across repeated statements")
func limitsAndDedupe() {
    var options = MemoryExtractor.Options()
    options.maxCandidatesPerMessage = 2
    let out = MemoryExtractor.extract(from: [user("我是做前端的。我是养猫的。我是住杭州的。我是爱跑步的。")], options: options)
    #expect(out.count == 2)

    let repeated = MemoryExtractor.extract(from: [user("我在杭州工作。我在杭州工作。")])
    #expect(repeated.count == 1)
}

@Test("keys collide for the same fact and differ for unrelated facts")
func keys() {
    let a = MemoryExtractor.extract(from: [user("我在 Acme 做前端")]).first
    let b = MemoryExtractor.extract(from: [user("我在 Acme 做后端")]).first
    #expect(a?.key == b?.key, "same subject → same key so one supersedes the other")
    let c = MemoryExtractor.extract(from: [user("我喜欢喝美式")]).first
    #expect(c?.key != a?.key)
}

@Test("parser accepts bare arrays, fenced JSON, wrapped objects and tolerates prose")
func parserLeniency() {
    let bare = """
    [{"layer":"profile","key":"角色","content":"是前端负责人","confidence":"pending"}]
    """
    #expect(MemoryExtractionParser.parse(bare).count == 1)

    let fenced = """
    ```json
    [{"layer":"preference","key":"语气","content":"喜欢简短回复"}]
    ```
    """
    #expect(MemoryExtractionParser.parse(fenced).count == 1)

    let wrapped = """
    {"items":[{"layer":"state","key":"本周","content":"本周要交周报"}]}
    """
    #expect(MemoryExtractionParser.parse(wrapped).count == 1)

    let prose = """
    根据对话，我认为值得记住的有：
    [{"layer":"episode","key":"会议","content":"和张总讨论了预算"}]
    以上供参考。
    """
    #expect(MemoryExtractionParser.parse(prose).count == 1)

    #expect(MemoryExtractionParser.parse("[]").isEmpty)
    #expect(MemoryExtractionParser.parse("没有值得记的").isEmpty)
    #expect(MemoryExtractionParser.parse("").isEmpty)
}

@Test("model items become pending candidates; unknown layer or empty content is dropped")
func modelCandidates() {
    let items = [
        ModelMemoryItem(layer: "profile", key: "角色", content: "是后端工程师"),
        ModelMemoryItem(layer: "nonsense", key: "x", content: "drop me"),
        ModelMemoryItem(layer: "state", key: "", content: "   "),
        ModelMemoryItem(layer: "preference", key: "", content: "喜欢用列表"),
    ]
    let out = MemoryExtractionParser.candidates(from: items, sourceRef: "c1#5")
    #expect(out.count == 2)
    #expect(out.allSatisfy { $0.confidence == .pending && $0.origin == "model" })
    #expect(out.last?.key.isEmpty == false, "empty key falls back to a derived one")
}
