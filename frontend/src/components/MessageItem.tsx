import { splitReferences } from "../pages/workspaceReferences";
import { FileTypeIcon } from "./FileTypeIcon";
import { TurnStats } from "./TurnStats";
import { ToolVisualButton } from "./ToolVisualButton";
import { memoryGroup } from "../lib/memoryKind";
import { parseApproval, shouldCollapse } from "../lib/toolApproval";
import { terminalOutput } from "../lib/terminalOutput";
import { isResultError } from "../lib/turnActivity";
import { getToolCaption, toolDisplayName } from "../lib/toolSummary";
import { countTextUnits, formatCompactCount } from "../lib/textMetrics";
/**
 * MessageItem — Extracted, memoized message rendering for ChatPanel.
 *
 * Each message type is rendered by a dedicated React.memo component so that
 * streaming token updates (which only change the last assistant message)
 * do not trigger re-renders of all other messages in the conversation.
 *
 * This is the single most impactful optimization for scroll performance:
 * without memo, every text_delta SSE event re-renders the ENTIRE message
 * list, blocking the main thread and preventing requestAnimationFrame
 * (and thus scrollToBottom) from running smoothly.
 */
import { memo, useState, useEffect, useRef, type ReactNode } from "react";
import { useTranslation } from "react-i18next";
import {
  Camera, Keyboard, Monitor, MousePointer2,
  Terminal,
  FileText,
  Pencil,
  Search,
  Sparkles,
  Plug,
  Zap,
  Check,
  CheckCircle2,
  XCircle,
  AlertTriangle,
  ShieldAlert,
  MessageSquare,
  Loader2,
  Wrench,
  X,
  GitBranch,
  ClipboardCheck,
  BadgeCheck,
  ArrowUpRight,
  ChevronRight,
  Copy,
  RotateCcw,
  FolderOpen,
  Calendar,
} from "lucide-react";
import { TaskResultSummary } from "./TaskResultSummary";
import { RichMarkdown } from "./rich-content/RichMarkdown";
import type { WebCitations } from "./rich-content/webCitations";
import ToolResultRender from "./ToolResultRender";
import { markResultViewed, openTaskArtifact } from "../api/tasks";
import { SubAgentCard } from "./SubAgentCard";
import { cn } from "../lib/cn";

// ── Shared types ──────────────────────────────────────────────

/** A memory injected with a user turn. Legacy rows / SSE events carry a bare
 *  key string; normalise with `toMemoryReference` before rendering. */
export interface MemoryReference {
  key: string;
  summary?: string;
  memory_type?: string;
}

export function toMemoryReference(ref: MemoryReference | string): MemoryReference {
  return typeof ref === "string" ? { key: ref } : ref;
}

export interface ChatMessage {
  replyAnchor?: string;
  id: string;
  role: string;
  content: string;
  reasoning_content?: string;
  tool_calls?: unknown[];
  isStreaming?: boolean;
  stats?: {
    elapsed: number;
    model: string;
    tokens: number;
    iterations: number;
    totalPrompt?: number;
    totalCached?: number;
    totalCompletion?: number;
    totalConsumed?: number;
    lastPrompt?: number;
    lastCached?: number;
    lastCompletion?: number;
    toolCount?: number;
    changes?: import("../components/TurnStats").TurnChanges;
  };
  confirm_id?: string;
  tool_name?: string;
  tool_call_id?: string;
  args_summary?: string;
  confirmed?: boolean;
  origin?: { agent_name: string; display_name: string; sub_agent_id: string };
  options?: string[];
  input_answer?: string;
  input_multiple?: boolean;
  input_recommended?: string;
  input_header?: string;
  source?: "builtin" | "mcp";
  server_name?: string;
  images?: string[];
  lazy_images?: boolean;
  sub_agent_id?: string;
  sub_agent_name?: string;
  sub_agent_display?: string;
  sub_agent_error?: string;
  sub_agent_elapsed?: number;
  sub_agent_tokens?: number;
  sub_agent_iterations?: number;
  sub_agent_task?: string;
  sub_agent_model?: string;
  sub_agent_pipeline_run_id?: number | null;
  sub_agent_pipeline_step_id?: string | null;
  error_info?: {
    code: string;
    title: string;
    message?: string;
    action?: string;
    retryable?: boolean;
  };
  task_card?: {
    task_id: number;
    title: string;
    deadline?: string;
    project?: string;
  };
  memory_references?: MemoryReference[];
  task_result?: {
    task_id: number;
    title: string;
    status: string;
    result_summary?: string;
    warning_summary?: string;
    verification_status?: string;
    files?: string[];
    checks?: { passed: number; total: number };
  };
  retry_info?: {
    phase: "retrying" | "countdown" | "exhausted";
    message: string;
    attempt: number;
    max_attempts: number;
    remaining_seconds?: number;
    delay_seconds?: number;
  };
  bashStream?: string;
  toolVisual?: { messageId?: number; urls?: string[] };
  db_message_id?: number;
}

// ── Shared helpers ────────────────────────────────────────────


const TOOL_ICONS: Record<string, ReactNode> = {
  macos_capture: <Camera size={13} />,
  macos_observe: <Monitor size={13} />,
  macos_windows: <Monitor size={13} />,
  macos_key: <Keyboard size={13} />,
  macos_act: <MousePointer2 size={13} />,
  macos_click: <MousePointer2 size={13} />,
  task_update: <ClipboardCheck size={13} />,
  bash: <Terminal size={13} />,
  read: <FileText size={13} />,
  write: <Pencil size={13} />,
  edit: <Wrench size={13} />,
  glob: <Search size={13} />,
  grep: <Search size={13} />,
  skill: <Sparkles size={13} />,
};

function getToolIcon(name: string, isMcp: boolean): ReactNode {
  if (isMcp) return <Plug size={13} />;
  return TOOL_ICONS[name] || <Zap size={13} />;
}

// ── Callbacks type ────────────────────────────────────────────

interface MessageCallbacks {
  onPreviewImage?: (url: string) => void;
  onToolConfirm?: (confirmId: string, approved: boolean) => void;
  onUserInput?: (inputId: string, answer: string) => void;
  onBranch?: (messageId: string) => void;
  onToggle?: () => void;
}

// ── Individual memoized message components ────────────────────

/** Tool call + result pair (grouped) */
const ToolCallPairItem = memo(function ToolCallPairItem({
  callMsg,
  resultMsg,
  sessionId,
  onPreviewImage,
  onToggle,
}: {
  callMsg: ChatMessage;
  resultMsg: ChatMessage;
  sessionId?: string | null;
  onPreviewImage?: (url: string) => void;
  onToggle?: () => void;
}) {
  const { name, summary, described } = getToolCaption(callMsg.content);
  const isMcp = callMsg.source === "mcp";
  const displayName = isMcp
    ? name.replace(/^mcp__/, "").replace(/__/g, ": ")
    : toolDisplayName(name);
  const accentVar = isMcp ? "var(--accent-2)" : "var(--accent)";
  const resultText = resultMsg.content || "";
  const hasError = isResultError(resultText);

  return (
    <details
      className="mb-1.5 group rounded-lg"
      onToggle={(e) => { if (e.currentTarget.open) onToggle?.(); }}
    >
      <summary
        className={cn(
          "flex items-center gap-2 cursor-pointer py-1.5 px-2 -mx-2 text-xs select-none",
          "rounded-lg text-[var(--text-secondary)]",
          "hover:bg-[var(--bg-secondary)]/90 transition-colors",
          "list-none",
        )}
      >
        <span
          className="flex items-center justify-center w-4 h-4 rounded shrink-0 opacity-80"
          style={{ color: accentVar }}
        >
          {getToolIcon(name, isMcp)}
        </span>
        <span className="font-medium text-[var(--text-secondary)] group-hover:text-[var(--text-primary)] truncate">
          <span title={described ? `${summary} · ${name}` : name}>{described ? summary : displayName}</span>
        </span>
        {callMsg.server_name && (
          <span className="text-[10px] px-1.5 py-0.5 rounded bg-[var(--accent-2-bg)] text-[var(--accent-2)] shrink-0">
            MCP · {callMsg.server_name}
          </span>
        )}
        {described ? (
          <span className="hidden sm:block max-w-[28%] truncate font-mono text-[11px] text-[var(--text-tertiary)]" title={name}>
            {displayName}
          </span>
        ) : summary && (
          <span className="text-[var(--text-tertiary)] text-[11px] font-mono truncate flex-1 min-w-0" title={summary}>
            {summary}
          </span>
        )}
        <span className="ml-auto flex items-center gap-1.5 shrink-0">
          {resultMsg.toolVisual && (
            <ToolVisualButton visual={resultMsg.toolVisual} sessionId={sessionId} />
          )}
          {hasError ? (
            <XCircle size={12} className="text-[var(--danger)]" />
          ) : (
            <CheckCircle2 size={12} className="text-[var(--success)] opacity-75" />
          )}
          <ChevronRight
            size={12}
            className="text-[var(--text-tertiary)] transition-transform group-open:rotate-90"
          />
        </span>
      </summary>

      <div className="mt-1 ml-2 pl-3 border-l border-[var(--border)]">
        <ToolResultRender
          name={name}
          argsJson={callMsg.content}
          result={resultMsg.content}
          images={resultMsg.images}
          onPreviewImage={onPreviewImage}
          accentVar={accentVar}
        />
      </div>
    </details>
  );
});

/** Standalone tool_call (no matched result yet — streaming) */
const ToolCallItem = memo(function ToolCallItem({
  msg,
  onToggle,
}: {
  msg: ChatMessage;
  onToggle?: () => void;
}) {
  const { name, summary, described } = getToolCaption(msg.content);
  const isMcp = msg.source === "mcp";
  const displayName = isMcp
    ? name.replace(/^mcp__/, "").replace(/__/g, ": ")
    : toolDisplayName(name);
  const accentVar = isMcp ? "var(--accent-2)" : "var(--accent)";
  const bashStream = msg.bashStream;
  const { t } = useTranslation();
  const isBashStreaming = name === "bash" && Boolean(bashStream);
  const [userCollapsed, setUserCollapsed] = useState(false);

  return (
    <details
      className="mb-1.5 group rounded-lg"
      open={isBashStreaming && !userCollapsed ? true : undefined}
      onToggle={(e) => {
        if (isBashStreaming && !e.currentTarget.open) setUserCollapsed(true);
        else if (e.currentTarget.open) {
          setUserCollapsed(false);
          onToggle?.();
        }
      }}
    >
      <summary className="flex items-center gap-2 cursor-pointer py-1.5 px-2 -mx-2 text-xs select-none list-none rounded-lg text-[var(--text-secondary)] hover:bg-[var(--bg-secondary)]/90 transition-colors">
        <span
          className="flex items-center justify-center w-4 h-4 rounded shrink-0 opacity-85"
          style={{ color: accentVar }}
        >
          {getToolIcon(name, isMcp)}
        </span>
        <span className={cn("font-medium truncate", msg.isStreaming && "agent-shimmer-text")}>
          <span title={described ? `${summary} · ${name}` : name}>{described ? summary : displayName}</span>
        </span>
        {msg.server_name && (
          <span className="text-[10px] px-1.5 py-0.5 rounded bg-[var(--accent-2-bg)] text-[var(--accent-2)] shrink-0">
            MCP · {msg.server_name}
          </span>
        )}
        {described ? (
          <span className="hidden sm:block max-w-[28%] truncate font-mono text-[11px] text-[var(--text-tertiary)]" title={name}>
            {displayName}
          </span>
        ) : summary && (
          <span className="text-[var(--text-tertiary)] text-[11px] font-mono truncate flex-1 min-w-0" title={summary}>
            {summary}
          </span>
        )}
        <span className="ml-auto flex items-center gap-1.5 shrink-0">
          {msg.isStreaming ? <Loader2 size={12} className="animate-spin text-[var(--brand)]" /> : t("chatPanel.noResult")}
          <ChevronRight
            size={12}
            className="text-[var(--text-tertiary)] transition-transform group-open:rotate-90"
          />
        </span>
      </summary>
      {isBashStreaming && bashStream && (
        <div className="mt-1 ml-2 pl-3 border-l border-[var(--border)]">
          <div className="p-2.5 rounded-lg bg-[var(--code-bg)] border border-[var(--code-border)]">
            <pre className="whitespace-pre-wrap font-mono text-[11px] text-[var(--text-primary)] leading-relaxed m-0 max-h-64 overflow-y-auto">
              {terminalOutput(bashStream)}
            </pre>
          </div>
        </div>
      )}
    </details>
  );
});

/** Thinking / reasoning block */
const ThinkingItem = memo(function ThinkingItem({
  msg,
  onToggle,
}: {
  msg: ChatMessage;
  onToggle?: () => void;
}) {
  const { t } = useTranslation();
  const metrics = countTextUnits(msg.content || "");
  const countLabel = metrics.count > 0
    ? t(
        metrics.kind === "chars"
          ? "chatPanel.thinkingChars"
          : metrics.count === 1
            ? "chatPanel.thinkingWord"
            : "chatPanel.thinkingWords",
        { count: formatCompactCount(metrics.count) },
      )
    : "";
  return (
    <details
      className="mb-1.5 group rounded-lg"
      onToggle={(e) => { if (e.currentTarget.open) onToggle?.(); }}
    >
      <summary className="cursor-pointer py-1.5 px-2 -mx-2 text-xs rounded-lg select-none list-none hover:bg-[var(--bg-secondary)]/90 transition-colors text-[var(--text-secondary)] flex items-center gap-2">
        {msg.isStreaming ? (
          <Loader2 size={12} className="animate-spin text-[var(--text-tertiary)] shrink-0" />
        ) : (
          <Sparkles size={12} className="text-[var(--text-tertiary)] shrink-0" />
        )}
        <span className={cn("font-medium", msg.isStreaming && "agent-shimmer-text")}>
          {msg.isStreaming ? t("chatPanel.thinking") : t("chatPanel.thoughtProcess")}
        </span>
        {countLabel && (
          <span className="text-[11px] text-[var(--text-tertiary)] tabular-nums">
            · {countLabel}
          </span>
        )}
        <ChevronRight
          size={12}
          className="ml-auto text-[var(--text-tertiary)] transition-transform group-open:rotate-90 shrink-0"
        />
      </summary>
      <div className="mt-1 ml-2 pl-3 py-1 border-l border-[var(--border)] max-h-72 overflow-y-auto">
        <pre className="whitespace-pre-wrap font-sans text-[12.5px] leading-relaxed text-[var(--text-secondary)] m-0 bg-transparent! p-0! border-0!">
          {msg.content}
        </pre>
      </div>
    </details>
  );
});

/** Context compression card */
const CompressItem = memo(function CompressItem({ msg }: { msg: ChatMessage }) {
  const { t } = useTranslation();
  return (
    <div className="mb-3 flex justify-center">
      <div className="w-full max-w-2xl rounded-lg border border-[var(--border)] bg-[var(--bg-tertiary)] overflow-hidden text-xs">
        <div className="flex items-center gap-1.5 px-3 py-1.5 text-[var(--text-tertiary)]">
          {msg.isStreaming ? (
            <Loader2 size={11} className="animate-spin" />
          ) : (
            <CheckCircle2 size={11} />
          )}
          <span>{t("chat.contextCompression", "上下文压缩")}</span>
        </div>
        {msg.content && (
          <div className="px-3 pb-2 pt-1 text-[var(--text-secondary)] whitespace-pre-wrap leading-relaxed opacity-80">
            {msg.content}
          </div>
        )}
      </div>
    </div>
  );
});

/** Notice / info pill */
const NoticeItem = memo(function NoticeItem({ msg }: { msg: ChatMessage }) {
  return (
    <div className="mb-3 ml-3">
      <div className="inline-flex items-center gap-2 px-3 py-1.5 rounded-full text-xs bg-[var(--warning-bg)] border border-[var(--warning-border)] text-[var(--warning)]">
        <AlertTriangle size={12} />
        {msg.content}
      </div>
    </div>
  );
});

/** "from <sub-agent>" label for confirm / question cards that a synchronous
 *  sub-agent bubbled up to the parent conversation. Renders nothing for the
 *  main agent. */
const OriginBadge = memo(function OriginBadge({ origin }: { origin?: ChatMessage["origin"] }) {
  const { t } = useTranslation();
  if (!origin?.display_name) return null;
  return (
    <span
      className="shrink-0 inline-flex items-center gap-1 px-1.5 py-0.5 rounded text-[10px] font-medium bg-[var(--brand-bg)] text-[var(--brand)] border border-[var(--brand-border)]"
      title={origin.sub_agent_id ? `${origin.agent_name} · ${origin.sub_agent_id}` : origin.agent_name}
    >
      <GitBranch size={10} />
      {t("chatPanel.fromSubAgent", { name: origin.display_name })}
    </span>
  );
});

/** Tool confirmation request */
const ToolConfirmItem = memo(function ToolConfirmItem({
  msg,
  onToolConfirm,
}: {
  msg: ChatMessage;
  onToolConfirm?: (confirmId: string, approved: boolean) => void;
}) {
  const { t, i18n } = useTranslation();
  const [expanded, setExpanded] = useState(false);
  const [showDetails, setShowDetails] = useState(false);
  if (!msg.confirm_id) return null;
  const resolved = msg.confirmed !== undefined;

  // Surface the command itself; the raw payload's bookkeeping stays out of the way.
  const view = parseApproval(msg.tool_name, msg.args_summary, i18n.language);
  const agent = msg.origin?.display_name || msg.tool_name;
  const heading = view.action || t("toolResult.tool");
  const long = shouldCollapse(view.detail);
  const detail = long && !expanded ? `${view.detail.slice(0, 160)}…` : view.detail;

  return (
    <div className="mb-3 ml-3">
      <div
        className={cn(
          "px-4 py-3 rounded-xl text-sm bg-[var(--bg-secondary)] border border-[var(--border)]",
        )}
        style={{
          borderLeft: resolved
            ? `3px solid ${msg.confirmed ? "var(--success)" : "var(--danger)"}`
            : "3px solid var(--warning)",
        }}
      >
        <div className="flex items-center gap-2 mb-2">
          {resolved ? (
            msg.confirmed ? (
              <Check size={14} className="text-[var(--success)] shrink-0" />
            ) : (
              <X size={14} className="text-[var(--danger)] shrink-0" />
            )
          ) : (
            <ShieldAlert size={14} className="text-[var(--warning)] shrink-0" />
          )}
          <span className="text-[13px] text-[var(--text-primary)]">
            <span className="font-medium">{agent}</span>
            <span className="text-[var(--text-secondary)]"> · {heading}</span>
          </span>
          <OriginBadge origin={msg.origin} />
          {resolved && (
            <span
              className={cn(
                "text-xs flex items-center gap-1 ml-auto shrink-0",
                msg.confirmed ? "text-[var(--success)]" : "text-[var(--danger)]",
              )}
            >
              {msg.confirmed
                ? t("chatPanel.approvalAllowed")
                : t("chatPanel.approvalDenied")}
            </span>
          )}
        </div>

        {detail && (
          <pre
            className={cn(
              "text-[12px] mb-2 whitespace-pre-wrap break-all font-mono m-0 border-0!",
              "rounded-lg px-3 py-2 bg-[var(--bg-tertiary)] text-[var(--text-primary)]",
            )}
          >
            {detail}
          </pre>
        )}

        {(long || view.extra.length > 0) && (
          <div className="flex items-center gap-3 mb-2 text-[11px]">
            {long && (
              <button
                onClick={() => setExpanded((v) => !v)}
                className="text-[var(--brand)] hover:underline"
              >
                {expanded ? t("chatPanel.approvalCollapse") : t("chatPanel.approvalExpand")}
              </button>
            )}
            {view.extra.length > 0 && (
              <button
                onClick={() => setShowDetails((v) => !v)}
                className="text-[var(--text-tertiary)] hover:text-[var(--text-secondary)] hover:underline"
              >
                {showDetails ? t("chatPanel.approvalHideDetails") : t("chatPanel.approvalDetails")}
              </button>
            )}
          </div>
        )}

        {showDetails && view.extra.length > 0 && (
          <dl className="mb-2 grid grid-cols-[auto_1fr] gap-x-3 gap-y-1 text-[11px]">
            {view.extra.map((item) => (
              <div key={item.label} className="contents">
                <dt className="text-[var(--text-tertiary)]">{item.label}</dt>
                <dd className="font-mono text-[var(--text-secondary)] break-all">{item.value}</dd>
              </div>
            ))}
          </dl>
        )}

        {!resolved && onToolConfirm && (
          <>
            <div className="flex gap-2 mt-2">
              <button
                onClick={() => onToolConfirm(msg.confirm_id!, true)}
                className="px-3 py-1.5 rounded-md text-xs font-medium bg-[var(--success-bg)] text-[var(--success)] border border-[var(--success-border)] hover:bg-[var(--success)] hover:text-white transition-colors flex items-center gap-1"
              >
                <Check size={12} /> {t("chatPanel.approvalAllow")}
              </button>
              <button
                onClick={() => onToolConfirm(msg.confirm_id!, false)}
                className="px-3 py-1.5 rounded-md text-xs font-medium bg-[var(--danger-bg)] text-[var(--danger)] border border-[var(--danger-border)] hover:bg-[var(--danger)] hover:text-white transition-colors flex items-center gap-1"
              >
                <X size={12} /> {t("chatPanel.approvalDeny")}
              </button>
            </div>
            {msg.tool_name === "antigravity_delegate" && (
              <p className="mt-1.5 text-[10px] text-[var(--text-tertiary)]">
                {t("chatPanel.approvalRememberHint")}
              </p>
            )}
          </>
        )}
      </div>
    </div>
  );
});

/** User input request */
const UserInputItem = memo(function UserInputItem({
  msg,
  onUserInput,
}: {
  msg: ChatMessage;
  onUserInput?: (inputId: string, answer: string) => void;
}) {
  const { t } = useTranslation();
  if (!msg.confirm_id) return null;
  const resolved = msg.confirmed !== undefined;
  const options = msg.options;
  const answer = msg.input_answer;
  const multiple = msg.input_multiple === true;
  const header = msg.input_header;
  const recommended = msg.input_recommended;
  // Multi-select answers arrive as the chosen options joined by ", "
  const multiAnswers =
    multiple && answer ? answer.split(/,\s*/).map((s) => s.trim()) : null;
  return (
    <div className="mb-3 ml-3">
      <div
        className="px-4 py-3 rounded-xl text-sm bg-[var(--bg-secondary)] border border-[var(--border)]"
        style={{
          borderLeft: resolved
            ? "3px solid var(--success)"
            : "3px solid var(--accent)",
        }}
      >
        {(header || msg.origin) && (
          <div className="flex items-center gap-2 mb-1.5">
            {header && (
              <span className="text-[11px] font-semibold uppercase tracking-wide text-[var(--text-tertiary)]">
                {header}
              </span>
            )}
            <OriginBadge origin={msg.origin} />
          </div>
        )}
        {/* Question stays visible after answering — never overwritten */}
        <div className="flex items-start gap-2">
          <MessageSquare size={14} className="text-[var(--accent)] mt-0.5 shrink-0" />
          <span className="font-medium text-[var(--text-primary)] leading-5">
            {msg.content}
          </span>
          {multiple && (
            <span className="shrink-0 mt-0.5 px-1.5 py-0.5 rounded text-[10px] font-medium bg-[var(--brand-bg)] text-[var(--brand)] border border-[var(--brand-border)]">
              {t("chatPanel.multiSelectHint")}
            </span>
          )}
        </div>
        {resolved ? (
          <div className="mt-2.5 pt-2 border-t border-[var(--border)]">
            <div className="flex items-start gap-1.5 text-xs">
              <Check size={13} className="text-[var(--success)] shrink-0 mt-0.5" />
              <span className="text-[var(--text-secondary)] shrink-0">
                {t("chatPanel.answeredLabel")}
              </span>
              <span className="font-medium text-[var(--text-primary)] break-all">
                {answer ?? msg.content}
              </span>
            </div>
            {options && options.length > 0 && (
              <div className="flex flex-wrap gap-1.5 mt-2">
                {options.map((opt, i) => {
                  const chosen = multiAnswers
                    ? multiAnswers.includes(opt)
                    : answer === opt;
                  return (
                    <span
                      key={i}
                      className={
                        chosen
                          ? "px-2 py-0.5 rounded-md text-xs font-medium text-[var(--success)] border border-[var(--success)]/40 bg-[var(--bg-tertiary)]"
                          : "px-2 py-0.5 rounded-md text-xs text-[var(--text-tertiary)] border border-[var(--border)] opacity-60"
                      }
                    >
                      {chosen ? `✓ ${opt}` : opt}
                    </span>
                  );
                })}
              </div>
            )}
          </div>
        ) : (
          <>
            {onUserInput && options && options.length > 0 && (
              <UserInputOptions
                options={options}
                inputId={msg.confirm_id}
                onSubmit={onUserInput}
                multiple={multiple}
                recommended={recommended}
              />
            )}
            {onUserInput && (!options || options.length === 0) && (
              <UserInputField inputId={msg.confirm_id} onSubmit={onUserInput} />
            )}
          </>
        )}
      </div>
    </div>
  );
});

/** Error message */
const ErrorItem = memo(function ErrorItem({
  msg,
  onRetry,
}: {
  msg: ChatMessage;
  onRetry?: () => void;
}) {
  const { t } = useTranslation();
  const info = msg.error_info;
  return (
    <div className="mb-3">
      <div className="flex items-start gap-3 px-4 py-3 rounded-xl text-sm bg-[var(--danger-bg)] border border-[var(--danger-border)] text-[var(--danger)]">
        <AlertTriangle size={16} className="mt-0.5 shrink-0" />
        <div className="min-w-0 flex-1">
          <div className="font-semibold">{info?.title || "请求失败"}</div>
          <div className="mt-1 whitespace-pre-wrap break-words text-[var(--text-primary)]">
            {info?.message || msg.content}
          </div>
          {info?.action ? (
            <div className="mt-2 text-xs leading-5 text-[var(--text-secondary)]">{info.action}</div>
          ) : null}
          {onRetry && info?.retryable !== false && (
            <button
              type="button"
              onClick={onRetry}
              className="mt-2 inline-flex items-center gap-1.5 px-2.5 py-1 rounded-md text-xs font-medium bg-[var(--bg-secondary)] border border-[var(--border)] text-[var(--text-primary)] hover:border-[var(--brand)] transition-colors"
            >
              <RotateCcw size={12} />
              {t("common.retry", "Retry")}
            </button>
          )}
        </div>
      </div>
    </div>
  );
});

function openTasksPanel() {
  window.dispatchEvent(
    new CustomEvent("crab:command-palette-action", { detail: { type: "open_tasks" } }),
  );
}

/** Trusted work system: compact "task accepted" card */
const TaskCardItem = memo(function TaskCardItem({ msg }: { msg: ChatMessage }) {
  const card = msg.task_card;
  if (!card) return <NoticeItem msg={{ ...msg, role: "notice" }} />;
  return (
    <div className="my-3">
      <div className="rounded-xl border border-[var(--border)] bg-[var(--bg-elevated)] shadow-[var(--shadow-sm)] px-3.5 py-2.5">
        <div className="flex items-center gap-2 min-w-0">
          <span className="inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[11px] font-medium bg-[var(--brand-bg)] text-[var(--brand)] shrink-0">
            <ClipboardCheck size={11} />
            已接手
          </span>
          <span className="text-[13px] font-medium text-[var(--text-primary)] truncate flex-1 min-w-0">
            {card.title}
          </span>
          <button
            type="button"
            onClick={openTasksPanel}
            className="inline-flex items-center gap-0.5 text-[11px] text-[var(--text-tertiary)] hover:text-[var(--text-primary)] transition-colors shrink-0"
          >
            任务面板
            <ArrowUpRight size={11} />
          </button>
        </div>
        {(card.project || card.deadline) && (
          <div className="mt-1.5 text-[11.5px] text-[var(--text-tertiary)] flex items-center gap-3 flex-wrap">
            {card.project ? (
              <span className="inline-flex items-center gap-1">
                <FolderOpen size={11} />
                {card.project}
              </span>
            ) : null}
            {card.deadline ? (
              <span className="inline-flex items-center gap-1 tabular-nums">
                <Calendar size={11} />
                {card.deadline}
              </span>
            ) : null}
          </div>
        )}
      </div>
    </div>
  );
});

/** Short type badge for a memory: convention / decision / preference / lesson. */
function memoryKind(ref: MemoryReference, t: (key: string) => string): { label: string; cls: string } {
  const group = memoryGroup(ref);
  const key = ref.key;
  // Category is embedded in the key prefix for team memories.
  const isConvention = key.startsWith("convention:") || key.startsWith("tech_stack:");
  const isDecision = key.startsWith("decision:");

  if (isConvention) return { label: t("chat.memoryKind.convention"), cls: "bg-sky-500/15 text-sky-600 dark:text-sky-400" };
  if (isDecision) return { label: t("chat.memoryKind.decision"), cls: "bg-violet-500/15 text-violet-600 dark:text-violet-400" };
  if (group === "agent_lesson") return { label: t("chat.memoryKind.lesson"), cls: "bg-amber-500/15 text-amber-600 dark:text-amber-400" };
  if (group === "project") {
    return { label: t("chat.memoryKind.knowledge"), cls: "bg-sky-500/15 text-sky-600 dark:text-sky-400" };
  }
  return { label: t("chat.memoryKind.preference"), cls: "bg-emerald-500/15 text-emerald-600 dark:text-emerald-400" };
}

function MemoryReferenceChip({ ref, t }: { ref: MemoryReference; t: (key: string) => string }) {
  const kind = memoryKind(ref, t);
  const summary = ref.summary?.trim() ?? "";
  // One line only: the digest when we have one, otherwise the key itself.
  // The key (a technical identifier) is kept out of the visible row and is
  // reachable via tooltip only when it is not already what is shown.
  const title = summary || ref.key.split(":").pop()?.replace(/[-_]+/g, " ") || ref.key;
  return (
    <li className="flex items-center gap-2 rounded-md bg-[var(--bg-secondary)] px-2 py-1.5" title={ref.key}>
      <span
        className={cn(
          "inline-flex shrink-0 items-center rounded px-1.5 py-px text-[10px] font-medium leading-4",
          kind.cls,
        )}
      >
        {kind.label}
      </span>
      <a href={`#/memory?key=${encodeURIComponent(ref.key)}`} className="min-w-0 flex-1 truncate text-[var(--text-secondary)] hover:text-[var(--brand)] hover:underline" title={`${summary || ref.key} · ${t("memory.title")}`}>
        {title}
      </a>
    </li>
  );
}

function MemoryReferencesItem({ msg }: { msg: ChatMessage }) {
  const { t } = useTranslation();
  const refs = msg.memory_references?.map(toMemoryReference);
  if (!refs?.length) return null;
  return (
    <details className="my-1 w-fit max-w-[min(100%,34rem)] px-1 py-1 text-xs text-[var(--text-muted)]">
      <summary className="cursor-pointer select-none hover:text-[var(--brand)] focus-visible:outline-offset-2">{t("chat.memoryReferences", { count: refs.length })}</summary>
      <ul className="mt-2 space-y-1">
        {refs.map((ref, i) => (
          <MemoryReferenceChip key={`${i}-${ref.key}`} ref={ref} t={t} />
        ))}
      </ul>
    </details>
  );
}

/** Trusted work system: terminal result / failure card */
const TaskResultItem = memo(function TaskResultItem({ msg, onLocateReply }: { msg: ChatMessage; onLocateReply?: (id: string) => void }) {
  const { i18n } = useTranslation();
  const zh = i18n.language?.toLowerCase().startsWith("zh");
  const r = msg.task_result;
  // Seeing the result card in the conversation counts as having opened
  // the result — clears pet "new result" celebration (best-effort).
  useEffect(() => {
    if (r?.task_id) void markResultViewed(r.task_id).catch(() => {});
  }, [r?.task_id]);
  if (!r) return <NoticeItem msg={{ ...msg, role: "notice" }} />;

  const failed = r.status === "failed";
  const partial = r.status === "partial";
  const cancelled = r.status === "cancelled";
  const completed = r.status === "done" || r.status === "completed";
  const hasWarning = Boolean(r.warning_summary);
  const tone = failed || cancelled
    ? { dot: "bg-[var(--danger)]", pill: "bg-[var(--danger-bg)] text-[var(--danger)]", label: cancelled ? (zh ? "任务已取消" : "Cancelled") : (zh ? "任务未完成" : "Failed") }
    : partial || hasWarning
      ? { dot: "bg-[var(--warning)]", pill: "bg-[var(--warning-bg)] text-[var(--warning)]", label: partial ? (zh ? "阶段性成果" : "Partial result") : (zh ? "成果含提示" : "Result with notes") }
      : completed
        ? { dot: "bg-[var(--success)]", pill: "bg-[var(--success-bg)] text-[var(--success)]", label: zh ? "成果已交付" : "Delivered" }
        : { dot: "bg-[var(--text-tertiary)]", pill: "bg-[var(--bg-secondary)] text-[var(--text-secondary)]", label: r.status || (zh ? "任务结果" : "Task result") };
  const verificationLabel = r.verification_status === "passed"
    ? (zh ? "验证通过" : "Verified")
    : r.verification_status === "failed" ? (zh ? "验证未通过" : "Verification failed")
    : r.verification_status === "partial" ? (zh ? "部分验证完成" : "Partially verified")
    : r.verification_status === "not_run" || r.verification_status === "unverified" || !r.verification_status
      ? (zh ? "尚未验证" : "Not verified")
      : r.verification_status;

  return (
    <section className="my-3.5 min-w-0 max-w-full rounded-2xl border border-[var(--border)] bg-[var(--bg-elevated)] shadow-[var(--shadow-sm)] px-4 py-3.5">
      {/* Compact status & meta row */}
      <div className="flex items-center gap-2 flex-wrap">
        <span className={cn("inline-flex items-center gap-1.5 px-2 py-0.5 rounded-full text-[11px] font-medium", tone.pill)}>
          <span className={cn("h-1.5 w-1.5 rounded-full shrink-0", tone.dot)} />
          {tone.label}
        </span>
        <span className="text-[11px] font-mono tabular-nums text-[var(--text-tertiary)]">
          #{r.task_id}
        </span>
        <span className="inline-flex items-center gap-1 text-[11px] text-[var(--text-tertiary)]">
          <BadgeCheck
            size={12}
            className={r.verification_status === "passed" ? "text-[var(--success)]" : "opacity-70"}
          />
          {verificationLabel}
        </span>
        {r.checks && <span className="text-[11px] tabular-nums text-[var(--text-tertiary)]">{zh ? `检查 ${r.checks.passed}/${r.checks.total}` : `Checks ${r.checks.passed}/${r.checks.total}`}</span>}
        <button
          type="button"
          onClick={openTasksPanel}
          className="ml-auto inline-flex items-center gap-0.5 px-1.5 py-0.5 rounded-md text-[11px] text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)] transition-colors"
        >
          {zh ? "任务面板" : "Tasks"}
          <ArrowUpRight size={11} />
        </button>
      </div>

      {/* Title & summary */}
      <h3 className="mt-2 [overflow-wrap:anywhere] text-[14px] font-semibold leading-5 text-[var(--text-primary)]">
        {r.title || (zh ? "任务结果" : "Task result")}
      </h3>
      {msg.replyAnchor && onLocateReply ? (
        <button type="button" className="mt-1.5 inline-flex items-center gap-1 rounded py-1 text-xs font-medium text-[var(--brand)] hover:underline focus-visible:outline-offset-2"
          onClick={() => onLocateReply(msg.replyAnchor!)}>
          <ArrowUpRight size={13} aria-hidden />{zh ? "定位原文" : "Go to reply"}
        </button>
      ) : r.result_summary && r.result_summary.trim() !== r.title?.trim() && (
        <TaskResultSummary text={r.result_summary} title={r.title} />
      )}

      {/* Deliverable files */}
      {r.files && r.files.length > 0 ? (
        <div className="mt-2.5 flex flex-wrap items-center gap-1.5">
          <span className="mr-1 text-[11px] font-medium text-[var(--text-tertiary)]">{zh ? "交付文件" : "Files"} · {r.files.length}</span>
          {r.files.map((f, i) => (
            <button
              key={`${f}-${i}`}
              type="button"
              onClick={(e) => {
                e.stopPropagation();
                void openTaskArtifact(r.task_id, f).catch(() => {});
              }}
              title={zh ? `在系统中打开：${f}` : `Open in system: ${f}`}
              className="group inline-flex items-center gap-1.5 max-w-full rounded-lg border border-[var(--border)] bg-[var(--bg-secondary)]/85 px-2.5 py-1.5 text-left text-xs text-[var(--text-secondary)] hover:text-[var(--text-primary)] hover:border-[var(--border-strong)] hover:bg-[var(--bg-tertiary)]/70 transition-colors"
            >
              <FileText size={12} className="shrink-0 text-[var(--brand)]" />
              <span className="truncate max-w-[260px] font-mono text-[11.5px]">{f}</span>
              <ArrowUpRight size={11} className="shrink-0 opacity-50 group-hover:opacity-100 transition-opacity" />
            </button>
          ))}
        </div>
      ) : null}

      {/* Calm subtle warning note */}
      {r.warning_summary ? (
        <div className="mt-2.5 flex items-start gap-2 rounded-r-lg border-l-2 border-[var(--warning)] bg-[var(--warning-bg)]/55 px-2.5 py-1.5 text-xs leading-5 text-[var(--text-secondary)]">
          <AlertTriangle size={13} className="mt-0.5 shrink-0 text-[var(--warning)]" />
          <span className="min-w-0 flex-1 break-words">{r.warning_summary}</span>
        </div>
      ) : null}
    </section>
  );
});

/** Retry indicator */
const RetryItem = memo(function RetryItem({ msg }: { msg: ChatMessage }) {
  if (!msg.retry_info) return null;
  const ri = msg.retry_info;
  const isCountdown = ri.phase === "countdown";
  const remaining = ri.remaining_seconds ?? 0;
  const totalDelay = ri.delay_seconds ?? 0;
  const progress = totalDelay > 0 ? ((totalDelay - remaining) / totalDelay) * 100 : 0;

  return (
    <div className="mb-3">
      <div className="flex items-center gap-3 px-4 py-3 rounded-xl text-sm bg-[var(--warning-bg,rgba(245,158,11,0.08))] border border-[var(--warning-border,rgba(245,158,11,0.2))] text-[var(--warning-text,#f59e0b)]">
        <Loader2 size={14} className="shrink-0 animate-spin" />
        <div className="flex-1 min-w-0">
          <div className="flex items-center gap-2 flex-wrap">
            <span className="font-medium">{ri.message}</span>
            {!isCountdown && ri.delay_seconds ? (
              <span className="text-xs opacity-80">
                {ri.delay_seconds.toFixed(0)}秒后重试（第{ri.attempt}/{ri.max_attempts}次）
              </span>
            ) : null}
            {isCountdown ? (
              <span className="text-xs opacity-80">
                {remaining}秒后重试（第{ri.attempt}/{ri.max_attempts}次）
              </span>
            ) : null}
          </div>
          {totalDelay > 0 ? (
            <div className="mt-1.5 h-1 rounded-full bg-[var(--border)] overflow-hidden">
              <div
                className="h-full rounded-full bg-[var(--warning-text,#f59e0b)] transition-all duration-1000 ease-linear"
                style={{ width: `${progress}%` }}
              />
            </div>
          ) : null}
        </div>
      </div>
    </div>
  );
});

/** Screenshot */
const ScreenshotItem = memo(function ScreenshotItem({
  msg,
  onPreviewImage,
}: {
  msg: ChatMessage;
  onPreviewImage?: (url: string) => void;
}) {
  return (
    <div className="mb-3 ml-3 flex flex-wrap gap-2">
      {msg.lazy_images && (
        <div className="w-[1024px] max-w-full h-[400px] rounded-lg border border-[var(--border)] flex items-center justify-center text-xs text-[var(--text-secondary)] animate-pulse">
          <div className="flex items-center gap-2">
            <Loader2 size={14} className="animate-spin" />
            <span>Loading image…</span>
          </div>
        </div>
      )}
      {msg.images?.map((img, idx) => (
        <img
          loading="lazy"
          key={idx}
          src={img}
          alt="Generated image"
          className="max-w-full max-h-[400px] rounded-lg object-contain cursor-pointer border border-[var(--border)] hover:border-[var(--brand-border)] transition-colors"
          onClick={() => onPreviewImage?.(img)}
          onError={(e) => { e.currentTarget.style.display = "none"; }}
        />
      ))}
    </div>
  );
});

/** User message — memoized so streaming tokens on assistant messages
 *  don't needlessly re-render past user bubbles. */
const UserMessageItem = memo(function UserMessageItem({
  msg,
  onPreviewImage,
  onBranch,
  onEditMessage,
  replaying,
}: {
  msg: ChatMessage;
  onPreviewImage?: (url: string) => void;
  onBranch?: (messageId: string) => void;
  onEditMessage?: (content: string) => void;
  replaying?: boolean;
}) {
  const { text, references } = splitReferences(msg.content);
  const { t } = useTranslation();
  const [copied, setCopied] = useState(false);

  const handleCopy = async () => {
    if (!msg.content) return;
    try {
      await navigator.clipboard.writeText(msg.content);
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1500);
    } catch {
      // ignore
    }
  };

  return (
    <div data-question={msg.id} className="mb-4 group/msg relative flex flex-col items-end">
      <div className="chat-bubble-user relative">
        {msg.lazy_images && (
          <div className="w-[200px] h-[200px] rounded-lg border border-[var(--border)] flex items-center justify-center text-xs text-[var(--text-secondary)] animate-pulse mb-2">
            <div className="flex items-center gap-1.5">
              <Loader2 size={12} className="animate-spin" />
              <span>Loading image…</span>
            </div>
          </div>
        )}
        {msg.images && msg.images.length > 0 && (
          <div className="flex gap-2 mb-2 flex-wrap">
            {msg.images.map((img, idx) => (
              <img
                loading="lazy"
                key={idx}
                src={img}
                className="max-w-[200px] max-h-[200px] rounded-lg cursor-pointer object-contain"
                onClick={() => onPreviewImage?.(img)}
                alt=""
              />
            ))}
          </div>
        )}
        {references.length > 0 && <div className="flex flex-wrap gap-1.5 mb-1">
          {references.map(ref => <span key={ref.path} title={ref.path} className="inline-flex min-w-0 max-w-full items-center gap-1.5 rounded-md border border-[var(--border)] bg-[var(--bg-secondary)] px-2 py-1 text-xs">
            {ref.type === "directory" ? <FolderOpen size={14} /> : <FileTypeIcon name={ref.name} />}
            <span className="truncate">{ref.name}</span>
          </span>)}
        </div>}
        {text && <p className="whitespace-pre-wrap leading-relaxed text-[14px]">{text}</p>}
      </div>
      {!replaying && !msg.isStreaming && (
        <div className="mt-1 flex items-center gap-1 opacity-100 md:opacity-0 md:group-hover/msg:opacity-100 focus-within:opacity-100 transition-opacity">
          {msg.content && (
            <button
              type="button"
              onClick={handleCopy}
              title={t("common.copy", "Copy")}
              aria-label={t("common.copy", "Copy")}
              className="text-[11px] px-1.5 py-0.5 rounded flex items-center gap-1 text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-secondary)] transition-colors"
            >
              {copied ? <Check size={11} className="text-[var(--success)]" /> : <Copy size={11} />}
            </button>
          )}
          {onEditMessage && msg.content && (
            <button
              type="button"
              onClick={() => onEditMessage(msg.content)}
              title={t("common.edit", "Edit")}
              aria-label={t("common.edit", "Edit")}
              className="text-[11px] px-1.5 py-0.5 rounded flex items-center gap-1 text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-secondary)] transition-colors"
            >
              <Pencil size={11} />
            </button>
          )}
          {onBranch && msg.id.startsWith("db-") && (
            <button
              type="button"
              onClick={() => onBranch(msg.id)}
              title={t("chatPanel.branchFromHere")}
              className="text-[11px] px-1.5 py-0.5 rounded flex items-center gap-1 text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-secondary)] transition-colors"
            >
              <GitBranch size={11} />
              <span>{t("chatPanel.branch", "Branch")}</span>
            </button>
          )}
        </div>
      )}
    </div>
  );
});

/** Assistant message — the most performance-critical component because
 *  its content changes on every streaming token. Memoized so that when
 *  the LAST assistant message is streaming, all PREVIOUS messages are
 *  skipped by React's reconciler. */
const AssistantMessageItem = memo(function AssistantMessageItem({
  msg,
  citations,
  workspace,
  onPreviewImage,
  onRetry,
  onBranch,
  replaying,
  showActions = false,
}: {
  msg: ChatMessage;
  citations?: WebCitations;
  workspace?: string;
  onPreviewImage?: (url: string) => void;
  onRetry?: () => void;
  onBranch?: (messageId: string) => void;
  replaying?: boolean;
  showActions?: boolean;
}) {
  const { t } = useTranslation();
  const [copied, setCopied] = useState(false);

  const handleCopy = async () => {
    if (!msg.content) return;
    try {
      await navigator.clipboard.writeText(msg.content);
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1500);
    } catch {
      // ignore
    }
  };

  return (
    <div data-reply-id={msg.id} className="mb-5 group/msg relative flex justify-start rounded-lg">
      <div className="w-full min-w-0">
        <div className="markdown-body">
          <RichMarkdown
            isStreaming={msg.isStreaming}
            citations={citations}
            workspace={workspace}
            onPreviewImage={onPreviewImage}
          >
            {msg.content || ""}
          </RichMarkdown>
        </div>
        {showActions && !msg.isStreaming && !replaying && msg.content && (
          <div className="mt-1.5 flex items-center gap-1 opacity-100 md:opacity-0 md:group-hover/msg:opacity-100 focus-within:opacity-100 transition-opacity">
            <button
              type="button"
              onClick={handleCopy}
              title={t("common.copy", "Copy")}
              aria-label={t("common.copy", "Copy")}
              className="text-[11px] px-1.5 py-0.5 rounded flex items-center gap-1 text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-secondary)] transition-colors"
            >
              {copied ? (
                <>
                  <Check size={11} className="text-[var(--success)]" />
                  <span className="text-[var(--success)]">{t("common.copied", "Copied")}</span>
                </>
              ) : (
                <>
                  <Copy size={11} />
                  <span>{t("common.copy", "Copy")}</span>
                </>
              )}
            </button>
            {onRetry && (
              <button
                type="button"
                onClick={onRetry}
                title={t("common.retry", "Retry")}
                className="text-[11px] px-1.5 py-0.5 rounded flex items-center gap-1 text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-secondary)] transition-colors"
              >
                <RotateCcw size={11} />
                <span>{t("common.retry", "Retry")}</span>
              </button>
            )}
            {onBranch && msg.id.startsWith("db-") && (
              <button
                type="button"
                onClick={() => onBranch(msg.id)}
                title={t("chatPanel.branchFromHere")}
                className="text-[11px] px-1.5 py-0.5 rounded flex items-center gap-1 text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-secondary)] transition-colors"
              >
                <GitBranch size={11} />
                <span>{t("chatPanel.branch", "Branch")}</span>
              </button>
            )}
          </div>
        )}
      </div>
    </div>
  );
});

// ── UserInput helpers ─────────────────────────────────────────

function UserInputField({
  inputId,
  onSubmit,
  autoFocusInput = true,
}: {
  inputId: string;
  onSubmit: (id: string, answer: string) => void;
  /** false when embedded below option buttons — don't steal focus */
  autoFocusInput?: boolean;
}) {
  const { t } = useTranslation();
  const [value, setValue] = useState("");
  const isComposingRef = useRef(false);
  const submit = (answer?: string) => {
    const text = answer || value.trim();
    if (!text) return;
    onSubmit(inputId, text);
    setValue("");
  };
  return (
    <div className="flex gap-2 mt-2">
      <input
        type="text"
        value={value}
        onChange={(e) => setValue(e.target.value)}
        onCompositionStart={() => { isComposingRef.current = true; }}
        onCompositionEnd={() => { isComposingRef.current = false; }}
        onKeyDown={(e) => {
          if (e.key !== "Enter" || e.shiftKey) return;
          if (e.nativeEvent.isComposing || isComposingRef.current || e.nativeEvent.keyCode === 229) return;
          e.preventDefault();
          submit();
        }}
        placeholder={t("chatPanel.typeAnswer")}
        autoFocus={autoFocusInput}
        className="flex-1 h-8 px-3 text-xs rounded-md bg-[var(--bg-tertiary)] border border-[var(--border)] text-[var(--text-primary)] placeholder:text-[var(--text-tertiary)] focus:outline-none focus:border-[var(--brand)] focus:ring-2 focus:ring-[var(--brand)]/30"
      />
      <button
        onClick={() => submit()}
        disabled={!value.trim()}
        className="h-8 px-3 rounded-md text-xs font-medium bg-[var(--brand)] text-white disabled:opacity-40 hover:bg-[var(--brand-hover)] transition-colors"
      >
        Send
      </button>
    </div>
  );
}

function UserInputOptions({
  options,
  inputId,
  onSubmit,
  multiple = false,
  recommended,
}: {
  options: string[];
  inputId: string;
  onSubmit: (id: string, answer: string) => void;
  /** true → checkbox rows with a confirm button; false → radio rows, click to submit */
  multiple?: boolean;
  /** The agent's suggested option. Rendered first and highlighted so the user
   *  can accept the suggestion in one click. */
  recommended?: string;
}) {
  const { t } = useTranslation();
  const [selected, setSelected] = useState<Set<number>>(new Set());
  // Recommended option first; the rest keep their original order. Index-based
  // state below refers to this display order.
  const ordered = recommended && options.includes(recommended) && options[0] !== recommended
    ? [recommended, ...options.filter((o) => o !== recommended)]
    : options;
  const toggle = (i: number) => {
    setSelected((prev) => {
      const next = new Set(prev);
      if (next.has(i)) next.delete(i);
      else next.add(i);
      return next;
    });
  };
  const submitMulti = () => {
    if (selected.size === 0) return;
    const chosen = Array.from(selected)
      .sort((a, b) => a - b)
      .map((i) => ordered[i])
      .join(", ");
    onSubmit(inputId, chosen);
  };
  return (
    <div className="mt-2.5 space-y-1.5">
      {ordered.map((opt, i) => {
        const checked = selected.has(i);
        const isRecommended = opt === recommended;
        return (
          <button
            key={i}
            onClick={() => (multiple ? toggle(i) : onSubmit(inputId, opt))}
            className={cn(
              "w-full flex items-center gap-2.5 px-3 py-2 rounded-lg text-xs text-left text-[var(--text-primary)] transition-colors",
              isRecommended
                ? "bg-[var(--brand-bg)] border border-[var(--brand)] hover:bg-[var(--brand-bg)]"
                : "bg-[var(--bg-tertiary)] border border-[var(--border)] hover:border-[var(--brand)] hover:bg-[var(--brand-bg)]",
            )}
          >
            {multiple ? (
              <span
                className={
                  checked
                    ? "w-3.5 h-3.5 rounded-sm border border-[var(--brand)] bg-[var(--brand)] shrink-0 flex items-center justify-center"
                    : "w-3.5 h-3.5 rounded-sm border border-[var(--border)] bg-[var(--bg-secondary)] shrink-0"
                }
              >
                {checked && <Check size={10} className="text-white" strokeWidth={3} />}
              </span>
            ) : (
              <span className="w-3.5 h-3.5 rounded-full border border-[var(--border)] bg-[var(--bg-secondary)] shrink-0" />
            )}
            <span className="flex-1">{opt}</span>
            {isRecommended && (
              <span className="shrink-0 px-1.5 py-0.5 rounded text-[10px] font-medium bg-[var(--brand)] text-white">
                {t("chatPanel.recommendedTag")}
              </span>
            )}
          </button>
        );
      })}
      {multiple && (
        <button
          onClick={submitMulti}
          disabled={selected.size === 0}
          className="w-full h-8 rounded-lg text-xs font-medium bg-[var(--brand)] text-white disabled:opacity-40 hover:bg-[var(--brand-hover)] transition-colors"
        >
          {t("chatPanel.confirmMulti")} ({selected.size})
        </button>
      )}
      <div className="pt-2.5 mt-2.5 border-t border-[var(--border)]">
        <div className="text-[11px] text-[var(--text-tertiary)] mb-1.5">
          {t("chatPanel.orCustomAnswer")}
        </div>
        <UserInputField inputId={inputId} onSubmit={onSubmit} autoFocusInput={false} />
      </div>
    </div>
  );
}

// ── Need useRef for UserInputField ────────────────────────────
// (already imported at top)

// ── Dispatcher ────────────────────────────────────────────────

export interface MessageItemProps extends MessageCallbacks {
  onLocateReply?: (id: string) => void;
  item: ChatMessage | [ChatMessage, ChatMessage] | ChatMessage[];
  citations?: WebCitations;
  sessionId?: string | null;
  workspace?: string;
  replaying?: boolean;
  activeSubAgentId?: string | null;
  getSubAgentContent?: (subId: string) => string;
  onSubAgentClick?: (subAgentId: string | null) => void;
  onRetry?: () => void;
  onEditMessage?: (content: string) => void;
  showAssistantActions?: boolean;
  onToggle?: () => void;
  liveTick?: number;
  showExecutionTree?: boolean;
  executionTreeToggle?: ReactNode;
}

/**
 * Single dispatcher component that renders one message or tool-call pair.
 * Memoized so that unchanged messages are skipped during streaming.
 *
 * React.memo does a shallow comparison of props. For `item`, we pass the
 * actual message object (or pair array), so React will skip re-render when
 * the reference is identical (which it is for all non-streaming messages,
 * since sseEventToMessages only creates new objects for changed messages).
 */
function MessageItemBase({
  item,
  onLocateReply,
  citations,
  sessionId,
  workspace,
  replaying,
  activeSubAgentId,
  getSubAgentContent,
  onSubAgentClick,
  onPreviewImage,
  onToolConfirm,
  onUserInput,
  onBranch,
  onRetry,
  onEditMessage,
  showAssistantActions,
  onToggle,
  liveTick,
  executionTreeToggle,
}: MessageItemProps) {
  void liveTick;
  // ── Tool call + result pair ──
  if (Array.isArray(item)) {
    const [callMsg, resultMsg] = item;
    return (
      <ToolCallPairItem
        callMsg={callMsg}
        resultMsg={resultMsg}
        sessionId={sessionId}
        onPreviewImage={onPreviewImage}
        onToggle={onToggle}
      />
    );
  }

  const msg = item;

  switch (msg.role) {
    case "thinking":
      return <ThinkingItem msg={msg} onToggle={onToggle} />;

    case "tool_call":
      return <ToolCallItem msg={msg} onToggle={onToggle} />;

    case "tool_result":
    case "workspace":
      return null;

    case "stats":
      return <TurnStats stats={msg.stats}>{executionTreeToggle}</TurnStats>;

    case "compress":
      return <CompressItem msg={msg} />;

    case "notice":
      return <NoticeItem msg={msg} />;

    case "tool_confirm":
      return <ToolConfirmItem msg={msg} onToolConfirm={onToolConfirm} />;

    case "user_input":
      return <UserInputItem msg={msg} onUserInput={onUserInput} />;

    case "sub_agent": {
      const completed = msg.sub_agent_elapsed !== undefined;
      const isActive = activeSubAgentId === msg.sub_agent_id;
      const liveContent = msg.sub_agent_id && getSubAgentContent
        ? getSubAgentContent(msg.sub_agent_id)
        : msg.content;
      return (
        <SubAgentCard
          agentId={msg.sub_agent_id}
          agentName={msg.sub_agent_name}
          agentDisplay={msg.sub_agent_display || msg.sub_agent_name}
          task={msg.sub_agent_task}
          model={msg.sub_agent_model}
          status={msg.sub_agent_error ? "error" : completed ? "completed" : "running"}
          iterations={msg.sub_agent_iterations}
          elapsed={msg.sub_agent_elapsed}
          tokens={msg.sub_agent_tokens}
          content={msg.sub_agent_error || (completed ? (liveContent && liveContent.includes("\n→ ") && !msg.content.includes("\n→ ") ? liveContent : msg.content) : liveContent || msg.content)}
          isActive={isActive}
          expanded={isActive}
          workspace={workspace}
          onPreviewImage={onPreviewImage}
          onToggleExpand={isActive ? () => onSubAgentClick?.(null) : undefined}
          onClick={() => {
            if (isActive) onSubAgentClick?.(null);
            else onSubAgentClick?.(msg.sub_agent_id ?? msg.id);
          }}
        />
      );
    }

    case "error":
      return <ErrorItem msg={msg} onRetry={onRetry} />;

    case "task_card":
      return <TaskCardItem msg={msg} />;

    case "memory_references":
      return <MemoryReferencesItem msg={msg} />;

    case "task_result":
      return <TaskResultItem msg={msg} onLocateReply={onLocateReply} />;

    case "retry":
      return <RetryItem msg={msg} />;

    case "screenshot":
      return <ScreenshotItem msg={msg} onPreviewImage={onPreviewImage} />;

    case "user":
      return (
        <UserMessageItem
          msg={msg}
          onPreviewImage={onPreviewImage}
          onBranch={onBranch}
          onEditMessage={onEditMessage}
          replaying={replaying}
        />
      );

    default:
      // assistant or unknown text role
      return (
        <AssistantMessageItem
          msg={msg}
          citations={citations}
          workspace={workspace}
          onPreviewImage={onPreviewImage}
          onRetry={onRetry}
          onBranch={onBranch}
          replaying={replaying}
          showActions={showAssistantActions}
        />
      );
  }
}

export const MessageItem = memo(MessageItemBase);
