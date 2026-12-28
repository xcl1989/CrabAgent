import { createContext } from "react";

export const OpenWorkspaceFileContext = createContext<((path: string, name: string) => void) | null>(null);

const LOCAL_FILE_URI = /^file:\/\/\/(?!\/)/i;
const LINE_ANCHOR = /#L\d+(?:C\d+)?(?:-L?\d+(?:C\d+)?)?$/i;

export function isLocalFileUri(href: string): boolean {
  return LOCAL_FILE_URI.test(href);
}

export function workspaceLinkPath(href: string, workspace?: string): string | null {
  if (!href) return null;
  const withoutScheme = LOCAL_FILE_URI.test(href) ? href.slice("file://".length) : href;
  const clean = withoutScheme.replace(LINE_ANCHOR, "");
  if (!clean || /[?#]/.test(clean)) return null;
  let path: string;
  try { path = decodeURIComponent(clean); } catch { return null; }
  if (/[:\\\x00-\x1f\x7f]/.test(path) || path.startsWith("//") || path.startsWith("/api/")) return null;
  const parts = path.split("/").filter(part => part && part !== ".");
  if (!parts.length || parts.includes("..")) return null;
  if (path.startsWith("/")) return "/" + parts.join("/");
  const base = workspace?.startsWith("/") ? workspace.replace(/\/+$/, "") + "/" : "";
  return base + parts.join("/");
}
