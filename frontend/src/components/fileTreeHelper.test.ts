import { describe, expect, it, vi } from "vitest";
import type { FileEntry } from "../api/files";
import {
  dragEntries,
  expansionKey,
  gitMark,
  rangeSelection,
  readExpansion,
  sortVisible,
  visibleEntries,
  writeExpansion,
} from "./fileTreeHelper";
const file = (path: string): FileEntry => ({ name: path.split("/").pop()!, path, type: "file" });
const dir = (path: string, children?: FileEntry[]): FileEntry => ({
  name: path.split("/").pop()!,
  path,
  type: "directory",
  children,
});
describe("file tree helpers", () => {
  it("persists expansion per root and tolerates invalid storage", () => {
    const store = new Map<string, string>();
    vi.stubGlobal("localStorage", {
      getItem: (k: string) => store.get(k) ?? null,
      setItem: (k: string, v: string) => store.set(k, v),
    });
    const a = expansionKey("/a", true),
      b = expansionKey("/b", true);
    writeExpansion(a, new Set(["/a/x"]));
    expect([...readExpansion(a)]).toEqual(["/a/x"]);
    expect(readExpansion(b).size).toBe(0);
    expect(expansionKey("/a", false)).not.toBe(a);
    store.set(b, "{");
    expect(readExpansion(b).size).toBe(0);
    vi.unstubAllGlobals();
  });
  it("uses refreshed children and selects a contiguous visible range", () => {
    const entries = [file("z"), dir("a", [file("a/old")]), file("b")];
    const visible = visibleEntries(
      entries,
      new Set(["a"]),
      new Map([["a", [file("a/new"), file("a/last")]]]),
      false,
    );
    expect(visible.map((e) => e.path)).toEqual(["a", "a/last", "a/new", "b", "z"]);
    expect([...rangeSelection(visible, "b", "a/last")]).toEqual(["a/last", "a/new", "b"]);
    expect([...rangeSelection(visible, "missing", "b")]).toEqual(["b"]);
    expect(visibleEntries(entries, new Set(), new Map(), false).map((e) => e.path)).toEqual(["a", "b", "z"]);
  });
  it("filters cache directories but not files", () => {
    const items = [dir("node_modules"), dir(".git"), file("build"), dir("src")];
    expect(sortVisible(items, false).map((e) => e.path)).toEqual(["src", "build"]);
    expect(sortVisible(items, true)).toHaveLength(4);
  });
  it("serializes only drag metadata and marks descendants without prefix collisions", () => {
    expect(dragEntries([dir("src", [file("src/a")])])).toEqual([
      { name: "src", path: "src", type: "directory" },
    ]);
    const marks = new Map([
      ["src/a", "M"],
      ["src2/a", "A"],
    ]);
    expect(gitMark(dir("src"), marks)).toBe("●");
    expect(gitMark(file("src/a"), marks)).toBe("M");
    expect(gitMark(dir("sr"), marks)).toBeUndefined();
  });
});
