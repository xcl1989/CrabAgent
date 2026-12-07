import Foundation
import Testing

@testable import AgentCore
@testable import CrabAgent

// Runs the real embedded interpreter inside the app process. Serialized because
// iOS hosts a single CPython interpreter per process and concurrent calls are
// intentionally rejected with `.busy`. Tests skip cleanly when no runtime is
// bundled.
@Suite(.serialized)
struct PythonScriptRunnerTests {
    private func makeRunner() -> (any ScriptRunner)? {
        guard let home = Bundle.main.url(forResource: "python", withExtension: nil),
              let packages = Bundle.main.url(forResource: "app_packages", withExtension: nil) else {
            return nil
        }
        return PythonScriptRunner(pythonHome: home, appPath: packages)
    }

    private func temporarySkill() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("python-skill-\(UUID().uuidString)")
        let scripts = root.appendingPathComponent("scripts", isDirectory: true)
        try FileManager.default.createDirectory(at: scripts, withIntermediateDirectories: true)
        try Data("---\nname: probe\ndescription: d\n---\nbody".utf8)
            .write(to: root.appendingPathComponent("SKILL.md"))
        return root
    }

    @Test func interpreterRunsScriptAndReturnsStdout() async throws {
        guard let runner = makeRunner() else { return }
        let root = try temporarySkill()
        defer { try? FileManager.default.removeItem(at: root) }
        let script = root.appendingPathComponent("scripts/echo.py")
        try Data("""
        import os, sys
        print("argv:", sys.argv[1:])
        print("cwd-ok:", __file__ in sys.argv[0])
        print("env:", os.environ.get("CRAB_TEST_VAR", ""))
        """.utf8).write(to: script)

        let result = try await runner.run(
            scriptPath: script.path, arguments: ["a b", "--flag"], workingDirectory: root.path,
            environment: ["CRAB_TEST_VAR": "hello"], timeout: 30
        )
        #expect(result.exitCode == 0, "exit=\(result.exitCode) stdout=\(result.stdout) stderr=\(result.stderr)")
        #expect(result.stdout.contains("argv: ['a b', '--flag']"), "stdout=\(result.stdout) stderr=\(result.stderr)")
        #expect(result.stdout.contains("cwd-ok: True"))
        #expect(result.stdout.contains("env: hello"))
    }

    @Test func interpreterIsolatesSiblingModulesAndEnvAcrossRuns() async throws {
        guard let runner = makeRunner() else { return }
        let rootA = try temporarySkill()
        let rootB = try temporarySkill()
        defer {
            try? FileManager.default.removeItem(at: rootA)
            try? FileManager.default.removeItem(at: rootB)
        }
        try Data("VALUE = 41\n".utf8)
            .write(to: rootA.appendingPathComponent("scripts/helper.py"))
        try Data("""
        import os, sys
        from pathlib import Path
        sys.path.insert(0, str(Path(__file__).parent))
        os.environ["LEAK_CHECK"] = "fromA"
        from helper import VALUE
        print(VALUE + 1)
        """.utf8).write(to: rootA.appendingPathComponent("scripts/main.py"))

        try Data("VALUE = 99\n".utf8)
            .write(to: rootB.appendingPathComponent("scripts/helper.py"))
        try Data("""
        import os, sys
        from pathlib import Path
        sys.path.insert(0, str(Path(__file__).parent))
        from helper import VALUE
        print(VALUE + 1, os.environ.get("LEAK_CHECK", "clean"))
        """.utf8).write(to: rootB.appendingPathComponent("scripts/main.py"))

        let resA = try await runner.run(
            scriptPath: rootA.appendingPathComponent("scripts/main.py").path,
            arguments: [], workingDirectory: rootA.path, environment: [:], timeout: 30
        )
        #expect(resA.exitCode == 0, "stderr: \(resA.stderr)")
        #expect(resA.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "42")

        // Second skill with a same-named `helper.py` must import its own module
        // and must not see environment mutations from the first run.
        let resB = try await runner.run(
            scriptPath: rootB.appendingPathComponent("scripts/main.py").path,
            arguments: [], workingDirectory: rootB.path, environment: [:], timeout: 30
        )
        #expect(resB.exitCode == 0, "stderr: \(resB.stderr)")
        #expect(resB.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "100 clean")
    }

    @Test func interpreterReportsNonZeroExitAndTraceback() async throws {
        guard let runner = makeRunner() else { return }
        let root = try temporarySkill()
        defer { try? FileManager.default.removeItem(at: root) }
        let script = root.appendingPathComponent("scripts/fail.py")
        try Data("import sys\nprint('before')\nsys.exit(3)\n".utf8).write(to: script)
        let result = try await runner.run(
            scriptPath: script.path, arguments: [], workingDirectory: root.path, environment: [:], timeout: 30
        )
        #expect(result.exitCode == 3)
        #expect(result.stdout.contains("before"))

        try Data("raise ValueError('boom')\n".utf8).write(to: script)
        let crashed = try await runner.run(
            scriptPath: script.path, arguments: [], workingDirectory: root.path, environment: [:], timeout: 30
        )
        #expect(crashed.exitCode == 1)
        #expect(crashed.stderr.contains("ValueError: boom"))
    }

    @Test func interpreterLoadsBundledDependencies() async throws {
        guard let runner = makeRunner() else { return }
        let root = try temporarySkill()
        defer { try? FileManager.default.removeItem(at: root) }
        let script = root.appendingPathComponent("scripts/deps.py")
        try Data("""
        import json, ssl, sys
        import requests, mcp
        from pydantic import BaseModel
        class Item(BaseModel):
            n: int
        print(sys.version.split()[0])
        print(requests.__version__, ssl.OPENSSL_VERSION.split()[1])
        print(Item(n=7).model_dump_json())
        """.utf8).write(to: script)
        let result = try await runner.run(
            scriptPath: script.path, arguments: [], workingDirectory: root.path, environment: [:], timeout: 60
        )
        #expect(result.exitCode == 0, "stderr: \(result.stderr)")
        #expect(result.stdout.contains("3.13"))
        #expect(result.stdout.contains("2.32.5"))
        #expect(result.stdout.contains("{\"n\":7}"))
    }

    @Test func interpreterIsSerialisedAcrossCalls() async throws {
        guard let runner = makeRunner() else { return }
        let root = try temporarySkill()
        defer { try? FileManager.default.removeItem(at: root) }
        let script = root.appendingPathComponent("scripts/slow.py")
        try Data("import time\ntime.sleep(0.6)\nprint('done')\n".utf8).write(to: script)

        // A second call while the first still holds the interpreter must be
        // refused rather than corrupting shared interpreter state.
        let first = Task.detached {
            try await runner.run(scriptPath: script.path, arguments: [], workingDirectory: root.path, environment: [:], timeout: 10)
        }
        try await Task.sleep(for: .milliseconds(150))
        var refused = false
        do {
            _ = try await runner.run(scriptPath: script.path, arguments: [], workingDirectory: root.path, environment: [:], timeout: 10)
        } catch ScriptRunnerError.busy {
            refused = true
        }
        let firstResult = try await first.value
        #expect(firstResult.exitCode == 0, "stderr: \(firstResult.stderr)")
        #expect(firstResult.stdout.contains("done"))
        #expect(refused)
    }

    @Test func interpreterInterruptsTimedOutScriptAndRecovers() async throws {
        guard let runner = makeRunner() else { return }
        let root = try temporarySkill()
        defer { try? FileManager.default.removeItem(at: root) }
        let spin = root.appendingPathComponent("scripts/spin.py")
        try Data("import time\nfor _ in range(50):\n    time.sleep(0.05)\n".utf8).write(to: spin)

        var timedOut = false
        do {
            _ = try await runner.run(
                scriptPath: spin.path, arguments: [], workingDirectory: root.path, environment: [:], timeout: 0.25
            )
        } catch ScriptRunnerError.timedOut {
            timedOut = true
        }
        #expect(timedOut)

        // Give the interrupted Python thread a moment to unwind and release the lock,
        // then verify a subsequent script still runs cleanly.
        try await Task.sleep(for: .milliseconds(300))
        let ok = root.appendingPathComponent("scripts/ok.py")
        try Data("print('recovered')\n".utf8).write(to: ok)
        let next = try await runner.run(
            scriptPath: ok.path, arguments: [], workingDirectory: root.path, environment: [:], timeout: 10
        )
        #expect(next.exitCode == 0, "stderr: \(next.stderr)")
        #expect(next.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "recovered")
    }

    @Test func outputsAreResetBetweenRuns() async throws {
        guard let runner = makeRunner() else { return }
        let root = try temporarySkill()
        defer { try? FileManager.default.removeItem(at: root) }
        let script = root.appendingPathComponent("scripts/one.py")
        try Data("print('first')\n".utf8).write(to: script)
        let first = try await runner.run(scriptPath: script.path, arguments: [], workingDirectory: root.path, environment: [:], timeout: 30)
        #expect(first.exitCode == 0, "stderr: \(first.stderr)")
        try Data("print('second')\n".utf8).write(to: script)
        let second = try await runner.run(
            scriptPath: script.path, arguments: [], workingDirectory: root.path, environment: [:], timeout: 30
        )
        #expect(second.exitCode == 0, "stderr: \(second.stderr)")
        #expect(second.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "second")
    }
}
