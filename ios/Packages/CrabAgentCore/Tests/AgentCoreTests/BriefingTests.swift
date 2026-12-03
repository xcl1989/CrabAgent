import Foundation
import Testing

@testable import AgentCore
import ContextLayer
import ProviderKit

private final class RecordingText: TextCompletionTransport, @unchecked Sendable {
    let reply: String
    private(set) var requests: [TextCompletionRequest] = []
    init(_ reply: String) { self.reply = reply }
    func complete(_ request: TextCompletionRequest) async throws -> String { requests.append(request); return reply }
}

private func local(hasDetail: Bool = true, followUps: [Briefing.FollowUpRef] = [.init(conversationID: "conv-1", title: "回合同付款条款")]) -> Briefing.LocalBrief {
    .init(item: .init(title: "10 点见张总", start: Date(timeIntervalSince1970: 1_800_000_000), end: Date(timeIntervalSince1970: 1_800_003_600),
                     location: "3 楼会议室", kind: .event, hasDetail: hasDetail),
          relatedFollowUps: followUps, whenLine: "10:00–11:00", whereLine: "3 楼会议室")
}

@Test("prompt carries only the current item, follow-up titles and sendable confirmed memories")
func promptPrivacy() {
    let secret = Memory(layer: .profile, key: "bank", content: "银行卡密码 123456", source: .userEdit, sourceRef: "x")
    let pending = Memory(layer: .preference, key: "tone", content: "喜欢简短", confidence: .pending, source: .conversation, sourceRef: "c#1")
    let blocked = Memory(layer: .preference, key: "lang", content: "喜欢中文", source: .userEdit, sourceRef: "x", allowsModelSend: false)
    let archived = Memory(layer: .episode, key: "old", content: "ARCHIVED_FACT", source: .userEdit, sourceRef: "x", allowsModelSend: true)
    let ok = Memory(layer: .preference, key: "prep", content: "开会前喜欢先看上次结论", source: .userEdit, sourceRef: "x", pinned: true)
    var archivedM = archived; archivedM.archived = true
    let prompt = Briefing.userPrompt(local: local(), memories: [secret, pending, blocked, archivedM, ok], now: Date(timeIntervalSince1970: 1_799_900_000))
    #expect(prompt.contains("事项：10 点见张总"))
    #expect(prompt.contains("地点：3 楼会议室"))
    #expect(prompt.contains("相关的跟进事项：\n- 回合同付款条款（conversationID: conv-1）"))
    #expect(prompt.contains("开会前喜欢先看上次结论"))
    #expect(!prompt.contains("银行卡密码"), "sensitive content never leaves")
    #expect(!prompt.contains("喜欢简短"), "pending never leaves")
    #expect(!prompt.contains("喜欢中文"), "allowsModelSend=false never leaves")
    #expect(!prompt.contains("ARCHIVED_FACT"), "archived never leaves")
}

@Test("parser accepts the wrapped object, a bare array, and drops malformed entries")
func parsing() {
    let wrapped = """
    ```json
    {"suggestions":[
      {"text":"先翻一下上次关于付款条款的结论","action":{"type":"open_conversation","value":"conv-1"}},
      {"text":"提前 15 分钟出发","action":{"type":"create_reminder","value":"2090-04-18T09:45:00+08:00"}},
      {"text":"把结论发我一下","action":{"type":"draft","value":"帮我整理上次付款条款的结论"}},
      {"text":"","action":{"type":"none","value":""}},
      {"text":"bad reminder","action":{"type":"create_reminder","value":"not-a-date"}},
      {"text":"unknown action","action":{"type":"teleport","value":"x"}}
    ]}
    ```
    """
    let out = Briefing.parse(wrapped)
    #expect(out.count == 5)
    #expect(out[0].action == .openConversation("conv-1"))
    if case .createReminder(_, let due)? = out[1].action { #expect(due == ReminderDraft.parse(title: "x", due: "2090-04-18T09:45:00+08:00")?.due) } else { Issue.record("expected reminder") }
    #expect(out[2].action == .draft("帮我整理上次付款条款的结论"))
    #expect(out[3].action == nil, "invalid date degrades to a plain suggestion")
    #expect(out[4].action == nil, "unknown action type degrades")
    let bare = Briefing.parse("[{\"text\":\"A\"},{\"text\":\"B\"}]")
    #expect(bare.map(\.text) == ["A", "B"])
    #expect(Briefing.parse("not json").isEmpty)
}

@Test("service: basic calendar mode never calls the model; no provider is distinct from failure")
func serviceOutcomes() async {
    let transport = RecordingText("{\"suggestions\":[{\"text\":\"x\",\"action\":{\"type\":\"none\",\"value\":\"\"}}]}")
    let svc = BriefingService(transport: transport)
    let basic = await svc.generate(local: local(hasDetail: false), memories: [])
    #expect(basic == .noProvider)
    #expect(transport.requests.isEmpty, "basic mode must not send anything")
    let none = await BriefingService(transport: nil).generate(local: local(), memories: [])
    #expect(none == .noProvider)
    let failing = await BriefingService(transport: FailingText()).generate(local: local(), memories: [])
    if case .failed = failing {} else { Issue.record("expected failure") }
    let ok = await svc.generate(local: local(), memories: [])
    guard case .suggestions(let list) = ok else { Issue.record("expected suggestions"); return }
    #expect(list.map(\.text) == ["x"], "one suggestion parsed")
}

private struct FailingText: TextCompletionTransport {
    struct Boom: Error {}
    func complete(_ request: TextCompletionRequest) async throws -> String { throw Boom() }
}
