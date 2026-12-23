import { describe, expect, it, vi } from "vitest";
import { gitMarks, readPreferences, storageKey, uniqueEntries, writePreferences } from "./fileBrowserHelpers";

describe("file browser workspace helpers", () => {
  const a = { name: "a.ts", path: "/work/a.ts", type: "file" as const };
  it("deduplicates by path in most-recent order", () => {
    expect(uniqueEntries([a, { ...a, name: "old" }])).toEqual([a]);
  });
  it("persists separate workspace preferences and tolerates corrupt storage", () => {
    const store = new Map<string, string>();
    vi.stubGlobal("localStorage", {
      getItem: (k: string) => store.get(k) ?? null,
      setItem: (k: string, v: string) => store.set(k, v),
    });
    writePreferences("/work", { favorites: [a], recent: [a, a], showCaches: true });
    expect(readPreferences("/work")).toEqual({ favorites: [a], recent: [a], showCaches: true });
    expect(readPreferences("/other").favorites).toEqual([]);
    store.set(storageKey("/other"), "bad json");
    expect(readPreferences("/other").showCaches).toBe(false);
    vi.unstubAllGlobals();
  });
  it("maps git files and ancestor directories without crossing workspace", () => {
    const marks = gitMarks(
      {
        is_git: true,
        changes: [
          { file: "src/a.ts", status: " M" },
          { file: "src/new.ts", status: "??" },
        ],
      },
      "/work",
    );
    expect([...marks]).toEqual([
      ["/work/src/a.ts", "M"],
      ["/work/src", "●"],
      ["/work/src/new.ts", "?"],
    ]);
    expect(gitMarks({ is_git: false, changes: [] }, "/work").size).toBe(0);
  });
});
