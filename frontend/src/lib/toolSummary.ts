/** Fields that describe agy's machinery rather than the step itself. */
const MACHINE_KEYS = new Set([
  "BypassSandbox",
  "WaitMsBeforeAsync",
  "Cwd",
  "DangerouslyDisableSandbox",
  "toolSummary",
  "tool_summary",
]);

const META_KEYS = new Set(["summary", "_summary", "toolSummary", "tool_summary"]);

/**
 * Human label for a tool card's collapsed header.
 *
 * CrabAgent's own tools keep their name ("bash", "read"). External (ACP) agents report
 * "{kind}:{title}", which is agy's internal naming — the collapsed bar should show a
 * verb plus the step description, not the raw kind and command.
 */
export function toolDisplayName(name: string): string {
  const kind = name.split(":")[0];
  const labels: Record<string, string> = {
    execute: "run",
    edit: "edit",
    read: "read",
    write: "write",
    delete: "delete",
    search: "search",
    think: "think",
    other: "tool",
  };
  return labels[kind] ?? name;
}

const MAX_SUMMARY_LEN = 64;

export function getToolCaption(content: string): { name: string; summary: string; described?: boolean } {
  try {
    const data = JSON.parse(content);
    const name = data.name || "unknown";
    const args = data.arguments || {};
    // Display metadata: "summary" is the current key, "_summary" is kept for older
    // sessions, and external (ACP) agents send agy's own description as "toolSummary".
    // A summary only counts when it is a string with real content: absent, blank or
    // non-string values must fall through to the first business argument.
    const meta = [args.summary, args._summary, args.toolSummary, args.tool_summary].find(
      (value): value is string => typeof value === "string" && value.trim().length > 0,
    );
    if (meta !== undefined) {
      return { name, described: true, summary: meta.replace(/\s+/g, " ").trim().slice(0, MAX_SUMMARY_LEN) };
    }
    // Otherwise show the most telling argument — never agy's internal flags, which
    // used to surface as a bare "true" in the card header.
    // Skip the metadata keys themselves too: when `summary` was present but blank it
    // would otherwise be picked again as the "first business argument".
    const firstKey = Object.keys(args).find(
      (key) => !META_KEYS.has(key) && !MACHINE_KEYS.has(key),
    );
    const val = firstKey ? args[firstKey] : undefined;
    const summary = typeof val === "string" ? val : JSON.stringify(val);
    return { name, summary: (summary || "").slice(0, MAX_SUMMARY_LEN) };
  } catch {
    return { name: "unknown", summary: content.slice(0, MAX_SUMMARY_LEN) };
  }
}

export function getToolSummary(content: string) {
  const { name, summary } = getToolCaption(content);
  return { name, summary };
}
