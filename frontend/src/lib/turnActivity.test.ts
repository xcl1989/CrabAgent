import { describe, expect, it } from "vitest";
import type { ChatMessage } from "../components/MessageItem";
import {
  extractFileChanges,
  formatActivityDigest,
  groupTurnActivities,
  isActivityGroup,
  isResultError,
} from "./turnActivity";

function call(id: string, name: string, args: Record<string, unknown>): ChatMessage {
  return {
    id,
    role: "tool_call",
    content: JSON.stringify({ name, arguments: args }),
  };
}

function result(id: string, content = "ok"): ChatMessage {
  return {
    id,
    role: "tool_result",
    content,
  };
}

describe("turnActivity grouping and diff summaries", () => {
  it("groups consecutive thinking and tool calls into an ActivityGroupEntry", () => {
    const entries: (ChatMessage | ChatMessage[])[] = [
      { id: "u-1", role: "user", content: "fix css" },
      { id: "th-1", role: "thinking", content: "let me inspect" },
      [call("tc-1", "read", { file_path: "src/index.css" }), result("tr-1", "body {}")],
      [
        call("tc-2", "edit", {
          file_path: "src/index.css",
          old_string: "color: red;",
          new_string: "color: teal;\nfont-size: 14px;",
        }),
        result("tr-2", "Updated"),
      ],
      [call("tc-3", "bash", { command: "npm test" }), result("tr-3", "pass")],
      { id: "a-1", role: "assistant", content: "Done!" },
    ];

    const feed = groupTurnActivities(entries);
    expect(feed).toHaveLength(3);
    expect(isActivityGroup(feed[1])).toBe(true);
    if (!isActivityGroup(feed[1])) return;

    expect(feed[1].items).toHaveLength(4);
    expect(feed[1].hasUnresolvedActivity).toBe(false);
    expect(feed[1].counts).toMatchObject({
      thinking: 1,
      reads: 1,
      edits: 1,
      commands: 1,
      totalTools: 3,
      errors: 0,
    });
    expect(feed[1].fileChanges).toHaveLength(1);
    expect(feed[1].fileChanges[0]).toMatchObject({
      fileName: "index.css",
      added: 2,
      removed: 1,
      isNew: false,
    });
    expect(formatActivityDigest(feed[1].counts, "zh-CN")).toContain("读取 1 个文件");
    expect(formatActivityDigest(feed[1].counts, "zh-CN")).toContain("编辑尝试 1 次");
    expect(formatActivityDigest(feed[1].counts, "en")).toContain("Read 1 file");
  });

  it("keeps a single non-edit activity unwrapped, but wraps a single file edit for diff visibility", () => {
    const singleRead = groupTurnActivities([
      [call("tc-1", "read", { file_path: "a.ts" }), result("tr-1", "x")],
    ]);
    expect(singleRead).toHaveLength(1);
    expect(isActivityGroup(singleRead[0])).toBe(false);

    const singleEdit = groupTurnActivities([
      [
        call("tc-2", "write_file", { Path: "src/new.ts", Content: "a\nb\nc" }),
        result("tr-2", "Created"),
      ],
    ]);
    expect(singleEdit).toHaveLength(1);
    expect(isActivityGroup(singleEdit[0])).toBe(true);
    if (isActivityGroup(singleEdit[0])) {
      expect(singleEdit[0].fileChanges[0]).toMatchObject({
        fileName: "new.ts",
        added: 3,
        removed: 0,
        isNew: true,
      });
    }
  });

  it("ignores pending and rejected operations and does not infer creation from write", () => {
    const write = call("w", "write", { file_path: "a", content: "x\n" });
    expect(extractFileChanges([write])).toEqual([]);
    for (const error of ['{"success":false}', 'Permission denied', 'Failed: no file']) {
      expect(extractFileChanges([[write, result("r", error)]])).toEqual([]);
    }
    expect(extractFileChanges([[write, result("r", "Successfully wrote 2 bytes to a")]])[0]).toMatchObject({ isNew: false, added: 1 });
  });

  it("merges multiple edits to the same file and skips failed edits", () => {
    const changes = extractFileChanges([
      [
        call("tc-1", "edit", { file_path: "a/b.ts", old_string: "1", new_string: "2\n3" }),
        result("tr-1", "ok"),
      ],
      [
        call("tc-2", "edit_file", {
          Path: "a/b.ts",
          Edits: [
            { Target: "x\ny", Replacement: "z" },
            { Target: "m", Replacement: "n\np" },
          ],
        }),
        result("tr-2", "ok"),
      ],
      [
        call("tc-3", "edit", { file_path: "a/failed.ts", old_string: "1", new_string: "2" }),
        result("tr-3", "Error: target not found"),
      ],
    ]);

    expect(changes).toHaveLength(1);
    expect(changes[0]).toMatchObject({
      filePath: "a/b.ts",
      fileName: "b.ts",
      added: 5,
      removed: 4,
    });
    expect(changes[0].hunks).toHaveLength(3);
  });

  it("marks group as unresolved with active label when a tool_call has no result yet", () => {
    const feed = groupTurnActivities([
      { id: "th-1", role: "thinking", content: "checking" },
      call("tc-1", "bash", { command: "pytest", summary: "Run tests" }),
    ]);
    expect(isActivityGroup(feed[0])).toBe(true);
    if (isActivityGroup(feed[0])) {
      expect(feed[0].hasUnresolvedActivity).toBe(true);
      expect(feed[0].activeLabel).toContain("Run tests");
    }
  });
});

it("does not mark an unexecuted desktop action as successful", () => {
  expect(isResultError("NOT_EXECUTED: snapshot updated")).toBe(true);
  expect(isResultError('{"ok":false,"status":"not_executed"}')).toBe(true);
  expect(isResultError('{"ok":true}')).toBe(false);
});

it("reuses completed groups until a call or result is replaced", () => {
  const a = [call("c", "read", {}), result("r")];
  const b = [call("d", "read", {}), result("s")];
  const first = groupTurnActivities([a, b])[0];
  expect(groupTurnActivities([a, b])[0]).toBe(first);
  expect(groupTurnActivities([[a[0], result("r", "Error: not found")], b])[0]).not.toBe(first);
});
