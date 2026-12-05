import { describe, expect, it } from "vitest";
import {
  isAcpToolName,
  parseAcpCall,
  parseAcpResult,
  trimOutputBookkeeping,
  trimOutputPreamble,
} from "./acpToolCall";
import { getToolSummary, toolDisplayName } from "./toolSummary";

// The exact payload from a real Antigravity xcodegen call.
const ARGS = {
  BypassSandbox: true,
  CommandLine: 'export PATH="/opt/homebrew/bin:$PATH" && cd ios/App && xcodegen generate',
  WaitMsBeforeAsync: 10000,
  toolSummary: "Regenerate Xcode project for Phase 2",
};

describe("isAcpToolName", () => {
  it("matches agy's '{kind}:{title}' names only", () => {
    expect(isAcpToolName("execute:xcodegen generate")).toBe(true);
    expect(isAcpToolName("edit:File Packages/App.swift")).toBe(true);
    expect(isAcpToolName("other:Run update_steps")).toBe(true);
    // CrabAgent's own tools must keep their dedicated renderers.
    expect(isAcpToolName("bash")).toBe(false);
    expect(isAcpToolName("edit")).toBe(false);
  });
});

describe("parseAcpCall", () => {
  it("shows the command, hides machinery, keeps agy's own summary", () => {
    const view = parseAcpCall("execute:xcodegen generate", ARGS);
    expect(view.isShell).toBe(true);
    expect(view.action).toBe("Run command");
    expect(view.primary).toBe(ARGS.CommandLine);
    expect(view.summary).toBe("Regenerate Xcode project for Phase 2");
    expect(view.extra).toEqual([]); // BypassSandbox / WaitMsBeforeAsync are not shown
  });

  it("falls back to the tool title when there is no command", () => {
    const view = parseAcpCall("other:Run update_steps", { steps: '[{"status":"done"}]' });
    expect(view.isShell).toBe(false);
    expect(view.primary).toBe("Run update_steps");
    expect(view.extra[0]).toEqual({ label: "steps", value: '[{"status":"done"}]' });
  });

  it("recognises file edits", () => {
    const view = parseAcpCall("edit:File Packages/App.swift", { TargetFile: "/tmp/App.swift" });
    expect(view.action).toBe("Edit file");
    expect(view.primary).toBe("/tmp/App.swift");
    expect(view.isShell).toBe(false);
  });
});

describe("parseAcpResult", () => {
  it("reads stdout and exit_code from agy's Python-repr result", () => {
    // agy escapes newlines inside the Python string; they must come back as real ones.
    const raw =
      "{'stdout': '⚙  Generating plists...\\n⚙  Created project at /tmp/App.xcodeproj', 'exit_code': 0, 'bypass_sandbox': False}";
    expect(parseAcpResult(raw)).toEqual({
      output: "⚙  Generating plists...\n⚙  Created project at /tmp/App.xcodeproj",
      exitCode: 0,
    });
  });

  it("accepts JSON too", () => {
    expect(parseAcpResult('{"stdout":"ok","exit_code":1}')).toEqual({ output: "ok", exitCode: 1 });
  });

  it("returns the text untouched when it is neither", () => {
    expect(parseAcpResult("plain output")).toEqual({ output: "plain output", exitCode: null });
  });
});

describe("trimOutputPreamble", () => {
  it("drops agy's duplicated 'Command output:' and trailing exit line", () => {
    const text = "Command output:\n⚙  Generating plists...\n\nCommand exited with code 0.";
    expect(trimOutputPreamble(text)).toBe("⚙  Generating plists...");
  });
});

describe("getToolSummary with ACP args", () => {
  it("prefers toolSummary and never shows a bare 'true'", () => {
    const content = JSON.stringify({ name: "execute:xcodegen generate", arguments: ARGS });
    expect(getToolSummary(content).summary).toBe("Regenerate Xcode project for Phase 2");
  });

  it("skips machinery fields when no summary is present", () => {
    const content = JSON.stringify({
      name: "execute:xcodegen generate",
      arguments: { BypassSandbox: true, CommandLine: "ls -la" },
    });
    expect(getToolSummary(content).summary).toBe("ls -la");
  });
});

describe("parseAcpResult with the `output` key", () => {
  it("reads agy's `output` variant and its exit code", () => {
    const raw =
      "{'output': 'Created At: 2026-12-05T11:40:08+08:00\\nCompleted At: 2026-12-05T11:40:11+08:00\\nCommand exited with code 0.\\n\\nCommand output:\\nup to date', 'exit_code': 0}";
    expect(parseAcpResult(raw)).toEqual({
      output:
        "Created At: 2026-12-05T11:40:08+08:00\nCompleted At: 2026-12-05T11:40:11+08:00\nCommand exited with code 0.\n\nCommand output:\nup to date",
      exitCode: 0,
    });
  });
});

describe("trimOutputBookkeeping", () => {
  it("drops agy's Created/Completed timestamps and keeps the output", () => {
    const text =
      "Created At: 2026-12-05T11:40:08+08:00\nCompleted At: 2026-12-05T11:40:11+08:00\nCommand exited with code 0.\n\nCommand output:\nup to date";
    expect(trimOutputBookkeeping(trimOutputPreamble(text))).toBe("up to date");
  });

  it("leaves ordinary output alone", () => {
    expect(trimOutputBookkeeping("hello\nworld")).toBe("hello\nworld");
  });
});

describe("toolDisplayName", () => {
  it("maps agy's kind to a verb", () => {
    expect(toolDisplayName("execute:xcodegen generate")).toBe("run");
    expect(toolDisplayName("edit:File Packages/App.swift")).toBe("edit");
    expect(toolDisplayName("other:Run update_steps")).toBe("tool");
  });

  it("keeps CrabAgent's own tool names untouched", () => {
    expect(toolDisplayName("bash")).toBe("bash");
    expect(toolDisplayName("read")).toBe("read");
    expect(toolDisplayName("web_search")).toBe("web_search");
  });
});
