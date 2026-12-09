import ContextLayer
import Foundation
import ProviderKit
import Testing
import WorkStore
@testable import AgentCore

private final class SkillStubTransport: DesktopTransport, @unchecked Sendable {
    var routes: [(match: String, status: Int, body: String)] = []
    func send(_ request: URLRequest) async throws -> (Data, Int) {
        let path = request.url?.path ?? ""
        for route in routes where path.hasSuffix(route.match) {
            return (Data(route.body.utf8), route.status)
        }
        return (Data("{}".utf8), 404)
    }
}

private final class SkillMemoryLinkStore: DesktopLinkStore, @unchecked Sendable {
    private let lock = NSLock()
    private var cfg: DesktopLinkConfig?
    init(_ cfg: DesktopLinkConfig? = nil) { self.cfg = cfg }
    func load() -> DesktopLinkConfig? { lock.lock(); defer { lock.unlock() }; return cfg }
    func save(_ config: DesktopLinkConfig) -> Bool { lock.lock(); cfg = config; lock.unlock(); return true }
    func clear() -> Bool { lock.lock(); cfg = nil; lock.unlock(); return true }
}

@Suite("Skills storage, tools, and desktop sync")
struct SkillStoreTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("crab-skills-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Name validation and normalization match desktop SKILL.md rules")
    func nameValidationAndNormalization() {
        #expect(SkillStore.isValidName("weekly-report"))
        #expect(SkillStore.isValidName("python3-debugger"))
        #expect(!SkillStore.isValidName(""))
        #expect(!SkillStore.isValidName("-leading"))
        #expect(!SkillStore.isValidName("trailing-"))
        #expect(!SkillStore.isValidName("double--hyphen"))
        #expect(!SkillStore.isValidName("Upper"))
        #expect(!SkillStore.isValidName("../escape"))

        #expect(SkillStore.normalizeName("Weekly Report") == "weekly-report")
        #expect(SkillStore.normalizeName("  my_skill__v2  ") == "my-skill-v2")
        #expect(SkillStore.normalizeName("中文名称") == nil)
        #expect(SkillStore.normalizeName("../bad/path") == nil)
    }

    @Test("SKILL.md round-trip parses desktop format and preserves source")
    func parseAndFormatRoundTrip() throws {
        let desktopMD = """
        ---
        name: meeting-notes
        description: "Turn messy meeting transcripts into action items."
        extra_key: ignored
        ---

        # Meeting Notes
        1. Extract decisions.
        2. List owners and deadlines.
        """
        let parsed = try #require(SkillStore.parse(markdown: desktopMD))
        #expect(parsed.name == "meeting-notes")
        #expect(parsed.description == "Turn messy meeting transcripts into action items.")
        #expect(parsed.source == .local)
        #expect(parsed.content.contains("Extract decisions."))

        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SkillStore(root: dir)

        let saved = try store.save(
            name: "Weekly_Report",
            description: "生成精炼的周报总结",
            content: "## 步骤\n1. 先列本周完成\n2. 再列下周计划",
            source: .desktop
        )
        #expect(saved.name == "weekly-report")
        #expect(saved.source == .desktop)
        #expect(FileManager.default.fileExists(atPath: store.fileURL(for: "weekly-report").path))

        let reloaded = try #require(store.load(name: "weekly-report"))
        #expect(reloaded.name == "weekly-report")
        #expect(reloaded.description == "生成精炼的周报总结")
        #expect(reloaded.source == .desktop)
        #expect(reloaded.content.contains("先列本周完成"))

        let imported = try store.importMarkdown(desktopMD)
        #expect(imported.name == "meeting-notes")
        #expect(store.listAll().map(\.name) == ["meeting-notes", "weekly-report"])

        try store.delete(name: "meeting-notes")
        #expect(store.listAll().map(\.name) == ["weekly-report"])
    }

    @Test("skill (L1) reads instructions and create_skill (L2) writes after validation")
    func skillToolsReadAndCreate() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SkillStore(root: dir)
        let seed = try store.save(
            name: "email-polish",
            description: "润色商务邮件语气",
            content: "保持简洁礼貌，结论前置。"
        )

        var registry = ToolRegistry()
        registry.register(ToolRegistry.skillTool(skills: [seed], store: store))

        final class Flag: @unchecked Sendable { var called = false }
        let flag = Flag()
        registry.register(ToolRegistry.createSkillTool(store: store, onMutated: { flag.called = true }))

        #expect(!registry.requiresApproval(name: "skill"))
        #expect(registry.requiresApproval(name: "create_skill"))

        // Read existing skill
        let readReceipt = await registry.execute(name: "skill", argumentsJSON: #"{"name":"email-polish"}"#)
        #expect(readReceipt.ok)
        #expect(readReceipt.output.contains(#"<skill_content name="email-polish">"#))
        #expect(readReceipt.output.contains("保持简洁礼貌"))

        // Unknown skill fails cleanly
        let missing = await registry.execute(name: "skill", argumentsJSON: #"{"name":"nope"}"#)
        #expect(!missing.ok)
        #expect((missing.error ?? "").contains("email-polish"))

        // Create skill rejects invalid name during validation
        let badName = registry.validate(
            name: "create_skill",
            argumentsJSON: #"{"name":"../hack","description":"desc","content":"body"}"#
        )
        #expect(badName != nil)

        // Create skill writes SKILL.md and notifies observer
        let createReceipt = await registry.execute(
            name: "create_skill",
            argumentsJSON: #"{"name":"daily-digest","description":"整理每日要点","content":"按优先级列出三条重点。"}"#
        )
        #expect(createReceipt.ok)
        #expect(flag.called)
        let created = try #require(store.load(name: "daily-digest"))
        #expect(created.description == "整理每日要点")
        #expect(created.content == "按优先级列出三条重点。")
    }

    @Test("syncSkillsFromDesktop pulls desktop skills while preserving local overrides")
    @MainActor
    func syncSkillsFromDesktopPreservesLocal() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let transport = SkillStubTransport()
        transport.routes = [
            (
                match: "/api/settings/skills",
                status: 200,
                body: """
                [
                  {"name":"python-debugger","description":"Debug Python failures","location":"/skills/python-debugger","auxiliary_files":[]},
                  {"name":"weekly-report","description":"Desktop weekly report","location":"/skills/weekly-report","auxiliary_files":[]}
                ]
                """
            ),
            (
                match: "/api/settings/skills/python-debugger",
                status: 200,
                body: """
                {"name":"python-debugger","description":"Debug Python failures","content":"Inspect tracebacks first.","location":"/skills/python-debugger","auxiliary_files":[]}
                """
            ),
            (
                match: "/api/settings/skills/weekly-report",
                status: 200,
                body: """
                {"name":"weekly-report","description":"Desktop weekly report","content":"Desktop version","location":"/skills/weekly-report","auxiliary_files":[]}
                """
            ),
        ]

        let cfg = DesktopLinkConfig(
            serverURL: URL(string: "https://mac.example.ts.net")!,
            token: "tok",
            deviceID: 1,
            deviceName: "测试 iPhone",
            defaultWorkspace: "/Users/me/proj"
        )
        let link = DesktopLink(transport: transport, store: SkillMemoryLinkStore(cfg), deviceName: "测试 iPhone")
        let catalog = try JSONDecoder().decode(ProviderCatalog.self, from: Data(#"{"version":1,"providers":[]}"#.utf8))
        let providers = ProviderStore(directory: dir, keychain: KeychainCredentials(service: "test.\(UUID().uuidString)"))
        let model = AppModel(
            work: InMemoryWorkStore(),
            providers: providers,
            catalog: catalog,
            container: AppContainer(root: dir),
            desktop: link
        )

        // Pre-seed a local override for weekly-report
        _ = try model.saveSkill(
            name: "weekly-report",
            description: "我的本机周报模板",
            content: "本机自定义内容",
            source: .local
        )

        let report = try await model.syncSkillsFromDesktop(from: link)
        #expect(report.synced == 1)
        #expect(report.skippedLocal == 1)
        #expect(report.names == ["python-debugger"])

        #expect(model.skills.count == 2)
        let localWeekly = try #require(model.skillStore.load(name: "weekly-report"))
        #expect(localWeekly.source == .local)
        #expect(localWeekly.content == "本机自定义内容")

        let syncedPy = try #require(model.skillStore.load(name: "python-debugger"))
        #expect(syncedPy.source == .desktop)
        #expect(syncedPy.content == "Inspect tracebacks first.")
    }

    @Test("Skill enable/disable persists across reloads, filters listEnabled, and cleans up on delete")
    func skillEnableDisableLifecycle() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SkillStore(root: dir)

        _ = try store.save(name: "alpha", description: "A", content: "Body A")
        _ = try store.save(name: "beta", description: "B", content: "Body B")

        #expect(store.isEnabled(name: "alpha"))
        #expect(store.listEnabled().map(\.name) == ["alpha", "beta"])

        try store.setEnabled(false, name: "alpha")
        #expect(!store.isEnabled(name: "alpha"))
        #expect(store.disabledSkillNames() == ["alpha"])
        #expect(store.listAll().map(\.name) == ["alpha", "beta"])
        #expect(store.listEnabled().map(\.name) == ["beta"])

        // Deleting a disabled skill cleans up its disabled entry
        try store.delete(name: "alpha")
        #expect(store.disabledSkillNames().isEmpty)
        #expect(store.isEnabled(name: "alpha"))
    }

    @Test("Selective sync syncs only requested skills and supports single-skill overwrite")
    @MainActor
    func selectiveAndSingleSkillSync() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let transport = SkillStubTransport()
        transport.routes = [
            (
                match: "/api/settings/skills",
                status: 200,
                body: """
                [
                  {"name":"skill-a","description":"A","location":"/skills/skill-a","auxiliary_files":[]},
                  {"name":"skill-b","description":"B","location":"/skills/skill-b","auxiliary_files":[]}
                ]
                """
            ),
            (
                match: "/api/settings/skills/skill-a",
                status: 200,
                body: """
                {"name":"skill-a","description":"A desktop","content":"Desktop A","location":"/skills/skill-a","auxiliary_files":[]}
                """
            ),
            (
                match: "/api/settings/skills/skill-b",
                status: 200,
                body: """
                {"name":"skill-b","description":"B desktop","content":"Desktop B","location":"/skills/skill-b","auxiliary_files":[]}
                """
            ),
        ]

        let cfg = DesktopLinkConfig(
            serverURL: URL(string: "https://mac.example.ts.net")!,
            token: "tok",
            deviceID: 1,
            deviceName: "测试 iPhone",
            defaultWorkspace: "/Users/me/proj"
        )
        let link = DesktopLink(transport: transport, store: SkillMemoryLinkStore(cfg), deviceName: "测试 iPhone")
        let catalog = try JSONDecoder().decode(ProviderCatalog.self, from: Data(#"{"version":1,"providers":[]}"#.utf8))
        let providers = ProviderStore(directory: dir, keychain: KeychainCredentials(service: "test.\(UUID().uuidString)"))
        let model = AppModel(
            work: InMemoryWorkStore(),
            providers: providers,
            catalog: catalog,
            container: AppContainer(root: dir),
            desktop: link
        )

        // Sync only skill-a
        let partial = try await model.syncSkillsFromDesktop(from: link, overwriteLocal: false, names: ["skill-a"])
        #expect(partial.synced == 1)
        #expect(partial.names == ["skill-a"])
        #expect(model.skills.map(\.name) == ["skill-a"])

        // Disable skill-a, edit locally, then overwrite via single-skill resync:
        // disabled state must survive re-sync!
        try model.setSkillEnabled(false, name: "skill-a")
        _ = try model.saveSkill(name: "skill-a", description: "Local A", content: "Local edit", source: .local)
        let restored = try await model.syncSingleSkillFromDesktop(name: "skill-a", overwriteLocal: true, from: link)
        #expect(restored.synced == 1)
        let loaded = try #require(model.skillStore.load(name: "skill-a"))
        #expect(loaded.source == .desktop)
        #expect(loaded.content == "Desktop A")
        #expect(!model.isSkillEnabled("skill-a"))
    }
}
