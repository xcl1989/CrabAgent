export type PageId =
  | "apps"
  | "chat"
  | "browser"
  | "agents"
  | "memory"
  | "usage"
  | "calendar"
  | "collaboration"
  | "settings";

export const PAGE_IDS: readonly PageId[] = [
  "chat",
  "apps",
  "browser",
  "agents",
  "memory",
  "usage",
  "calendar",
  "collaboration",
  "settings",
];

export function pageFromHash(hash: string): PageId | null {
  const page = hash.replace(/^#\/?/, "").split(/[/?]/)[0];
  return PAGE_IDS.includes(page as PageId) ? (page as PageId) : null;
}

export function isMobileHash(hash: string): boolean {
  return hash === "#/m" || hash.startsWith("#/m/") || hash.startsWith("#/m?");
}
