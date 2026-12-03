import Foundation
import Testing

@testable import ContextLayer

@Test("validation: empty, too long, control chars, episode not authorable")
func validation() {
    #expect(ProfileEditor.validate(.init(layer: .profile, content: "   ")) == .empty)
    #expect(ProfileEditor.validate(.init(layer: .profile, content: String(repeating: "长", count: 121))) == .tooLong(120))
    #expect(ProfileEditor.validate(.init(layer: .profile, content: "a\u{0}b")) == .controlCharacters)
    #expect(ProfileEditor.validate(.init(layer: .episode, content: "x")) == .layerNotAllowed(.episode))
    #expect(ProfileEditor.validate(.init(layer: .state, content: "周五下午接孩子")) == nil)
}

@Test("user-authored facts are asserted, never pending, pinned as first profile, and dedupe by key")
func authoring() {
    let m1 = ProfileEditor.memory(from: .init(layer: .profile, content: "我是做前端开发的"), existing: [])
    guard case .inserted(let first) = m1 else { Issue.record("expected insert"); return }
    #expect(first.confidence == .asserted)
    #expect(first.source == .userEdit)
    #expect(first.pinned == true, "first profile entry becomes resident")
    #expect(first.allowsModelSend == true)
    let m2 = ProfileEditor.memory(from: .init(layer: .profile, content: "我用 Mac"), existing: [first])
    guard case .inserted(let second) = m2 else { Issue.record("expected insert"); return }
    #expect(second.pinned == false, "only one pinned profile at a time from the editor")
    // Same fact re-typed with different punctuation supersedes, not duplicates.
    let m3 = ProfileEditor.memory(from: .init(layer: .profile, content: "我是做前端开发的。"), existing: [first, second])
    guard case .superseded(let old, let new) = m3 else { Issue.record("expected supersede, got \(m3)"); return }
    #expect(old.id == first.id && old.archived)
    #expect(new.content == "我是做前端开发的。")
    #expect(new.revision == 2)
}

@Test("sensitive facts the user writes are stored but stay local until they opt in")
func sensitiveStaysLocal() {
    let outcome = ProfileEditor.memory(from: .init(layer: .profile, content: "我的银行卡密码是 123456"), existing: [])
    guard case .inserted(let m) = outcome else { Issue.record("user-authored sensitive content must not be rejected"); return }
    #expect(m.allowsModelSend == false)
}

@Test("editing content bumps revision and re-gates sensitive text")
func editing() async {
    let store = MemoryStore()
    let m = ProfileEditor.memory(from: .init(layer: .preference, content: "喜欢简短回复"), existing: [])
    guard case .inserted(let mem) = m else { Issue.record(); return }
    #expect(await store.apply(.inserted(mem)))
    #expect(await store.edit(id: mem.id, content: "喜欢简短回复，中文"))
    let edited = await store.all().first
    #expect(edited?.content == "喜欢简短回复，中文")
    #expect(edited?.revision == 2)
    #expect(edited?.allowsModelSend == true)
    #expect(await store.edit(id: mem.id, content: "密码是 42"))
    let sensitive = await store.all().first
    #expect(sensitive?.allowsModelSend == false, "editing in a sensitive fact turns sending off")
    let blank = await store.edit(id: mem.id, content: "   ")
    #expect(!blank, "blank edit refused")
    let unknown = await store.edit(id: UUID(), content: "x")
    #expect(!unknown, "unknown id refused")
}
