/**
 * Turn a tool approval payload into what a person actually needs to decide.
 *
 * The raw `args_summary` is a JSON dump of internal fields (`kind`, `tool_call_id`,
 * a pre-formatted `summary`). Showing it verbatim buries the one thing that matters —
 * the command or path being approved — inside bookkeeping.
 */

export interface ApprovalView {
  /** One-line label for the action, e.g. "Run a shell command". */
  action: string;
  /** The command / path / target, already unwrapped from the summary prefix. */
  detail: string;
  /** Internal fields worth showing only on request. */
  extra: Array<{ label: string; value: string }>;
}

const KIND_LABELS: Record<string, { en: string; zh: string }> = {
  execute: { en: "Run a shell command", zh: "执行 shell 命令" },
  edit: { en: "Edit a file", zh: "编辑文件" },
  delete: { en: "Delete a file", zh: "删除文件" },
  read: { en: "Read a file", zh: "读取文件" },
  search: { en: "Search", zh: "搜索" },
  think: { en: "Think", zh: "思考" },
};

/**
 * The bridge formats a summary as `[kind] <tool title> <detail>`, and for shell
 * commands the title is the program name — which is also the first word of the
 * command ("[execute] find find ios …"). Drop the bracketed kind and that
 * duplicated leading token so the card shows the command as typed.
 */
function stripSummaryPrefix(summary: string, kind: string): string {
  let text = summary.trim();
  const bracketed = new RegExp(`^\\[${kind}\\]\\s*`);
  if (bracketed.test(text)) text = text.replace(bracketed, "");

  const tokens = text.split(/\s+/);
  if (tokens.length >= 2 && tokens[0] === tokens[1]) {
    // "find find ios …" → "find ios …"; only when the repeat is exact and adjacent.
    text = tokens.slice(1).join(" ");
  }
  return text.trim();
}

function fieldLabel(key: string, locale: string): string {
  const known: Record<string, string> = {
    kind: locale === "zh-CN" ? "类型" : "Kind",
    tool_call_id: locale === "zh-CN" ? "调用 ID" : "Call ID",
    path: "Path",
    target: "Target",
    command: "Command",
    CommandLine: "Command",
    TargetFile: "Target file",
  };
  return known[key] ?? key;
}

export function parseApproval(
  toolName: string | undefined,
  argsSummary: string | undefined,
  locale: string,
): ApprovalView {
  const empty: ApprovalView = { action: "", detail: "", extra: [] };
  if (!argsSummary) return empty;

  let parsed: Record<string, unknown> = {};
  try {
    const value = JSON.parse(argsSummary);
    if (value && typeof value === "object") parsed = value as Record<string, unknown>;
  } catch {
    // Not JSON (older cards / plain text): treat the whole string as the detail.
    return { action: "", detail: argsSummary, extra: [] };
  }

  const kind = String(parsed.kind ?? "");
  const kindInfo = KIND_LABELS[kind];
  const action = kindInfo ? (locale === "zh-CN" ? kindInfo.zh : kindInfo.en) : toolName || "";

  // Prefer a real command/path field over the bridge's formatted summary.
  const direct = ["command", "CommandLine", "path", "TargetFile", "target"];
  let detail = "";
  for (const key of direct) {
    const value = parsed[key];
    if (typeof value === "string" && value.trim()) {
      detail = value.trim();
      break;
    }
  }
  if (!detail) {
    const summary = typeof parsed.summary === "string" ? parsed.summary : "";
    detail = stripSummaryPrefix(summary, kind);
  }

  const extra: Array<{ label: string; value: string }> = [];
  for (const [key, value] of Object.entries(parsed)) {
    if (["kind", "summary", ...direct].includes(key)) continue;
    const text = typeof value === "string" ? value : JSON.stringify(value);
    if (text && text.length <= 120) extra.push({ label: fieldLabel(key, locale), value: text });
  }

  return { action, detail, extra };
}

/** Collapse a long single-line command so the card stays scannable. */
export function shouldCollapse(detail: string, max = 160): boolean {
  return detail.length > max;
}
