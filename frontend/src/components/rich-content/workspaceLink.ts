import { createContext } from "react";

export const OpenWorkspaceFileContext = createContext<((path: string, name: string) => void) | null>(null);

export function workspaceLinkPath(href: string, workspace?: string): string | null {
  if (!href || /[?#]/.test(href)) return null;
  let path: string;
  try { path = decodeURIComponent(href); } catch { return null; }
  if (/[:\\\x00-\x1f\x7f]/.test(path) || path.startsWith("//") || path.startsWith("/api/")) return null;
  const parts = path.split("/").filter(part => part && part !== ".");
  if (parts.includes("..")) return null;
  if (path.startsWith("/")) return "/" + parts.join("/");
  const base = workspace?.startsWith("/") ? workspace.replace(/\/+$/, "") + "/" : "";
  return base + parts.join("/");
}
