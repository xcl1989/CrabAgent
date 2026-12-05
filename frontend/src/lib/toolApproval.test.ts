import { describe, expect, it } from "vitest";
import { parseApproval, shouldCollapse } from "./toolApproval";

// The exact payload the ACP bridge sends for an Antigravity shell command.
const REAL =
  '{"kind": "execute", "summary": "[execute] find find ios -maxdepth 4 -not -path \'*/.*\' | sort", "tool_call_id": "call_14087542447377077064"}';

describe("parseApproval", () => {
  it("shows the command, not the bridge's bookkeeping", () => {
    const view = parseApproval("antigravity_delegate", REAL, "zh-CN");
    expect(view.action).toBe("执行 shell 命令");
    expect(view.detail).toBe("find ios -maxdepth 4 -not -path '*/.*' | sort");
    expect(view.extra.map((e) => e.label)).toEqual(["调用 ID"]);
    expect(JSON.stringify(view)).not.toContain('"kind"');
  });

  it("prefers a real command field over the prefixed summary", () => {
    const view = parseApproval(
      "t",
      JSON.stringify({ kind: "execute", summary: "[execute] x", command: "ls -la" }),
      "en",
    );
    expect(view.detail).toBe("ls -la");
    expect(view.extra).toEqual([]);
  });

  it("keeps plain text payloads as-is", () => {
    expect(parseApproval("t", "just some text", "en")).toEqual({
      action: "",
      detail: "just some text",
      extra: [],
    });
    expect(parseApproval("t", undefined, "en").detail).toBe("");
  });

  it("falls back to the tool name for unknown kinds", () => {
    const view = parseApproval("my_tool", JSON.stringify({ kind: "exotic" }), "en");
    expect(view.action).toBe("my_tool");
  });
});

describe("shouldCollapse", () => {
  it("collapses only long commands", () => {
    expect(shouldCollapse("ls")).toBe(false);
    expect(shouldCollapse("x".repeat(161))).toBe(true);
  });
});
