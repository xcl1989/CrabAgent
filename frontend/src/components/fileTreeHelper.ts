import type { FileEntry } from "../api/files";

const CACHES = new Set([
  "node_modules",
  ".git",
  ".cache",
  "__pycache__",
  ".pytest_cache",
  ".mypy_cache",
  ".ruff_cache",
  ".next",
  ".turbo",
  ".venv",
  "venv",
  "dist",
  "build",
  "target",
]);
export const isCacheEntry = (entry: FileEntry) =>
  entry.type === "directory"
    ? CACHES.has(entry.name)
    : /(?:\.pyc|\.db-(?:shm|wal)|^\.DS_Store)$/i.test(entry.name);
export function sortVisible(entries: FileEntry[], showCaches: boolean): FileEntry[] {
  return entries
    .filter((e) => showCaches || !isCacheEntry(e))
    .slice()
    .sort((a, b) => (a.type !== b.type ? (a.type === "directory" ? -1 : 1) : a.name.localeCompare(b.name)));
}
export function visibleEntries(
  entries: FileEntry[],
  expanded: ReadonlySet<string>,
  children: ReadonlyMap<string, FileEntry[]>,
  showCaches: boolean,
): FileEntry[] {
  const result: FileEntry[] = [];
  const walk = (items: FileEntry[]) =>
    sortVisible(items, showCaches).forEach((e) => {
      result.push(e);
      if (e.type === "directory" && expanded.has(e.path)) walk(children.get(e.path) ?? e.children ?? []);
    });
  walk(entries);
  return result;
}
export function rangeSelection(entries: FileEntry[], anchor: string | null, target: string): Set<string> {
  const a = entries.findIndex((e) => e.path === anchor),
    b = entries.findIndex((e) => e.path === target);
  return new Set(
    b < 0
      ? [target]
      : entries.slice(a < 0 ? b : Math.min(a, b), a < 0 ? b + 1 : Math.max(a, b) + 1).map((e) => e.path),
  );
}
export function dragEntries(entries: FileEntry[]): FileEntry[] {
  return entries.map(({ name, path, type }) => ({ name, path, type }));
}
export function expansionKey(root: string, absolute: boolean) {
  return `crabagent:file-tree:expanded:${absolute ? "absolute" : "relative"}:${root}`;
}
export function readExpansion(key: string): Set<string> {
  try {
    const value: unknown = JSON.parse(localStorage.getItem(key) ?? "[]");
    return new Set(Array.isArray(value) ? value.filter((v): v is string => typeof v === "string") : []);
  } catch {
    return new Set();
  }
}
export function writeExpansion(key: string, paths: ReadonlySet<string>) {
  try {
    localStorage.setItem(key, JSON.stringify([...paths]));
  } catch {
    /* storage unavailable */
  }
}
export function gitMark(entry: FileEntry, marks?: ReadonlyMap<string, string>): string | undefined {
  const direct = marks?.get(entry.path);
  if (direct) return direct;
  if (entry.type === "directory" && marks) {
    const prefix = `${entry.path.replace(/\/$/, "")}/`;
    for (const path of marks.keys()) if (path.startsWith(prefix)) return "●";
  }
  return undefined;
}
