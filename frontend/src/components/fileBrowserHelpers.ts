import type { FileEntry, GitStatusResult } from "../api/files";

export interface BrowserPreferences {
  favorites: FileEntry[];
  recent: FileEntry[];
  showCaches: boolean;
}
export const defaultPreferences = (): BrowserPreferences => ({
  favorites: [],
  recent: [],
  showCaches: false,
});
export const storageKey = (workspace?: string) => `file-browser:${encodeURIComponent(workspace || "")}`;
export function readPreferences(workspace?: string): BrowserPreferences {
  try {
    const data = JSON.parse(localStorage.getItem(storageKey(workspace)) || "{}");
    const entries = (value: unknown): FileEntry[] =>
      Array.isArray(value)
        ? value.filter(
            (e): e is FileEntry =>
              !!e &&
              typeof e.path === "string" &&
              typeof e.name === "string" &&
              (e.type === "file" || e.type === "directory"),
          )
        : [];
    return {
      favorites: uniqueEntries(entries(data.favorites)),
      recent: uniqueEntries(entries(data.recent)).slice(0, 20),
      showCaches: data.showCaches === true,
    };
  } catch {
    return defaultPreferences();
  }
}
export function writePreferences(workspace: string | undefined, value: BrowserPreferences) {
  try {
    localStorage.setItem(storageKey(workspace), JSON.stringify(value));
  } catch {
    /* storage may be unavailable */
  }
}
export function uniqueEntries(entries: FileEntry[]): FileEntry[] {
  return entries
    .filter((entry, index) => entries.findIndex((other) => other.path === entry.path) === index)
    .map(({ name, path, type }) => ({ name, path, type }));
}
export function gitMarks(status: GitStatusResult | null, workspace?: string): ReadonlyMap<string, string> {
  const marks = new Map<string, string>();
  if (!status?.is_git || status.error) return marks;
  for (const change of status.changes) {
    const file = change.file.replace(/^\.\//, "");
    const path = workspace && !file.startsWith("/") ? `${workspace.replace(/\/$/, "")}/${file}` : file;
    const mark = /U|^(AA|DD)$/.test(change.status)
      ? "!"
      : change.status.includes("?")
        ? "?"
        : change.status.trim()[0] || "●";
    marks.set(path, mark);
    let parent = path.lastIndexOf("/");
    const root = workspace?.replace(/\/$/, "") || "";
    while (parent > 0) {
      const dir = path.slice(0, parent);
      if (root && (dir === root || !dir.startsWith(root + "/"))) break;
      if (!marks.has(dir)) marks.set(dir, "●");
      parent = dir.lastIndexOf("/");
    }
  }
  return marks;
}
