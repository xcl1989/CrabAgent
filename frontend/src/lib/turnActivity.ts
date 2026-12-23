import type { ChatMessage } from "../components/MessageItem";
import { getToolCaption, getToolSummary, toolDisplayName } from "./toolSummary";

export type ActivityItem = ChatMessage | [ChatMessage, ChatMessage];

export interface DiffHunk {
  oldText: string;
  newText: string;
}

export interface FileChangeSummary {
  filePath: string;
  fileName: string;
  added: number;
  removed: number;
  isNew: boolean;
  hunks: DiffHunk[];
}

export interface ActivityCounts {
  thinking: number;
  reads: number;
  searches: number;
  edits: number;
  commands: number;
  otherTools: number;
  totalTools: number;
  errors: number;
}

export interface ActivityGroupEntry {
  kind: "activity_group";
  id: string;
  items: ActivityItem[];
  hasUnresolvedActivity: boolean;
  activeLabel: string;
  counts: ActivityCounts;
  fileChanges: FileChangeSummary[];
}

export type ChatFeedEntry = ChatMessage | ChatMessage[] | ActivityGroupEntry;

export function isActivityGroup(entry: ChatFeedEntry): entry is ActivityGroupEntry {
  return !Array.isArray(entry) && "kind" in entry && entry.kind === "activity_group";
}

function isActivityEntry(entry: ChatMessage | ChatMessage[]): entry is ActivityItem {
  if (Array.isArray(entry)) {
    return entry.length === 2 && entry[0]?.role === "tool_call";
  }
  return entry.role === "thinking" || entry.role === "tool_call";
}

function parseCallPayload(raw: string): { name: string; args: Record<string, unknown> } {
  try {
    const parsed = JSON.parse(raw);
    return {
      name: typeof parsed?.name === "string" ? parsed.name : "unknown",
      args: parsed?.arguments && typeof parsed.arguments === "object"
        ? (parsed.arguments as Record<string, unknown>)
        : {},
    };
  } catch {
    return { name: "unknown", args: {} };
  }
}

function asString(v: unknown): string {
  return typeof v === "string" ? v : "";
}

function countLines(text: string): number {
  if (!text) return 0;
  return text.split("\n").length - Number(text.endsWith("\n"));
}

export function isResultError(resultText: string): boolean {
  const trimmed = resultText.trim();
  if (/^(?:error|failed|failure|denied|cancelled|canceled|rejected|permission denied)\b|^\[error\]|^错误|^失败|\bexit code[:\s]+-?[1-9]\d*/i.test(trimmed)) return true;
  if (/^NOT_EXECUTED:/i.test(trimmed)) return true;
  if (trimmed.startsWith("{")) {
    try {
      const data = JSON.parse(trimmed);
      return data.status === "not_executed" || data.success === false || data.ok === false || Boolean(data.error) || data.isError === true;
    } catch { /* Plain text output. */ }
  }
  return false;
}

function basename(filePath: string): string {
  const normalized = filePath.replace(/\\/g, "/");
  const parts = normalized.split("/").filter(Boolean);
  return parts[parts.length - 1] || filePath;
}

function classifyTool(rawName: string): "read" | "search" | "edit" | "command" | "other" {
  const name = rawName.toLowerCase();
  const base = name.split(":")[0];
  if (base === "read" || name === "read_file" || name === "office_read") return "read";
  if (base === "search" || name === "grep" || name === "glob" || name === "web_search" || name === "web_scrape" || name === "office_query") {
    return "search";
  }
  if (
    base === "edit" ||
    base === "write" ||
    name === "edit_file" ||
    name === "write_file" ||
    name === "office_edit" ||
    name === "office_create" ||
    name === "office_batch_edit"
  ) {
    return "edit";
  }
  if (base === "execute" || name === "bash" || name === "run_command") return "command";
  return "other";
}

function extractChangeFromCall(callMsg: ChatMessage, resultMsg?: ChatMessage): FileChangeSummary | null {
  if (!resultMsg?.content.trim() || isResultError(resultMsg.content)) return null;
  const { name, args } = parseCallPayload(callMsg.content);
  const category = classifyTool(name);
  if (category !== "edit") return null;

  const filePath =
    asString(args.file_path) ||
    asString(args.path) ||
    asString(args.Path) ||
    asString(args.TargetFile);
  if (!filePath) return null;

  const lower = name.toLowerCase();
  const base = lower.split(":")[0];
  const isWrite = base === "write" || lower === "write_file" || lower === "office_create";

  const hunks: DiffHunk[] = [];
  let added = 0;
  let removed = 0;

  // Multi-edit array shape (edits / Edits)
  const rawEdits = Array.isArray(args.edits)
    ? args.edits
    : Array.isArray(args.Edits)
      ? args.Edits
      : null;

  if (rawEdits && rawEdits.length > 0) {
    for (const item of rawEdits) {
      if (!item || typeof item !== "object") continue;
      const rec = item as Record<string, unknown>;
      const oldText = asString(rec.old_string) || asString(rec.Target) || asString(rec.old_text);
      const newText = asString(rec.new_string) || asString(rec.Replacement) || asString(rec.new_text);
      if (!oldText && !newText) continue;
      hunks.push({ oldText, newText });
      removed += countLines(oldText);
      added += countLines(newText);
    }
  } else if (isWrite) {
    const content = asString(args.content) || asString(args.Content);
    if (content) {
      hunks.push({ oldText: "", newText: content });
      added = countLines(content);
    }
  } else {
    const oldText = asString(args.old_string) || asString(args.Target) || asString(args.old_text);
    const newText = asString(args.new_string) || asString(args.Replacement) || asString(args.new_text);
    if (oldText || newText) {
      hunks.push({ oldText, newText });
      removed = countLines(oldText);
      added = countLines(newText);
    }
  }

  return {
    filePath,
    fileName: basename(filePath),
    added,
    removed,
    isNew: isWrite && /^(?:successfully )?created\b/i.test(resultMsg.content.trim()),
    hunks,
  };
}

export function extractFileChanges(items: ActivityItem[]): FileChangeSummary[] {
  const byPath = new Map<string, FileChangeSummary>();
  for (const item of items) {
    const callMsg = Array.isArray(item) ? item[0] : item;
    const resultMsg = Array.isArray(item) ? item[1] : undefined;
    if (callMsg.role !== "tool_call") continue;
    const change = extractChangeFromCall(callMsg, resultMsg);
    if (!change) continue;

    const existing = byPath.get(change.filePath);
    if (existing) {
      existing.added += change.added;
      existing.removed += change.removed;
      existing.hunks.push(...change.hunks);
      // Preserve creation status when later edits touch the same file.
    } else {
      byPath.set(change.filePath, { ...change, hunks: [...change.hunks] });
    }
  }
  return Array.from(byPath.values());
}

export function summarizeActivityItems(items: ActivityItem[]): {
  counts: ActivityCounts;
  hasUnresolvedActivity: boolean;
  activeLabel: string;
} {
  const counts: ActivityCounts = {
    thinking: 0,
    reads: 0,
    searches: 0,
    edits: 0,
    commands: 0,
    otherTools: 0,
    totalTools: 0,
    errors: 0,
  };
  let hasUnresolvedActivity = false;
  let activeLabel = "";

  for (const item of items) {
    if (Array.isArray(item)) {
      const [callMsg, resultMsg] = item;
      const { name } = getToolSummary(callMsg.content);
      counts.totalTools += 1;
      const cat = classifyTool(name);
      if (cat === "read") counts.reads += 1;
      else if (cat === "search") counts.searches += 1;
      else if (cat === "edit") counts.edits += 1;
      else if (cat === "command") counts.commands += 1;
      else counts.otherTools += 1;
      if (isResultError(resultMsg.content || "")) counts.errors += 1;
    } else if (item.role === "thinking") {
      counts.thinking += 1;
      if (item.isStreaming) {
        hasUnresolvedActivity = true;
        activeLabel = "";
      }
    } else if (item.role === "tool_call") {
      counts.totalTools += 1;
      const { name, summary, described } = getToolCaption(item.content);
      const cat = classifyTool(name);
      if (cat === "read") counts.reads += 1;
      else if (cat === "search") counts.searches += 1;
      else if (cat === "edit") counts.edits += 1;
      else if (cat === "command") counts.commands += 1;
      else counts.otherTools += 1;
      hasUnresolvedActivity = true;
      const label = toolDisplayName(name);
      activeLabel = described ? summary : summary ? `${label} ${summary}` : label;
    }
  }

  return { counts, hasUnresolvedActivity, activeLabel };
}

export function formatActivityDigest(
  counts: ActivityCounts,
  locale: string,
): string {
  const isZh = locale.toLowerCase().startsWith("zh");
  const parts: string[] = [];

  if (counts.reads > 0) {
    parts.push(isZh ? `读取 ${counts.reads} 个文件` : `Read ${counts.reads} ${counts.reads === 1 ? "file" : "files"}`);
  }
  if (counts.searches > 0) {
    parts.push(isZh ? `检索 ${counts.searches} 次` : `Searched ${counts.searches}x`);
  }
  if (counts.edits > 0) {
    parts.push(isZh ? `编辑尝试 ${counts.edits} 次` : `${counts.edits} edit ${counts.edits === 1 ? "attempt" : "attempts"}`);
  }
  if (counts.commands > 0) {
    parts.push(isZh ? `运行 ${counts.commands} 条命令` : `Ran ${counts.commands} ${counts.commands === 1 ? "command" : "commands"}`);
  }
  if (counts.otherTools > 0) {
    parts.push(isZh ? `调用 ${counts.otherTools} 项工具` : `Used ${counts.otherTools} ${counts.otherTools === 1 ? "tool" : "tools"}`);
  }

  if (parts.length === 0 && counts.thinking > 0) {
    return isZh ? "思考过程" : "Thought process";
  }

  if (counts.thinking > 0 && parts.length <= 2) {
    parts.unshift(isZh ? "思考" : "Thought");
  }

  return parts.join(" · ");
}

// Stable pairs come from ChatPanel. Key by the last item so a long active
// group never retains all its previous prefixes as it grows.
const completedGroups = new WeakMap<ActivityItem, ActivityGroupEntry>();

/**
 * Group consecutive thinking / tool_call / tool_pair activity rows into a
 * collapsible Turn Activity Timeline. Single non-edit entries stay unwrapped so
 * simple turns remain ultra-lightweight; runs of >=2 activity items (or a
 * single file-editing tool call so its diff summary bar surfaces cleanly)
 * become an ActivityGroupEntry.
 */
export function groupTurnActivities(
  entries: (ChatMessage | ChatMessage[])[],
): ChatFeedEntry[] {
  const output: ChatFeedEntry[] = [];
  let buffer: ActivityItem[] = [];

  const flush = () => {
    if (buffer.length === 0) return;
    const last = buffer[buffer.length - 1];
    const cached = completedGroups.get(last);
    if (cached && cached.items.length === buffer.length && buffer.every((v, i) => v === cached.items[i])) {
      output.push(cached);
      buffer = [];
      return;
    }
    const fileChanges = extractFileChanges(buffer);
    if (buffer.length === 1 && fileChanges.length === 0) {
      output.push(buffer[0]);
    } else {
      const first = buffer[0];
      const firstId = Array.isArray(first) ? first[0].id : first.id;
      const { counts, hasUnresolvedActivity, activeLabel } = summarizeActivityItems(buffer);
      const group: ActivityGroupEntry = {
        kind: "activity_group",
        id: `activity-${firstId}`,
        items: buffer,
        hasUnresolvedActivity,
        activeLabel,
        counts,
        fileChanges,
      };
      if (!hasUnresolvedActivity) completedGroups.set(last, group);
      output.push(group);
    }
    buffer = [];
  };

  for (const entry of entries) {
    if (isActivityEntry(entry)) {
      buffer.push(entry);
    } else {
      flush();
      output.push(entry);
    }
  }
  flush();
  return output;
}
