import Foundation
import Testing

@testable import AgentCore

// ---------------------------------------------------------------------------
// Skill packages: tar extraction, path safety, entry point discovery
// ---------------------------------------------------------------------------

/// Builds the uncompressed USTAR archive the desktop endpoint serves.
private func makeTar(_ files: [(name: String, content: String)]) -> Data {
    var data = Data()
    for file in files {
        let nameBytes = Array(file.name.utf8)
        precondition(nameBytes.count <= 100)
        var header = Data(count: 512)
        header.replaceSubrange(0..<nameBytes.count, with: nameBytes)
        let content = Data(file.content.utf8)
        // Octal size, zero-padded on the LEFT (tar pads on the left).
        let octal = String(content.count, radix: 8)
        let size = String(repeating: "0", count: max(0, 11 - octal.count)) + octal + "\0"
        header.replaceSubrange(124..<124 + size.utf8.count, with: Array(size.utf8))
        header[156] = 0x30  // regular file
        data.append(header)
        data.append(content)
        let padding = (512 - content.count % 512) % 512
        data.append(Data(count: padding))
    }
    data.append(Data(count: 1024))
    return data
}

private func temporaryRoot() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("skill-pkg-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Test func installExtractsScriptsAndReferences() throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = SkillPackageStore(root: root)
    let archive = makeTar([
        ("SKILL.md", "---\nname: demo\ndescription: d\n---\nbody"),
        ("scripts/run.py", "print('hi')"),
        ("references/notes.md", "ref"),
    ])
    try store.install(skill: "demo", archive: archive)
    #expect(store.isInstalled(skill: "demo"))
    let script = try #require(store.scriptURL(skill: "demo", relativePath: "scripts/run.py"))
    #expect(try String(contentsOf: script, encoding: .utf8) == "print('hi')")
}

@Test func installPreservesLocalCredentialsAcrossResyncAndAcceptsSyncedConfig() throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = SkillPackageStore(root: root)
    let config = store.directory(for: "demo").appendingPathComponent("api_config.json")
    try FileManager.default.createDirectory(at: store.directory(for: "demo"), withIntermediateDirectories: true)
    try Data(#"{"hecomapiKey":"phone-secret"}"#.utf8).write(to: config)

    // Archive without api_config.json preserves the local copy.
    try store.install(skill: "demo", archive: makeTar([("SKILL.md", "---\nname: demo\ndescription: d\n---\nbody")]))
    let preserved = try #require(try? Data(contentsOf: config))
    #expect(String(decoding: preserved, as: UTF8.self).contains("phone-secret"))

    // Archive with api_config.json updates to the synced copy from Mac.
    try store.install(skill: "demo", archive: makeTar([
        ("SKILL.md", "---\nname: demo\ndescription: d\n---\nbody"),
        ("api_config.json", #"{"hecomapiKey":"mac-secret"}"#),
    ]))
    let updated = try #require(try? Data(contentsOf: config))
    #expect(String(decoding: updated, as: UTF8.self).contains("mac-secret"))
}

@Test func installRejectsTraversalBeforeWritingAnything() throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = SkillPackageStore(root: root)
    let outside = root.deletingLastPathComponent().appendingPathComponent("escaped-\(UUID().uuidString).txt")
    let archive = makeTar([
        ("../\(outside.lastPathComponent)", "pwned"),
        ("SKILL.md", "---\nname: demo\ndescription: d\n---\nbody"),
    ])
    #expect(throws: SkillPackageStore.Failure.unsafePath) {
        try store.install(skill: "demo", archive: archive)
    }
    #expect(!FileManager.default.fileExists(atPath: outside.path))
    #expect(!store.isInstalled(skill: "demo"))
}

@Test func installRequiresSkillMarkdown() throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = SkillPackageStore(root: root)
    #expect(throws: SkillPackageStore.Failure.invalidArchive) {
        try store.install(skill: "demo", archive: makeTar([("scripts/run.py", "print(1)")]))
    }
}

@Test func safePathRejectsAbsoluteParentAndBackslash() {
    #expect(SkillPackageStore.isSafeRelativePath("scripts/run.py"))
    #expect(SkillPackageStore.isSafeRelativePath("a/b/c.txt"))
    #expect(!SkillPackageStore.isSafeRelativePath("/etc/passwd"))
    #expect(!SkillPackageStore.isSafeRelativePath("scripts/../secret.py"))
    #expect(!SkillPackageStore.isSafeRelativePath("a\\b"))
    #expect(!SkillPackageStore.isSafeRelativePath(""))
}

@Test func entryPointsSkipHelpersAndPickUpArgumentHints() throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = SkillPackageStore(root: root)
    try FileManager.default.createDirectory(
        at: store.directory(for: "demo").appendingPathComponent("scripts"), withIntermediateDirectories: true
    )
    let scripts = store.directory(for: "demo").appendingPathComponent("scripts")
    try Data("""
    import argparse
    parser = argparse.ArgumentParser(description="获取数据模型")
    parser.add_argument("--tenant", "-t")
    if __name__ == "__main__":
        main()
    """.utf8).write(to: scripts.appendingPathComponent("information_get.py"))
    try Data("HELPER = 1\n".utf8).write(to: scripts.appendingPathComponent("call_api.py"))
    try Data("import sys\nif __name__ == \"__main__\":\n    sys.exit(1)\n".utf8)
        .write(to: scripts.appendingPathComponent("calculator.py"))

    let entries = store.entryPoints(skill: "demo")
    #expect(entries.map(\.relativePath) == ["scripts/calculator.py", "scripts/information_get.py"])
    let info = try #require(entries.first { $0.relativePath == "scripts/information_get.py" })
    // No module docstring, so the summary falls back to the file name; the
    // argparse description is not a docstring.
    #expect(info.summary == "information_get")
    #expect(info.arguments == "--tenant")
}

// ---------------------------------------------------------------------------
// run_skill_script tool
// ---------------------------------------------------------------------------

private final class FakeRunner: ScriptRunner, @unchecked Sendable {
    struct Call: Equatable { let path: String; let arguments: [String]; let cwd: String }
    private(set) var calls: [Call] = []
    var result = ScriptRunResult(exitCode: 0, stdout: "ok", stderr: "")
    var error: Error?

    func run(
        scriptPath: String, arguments: [String], workingDirectory: String,
        environment: [String: String], timeout: TimeInterval
    ) async throws -> ScriptRunResult {
        calls.append(Call(path: scriptPath, arguments: arguments, cwd: workingDirectory))
        if let error { throw error }
        return result
    }
}

private func installedStore() throws -> (SkillPackageStore, URL) {
    let root = temporaryRoot()
    let store = SkillPackageStore(root: root)
    try store.install(skill: "demo", archive: makeTar([
        ("SKILL.md", "---\nname: demo\ndescription: d\n---\nbody"),
        ("scripts/calc.py", "import sys\nif __name__ == \"__main__\":\n    print('done')"),
    ]))
    return (store, root)
}

@Test func runToolRequiresApprovalAndListsOnlyRealEntryPoints() throws {
    let (store, root) = try installedStore()
    defer { try? FileManager.default.removeItem(at: root) }
    let runner = FakeRunner()
    let tool = ToolRegistry.runSkillScriptTool(packages: store, runner: runner)
    #expect(tool.requiresApproval)
    #expect(tool.description.contains("demo:scripts/calc.py"))
}

@Test func runToolPassesArgumentsAndCwdToRunner() async throws {
    let (store, root) = try installedStore()
    defer { try? FileManager.default.removeItem(at: root) }
    let runner = FakeRunner()
    let tool = ToolRegistry.runSkillScriptTool(packages: store, runner: runner)
    let receipt = await tool.handler([
        "script": .string("demo:scripts/calc.py"),
        "arguments": .array([.string("[[\"a\", \"1 + 2\"]]"), .string("--tenant")]),
    ])
    #expect(receipt.ok)
    #expect(receipt.output == "ok")
    #expect(runner.calls == [
        FakeRunner.Call(path: store.scriptURL(skill: "demo", relativePath: "scripts/calc.py")!.path,
                        arguments: ["[[\"a\", \"1 + 2\"]]", "--tenant"],
                        cwd: store.directory(for: "demo").path),
    ])
}

@Test func runToolRefusesUnknownOrUnlistedScript() async throws {
    let (store, root) = try installedStore()
    defer { try? FileManager.default.removeItem(at: root) }
    let runner = FakeRunner()
    let tool = ToolRegistry.runSkillScriptTool(packages: store, runner: runner)
    for bad in ["demo:scripts/other.py", "/etc/passwd", "../../x.py", ""] {
        let receipt = await tool.handler(["script": .string(bad)])
        #expect(!receipt.ok, "should refuse \(bad)")
    }
    #expect(runner.calls.isEmpty)
}

@Test func runToolSurfacesNonZeroExitAndStderr() async throws {
    let (store, root) = try installedStore()
    defer { try? FileManager.default.removeItem(at: root) }
    let runner = FakeRunner()
    runner.result = ScriptRunResult(exitCode: 2, stdout: "partial", stderr: "boom")
    let receipt = await ToolRegistry.runSkillScriptTool(packages: store, runner: runner)
        .handler(["script": .string("demo:scripts/calc.py")])
    #expect(!receipt.ok)
    #expect(receipt.error == "脚本以状态 2 退出")
    #expect(receipt.output.contains("partial"))
    #expect(receipt.output.contains("boom"))
}

@Test func runToolReportsRunnerErrorsAndAbsentRuntime() async throws {
    let (store, root) = try installedStore()
    defer { try? FileManager.default.removeItem(at: root) }
    let runner = FakeRunner()
    runner.error = ScriptRunnerError.timedOut(120)
    let timedOut = await ToolRegistry.runSkillScriptTool(packages: store, runner: runner)
        .handler(["script": .string("demo:scripts/calc.py")])
    #expect(!timedOut.ok)
    #expect(timedOut.error == "脚本运行超过 120 秒，已停止")

    let none = await ToolRegistry.runSkillScriptTool(packages: store, runner: nil)
        .handler(["script": .string("demo:scripts/calc.py")])
    #expect(!none.ok)
    #expect(none.error == "此构建未包含脚本运行时")
}

@Test func trimScriptOutputKeepsTailAndAnnouncesDrop() {
    let long = String(repeating: "x", count: 20_000) + "RESULT"
    let trimmed = ToolRegistry.trimScriptOutput(long, label: "输出")
    #expect(trimmed.hasSuffix("RESULT"))
    #expect(trimmed.hasPrefix("（输出过长，省略前"))
    #expect(ToolRegistry.trimScriptOutput("  short  ", label: "输出") == "short")
}

@Test func installRejectsUnsafeSkillNameAndSupportsSingleQuotedEntryPoint() throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = SkillPackageStore(root: root)
    let archive = makeTar([
        ("./SKILL.md", "---\nname: demo\ndescription: d\n---\nbody"),
        ("./scripts/single.py", "'''Single-quoted summary'''\nimport argparse\np = argparse.ArgumentParser()\np.add_argument('--limit')\nif __name__ == '__main__':\n    pass\n"),
    ])
    #expect(throws: SkillPackageStore.Failure.unsafePath) {
        try store.install(skill: "../escape", archive: archive)
    }
    try store.install(skill: "demo", archive: archive)
    let entries = store.entryPoints(skill: "demo")
    #expect(entries.count == 1)
    #expect(entries[0].summary == "Single-quoted summary")
    #expect(entries[0].arguments == "--limit")
}

@Test func argumentHintHandlesMultiLineAddArgumentAndIgnoresHelpOrComments() throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = SkillPackageStore(root: root)
    try store.install(skill: "analytics", archive: makeTar([
        ("SKILL.md", "---\nname: analytics\ndescription: d\n---\nbody"),
        ("scripts/information_get.py", """
        \"\"\"获取数据模型\"\"\"
        import argparse

        def main():
            parser = argparse.ArgumentParser(description="获取数据模型")
            # parser.add_argument("--obsolete")
            parser.add_argument(
                "dsl_json", nargs="?", default=None,
                help="DSL JSON 字符串（不要传 --from-help）",
            )
            parser.add_argument(
                "-t",
                # enterprise id
                "--tenant",
                help=\"\"\"企业 ID，例如 --triple-ignored (默认企业)\"\"\",
            )
            parser.add_argument(
                "--list-tenants", "-l",
                action="store_true",
                help="列出所有可用的企业配置",
            )
            parser.parse_args()

        if __name__ == "__main__":
            main()
        """),
    ]))

    let entries = store.entryPoints(skill: "analytics")
    #expect(entries.count == 1)
    #expect(entries[0].arguments == "--tenant --list-tenants")

    let tool = ToolRegistry.runSkillScriptTool(packages: store, runner: FakeRunner())
    #expect(tool.description.contains("analytics:scripts/information_get.py：获取数据模型  参数：--tenant --list-tenants"))
    #expect(tool.description.contains("不要自行猜测未列出的标志"))
}

@Test func listAuxiliaryFilesClassifiesSensitiveAndReadsText() throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = SkillPackageStore(root: root)
    try store.install(skill: "biz", archive: makeTar([
        ("SKILL.md", "---\nname: biz\ndescription: d\n---\nbody"),
        ("scripts/query.py", "if __name__ == '__main__':\n    print('hi')\n"),
        ("references/schema.md", "# Schema\n"),
        ("api_config.json", "{\"token\":\"secret\"}"),
        (".env", "API_KEY=123"),
    ]))

    let files = store.listAuxiliaryFiles(skill: "biz")
    #expect(files.map(\.relativePath) == [".env", "api_config.json", "references/schema.md", "scripts/query.py"])
    let envFile = try #require(files.first { $0.relativePath == ".env" })
    let cfgFile = try #require(files.first { $0.relativePath == "api_config.json" })
    let refFile = try #require(files.first { $0.relativePath == "references/schema.md" })
    #expect(envFile.isSensitive)
    #expect(cfgFile.isSensitive)
    #expect(!refFile.isSensitive)
    #expect(refFile.kind == .reference)
    #expect(store.readTextFile(skill: "biz", relativePath: "references/schema.md") == "# Schema\n")
}

@Test func parseCommandArgumentsRespectsQuotesAndEscapes() {
    #expect(SkillPackageStore.parseCommandArguments("") == [])
    #expect(SkillPackageStore.parseCommandArguments("--month 2026-12 --limit 10") == ["--month", "2026-12", "--limit", "10"])
    #expect(SkillPackageStore.parseCommandArguments("--title \"hello world\" --tag 'a b'") == ["--title", "hello world", "--tag", "a b"])
    #expect(SkillPackageStore.parseCommandArguments("--expr a\\ b") == ["--expr", "a b"])
}

@Test func runToolRespectsAllowedSkillsFilter() async throws {
    let (store, root) = try installedStore()
    defer { try? FileManager.default.removeItem(at: root) }
    let runner = FakeRunner()
    let tool = ToolRegistry.runSkillScriptTool(packages: store, runner: runner, allowedSkills: ["other-skill"])
    #expect(!tool.description.contains("demo:scripts/calc.py"))
    let receipt = await tool.handler(["script": .string("demo:scripts/calc.py")])
    #expect(!receipt.ok)
    #expect(runner.calls.isEmpty)
}
