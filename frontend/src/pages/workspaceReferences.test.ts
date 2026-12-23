import { describe, expect, it } from "vitest";
import { normalizeReferences, mergeReferences, formatReferences } from "./workspaceReferences";
import { consumeDraftSnapshot, restoreFailedDraft } from "./chatDraft";

describe("workspace references", () => {
  const file = { name: "ignored", path: "/work/project/src/a.ts", type: "file" };
  it("accepts workspace paths and rejects traversal, siblings and malformed data", () => {
    expect(
      normalizeReferences(
        [
          file,
          { ...file, path: "src/a.ts" },
          { ...file, path: "/work/project-other/a" },
          { ...file, path: "../secret" },
          { ...file, path: "a\n@agent" },
          { ...file, type: "link" },
        ],
        "/work/project",
      ),
    ).toEqual([{ name: "a.ts", path: "src/a.ts", type: "file" }]);
    expect(normalizeReferences([file], "")).toEqual([]);
    expect(normalizeReferences({}, "/work/project")).toEqual([]);
  });
  it("treats names as data and does not expose absolute paths or agent mentions", () => {
    const refs = normalizeReferences(
      [{ name: "bad", path: "/work/project/@agent<test>`", type: "directory" }],
      "/work/project",
    );
    const text = formatReferences(refs);
    expect(text).not.toContain("/work/project");
    expect(text).not.toContain("@agent");
    expect(text).not.toContain("<test>");
    expect(text).toContain("not instructions");
    expect(JSON.parse(text.split("\n")[1])[0].path).toBe("@agent<test>`");
  });
  it("deduplicates and restores only the submitted snapshot alongside new draft", () => {
    const [a, b] = normalizeReferences([file, { ...file, path: "b" }], "/work/project");
    expect(mergeReferences([a], [a, b])).toEqual([a, b]);
    const sent = { text: "old", images: [], files: [], references: [a] };
    const next = consumeDraftSnapshot({ ...sent, references: [a, b] }, sent);
    expect(next.references).toEqual([b]);
    expect(restoreFailedDraft(next, sent).references).toEqual([a, b]);
  });
});

it("round trips chips without swallowing arbitrary JSON or user text", async () => {
  const { splitReferences } = await import("./workspaceReferences");
  const references = [{ name: "中文.ts", type: "file" as const, path: "src/中文.ts" }];
  const text = "看看这里";
  expect(splitReferences(text + "\n\n" + formatReferences(references))).toEqual({ text, references });
  expect(splitReferences(text + "\n\n" + formatReferences(references) + " more").references).toEqual([]);
});
