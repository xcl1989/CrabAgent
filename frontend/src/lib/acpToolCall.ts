/**
 * Presentation helpers for external (ACP) agent tool calls.
 *
 * agy reports a tool call as ``{kind}:{title}`` with ``rawInput`` carrying a mix of the
 * action itself (``CommandLine``, ``TargetFile``), machinery the user should not have to
 * read (``BypassSandbox``, ``WaitMsBeforeAsync``) and a ``toolSummary`` that duplicates
 * the header. Results arrive as a Python-repr string such as
 * ``{'stdout': '…', 'exit_code': 0, 'created_at': …}``.
 */

/** agy machinery fields: real inputs to the agent, noise for the person reading. */
const MACHINE_FIELDS = new Set([
  "BypassSandbox",
  "WaitMsBeforeAsync",
  "toolSummary",
  "tool_summary",
  "Cwd",
  "DangerouslyDisableSandbox",
]);

const COMMAND_KEYS = ["CommandLine", "command", "Command"];
const FILE_KEYS = ["TargetFile", "AbsolutePath", "path", "Path", "file_path"];
const CONTENT_KEYS = ["CodeContent", "Content", "content", "NewContent", "old_string", "new_string"];

export interface AcpCallView {
  /** Short verb for the header, e.g. "execute" → "Run". */
  action: string;
  /** The command, path or target — the one thing worth showing. */
  primary: string;
  /** agy's own one-line description of the step, if it sent one. */
  summary: string;
  /** Everything else the user might want on demand. */
  extra: Array<{ label: string; value: string }>;
  /** True when this is a shell command (gets the terminal renderer). */
  isShell: boolean;
}

export function isAcpToolName(name: string): boolean {
  return /^(execute|edit|read|write|search|delete|other|think):/.test(name);
}

/** Split ``"execute:xcodegen generate"`` into kind and title. */
function splitName(name: string): { kind: string; title: string } {
  const i = name.indexOf(":");
  if (i < 0) return { kind: "", title: name };
  return { kind: name.slice(0, i), title: name.slice(i + 1).trim() };
}

export function parseAcpCall(name: string, args: Record<string, unknown>): AcpCallView {
  const { kind } = splitName(name);
  const pick = (keys: string[]) => {
    for (const k of keys) {
      const v = args[k];
      if (typeof v === "string" && v.trim()) return v;
    }
    return "";
  };

  const command = pick(COMMAND_KEYS);
  const file = pick(FILE_KEYS);
  const summary = pick(["toolSummary", "tool_summary"]);

  const primary = command || file || pick(CONTENT_KEYS) || splitName(name).title;
  const isShell = kind === "execute" || (!!command && !file);

  const action =
    kind === "edit" ? "Edit file"
    : kind === "read" ? "Read file"
    : kind === "write" ? "Write file"
    : kind === "delete" ? "Delete file"
    : kind === "search" ? "Search"
    : kind === "execute" ? "Run command"
    : kind === "think" ? "Think"
    : "Tool call";

  const extra: Array<{ label: string; value: string }> = [];
  for (const [k, v] of Object.entries(args)) {
    if (MACHINE_FIELDS.has(k)) continue;
    if (COMMAND_KEYS.includes(k) || FILE_KEYS.includes(k)) continue;
    if (CONTENT_KEYS.includes(k)) continue;
    const text = typeof v === "string" ? v : JSON.stringify(v);
    if (text && text.length <= 200) extra.push({ label: k, value: text });
  }

  return { action, primary, summary, extra, isShell };
}

/**
 * Extract ``stdout`` / ``exit_code`` from agy's tool result.
 *
 * The string is usually a Python repr (single quotes, ``None`` / ``False``) rather than
 * JSON, so a JSON.parse with quote substitution is not reliable. Pull the two fields
 * out with targeted regexes instead and leave anything else untouched.
 */
export function parseAcpResult(result: string): { output: string; exitCode: number | null } {
  // Fast path: it may already be JSON.
  try {
    const v = JSON.parse(result);
    if (v && typeof v === "object" && !Array.isArray(v)) {
      const obj = v as Record<string, unknown>;
      const body = [obj.stdout, obj.output, obj.stderr].find(
        (v): v is string => typeof v === "string" && v.trim().length > 0,
      );
      return {
        output: body ?? "",
        exitCode: typeof obj.exit_code === "number" ? obj.exit_code : null,
      };
    }
  } catch {
    /* not JSON — Python repr below */
  }

  const exitMatch = result.match(/['"]exit_code['"]\s*:\s*(-?\d+)/);
  const exitCode = exitMatch ? parseInt(exitMatch[1], 10) : null;

  // stdout is a quoted value that may contain \n escapes; stop at the next top-level key.
  // agy has used both `stdout` and `output` for the payload.
  const outMatch = result.match(/['"](?:stdout|output)['"]\s*:\s*(['"])([\s\S]*?)\1\s*[,}]/);
  if (!outMatch) return { output: result, exitCode };

  const raw = outMatch[2];
  const output = raw
    .replace(/\\n/g, "\n")
    .replace(/\\r/g, "\r")
    .replace(/\\t/g, "\t")
    .replace(/\\'/g, "'")
    .replace(/\\"/g, '"');
  return { output, exitCode };
}

/**
 * Remove agy's own framing from a result: the "Command output:" banner and the
 * "Command exited with code N." trailer, wherever they appear in the string.
 */
export function trimOutputPreamble(text: string): string {
  return text
    .replace(/^Command output:\s*\n?/i, "")
    .replace(/\n?Command exited with code \d+\.?\s*$/i, "")
    .replace(/Command exited with code \d+\.?\s*\n?/gi, "")
    .replace(/Command output:\s*\n?/gi, "")
    .trimEnd();
}

/**
 * Drop the bookkeeping agy prepends to a result ("Created At: … / Completed At: …")
 * so the output pane starts at the first meaningful line. Timestamps stay available in
 * the raw result; they are not what the reader is looking for.
 */
export function trimOutputBookkeeping(text: string): string {
  return text
    .replace(/^(?:Created|Started) At:\s*\S+\s*\n?/i, "")
    .replace(/^Completed At:\s*\S+\s*\n?/im, "")
    .trimEnd();
}
