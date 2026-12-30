import { agentLabel, stepLabel, taskTitle } from "../lib/agentPresentation";
import { isResultError } from "../lib/turnActivity";
import { memo, useEffect, useMemo, useState } from "react";
import { useTranslation } from "react-i18next";
import {
  Search,
  Sparkles,
  Terminal,
  FileText,
  ListChecks,
  Bot,
  ChevronRight,
  CheckCircle2,
  Loader2,
  AlertTriangle,
  Wrench,
  Clock,
  Layers,
  Cpu,
  Copy,
  Check,
  Satellite,
  ShieldCheck,
  Activity,
} from "lucide-react";
import { cn } from "../lib/cn";
import { RichMarkdown } from "./rich-content/RichMarkdown";

// ── Agent icon & color mapping ──────────────────────────────────────────

export const AGENT_ICONS: Record<string, React.ReactNode> = {
  researcher: <Search size={13} />,
  analyst: <Sparkles size={13} />,
  coder: <Terminal size={13} />,
  writer: <FileText size={13} />,
  plan_creater: <ListChecks size={13} />,
  antigravity: <Satellite size={13} />,
  reviewer: <ShieldCheck size={13} />,
};

const KNOWN_AGENT_THEMES = new Set([
  "researcher",
  "analyst",
  "coder",
  "writer",
  "plan_creater",
]);

/** Returns the CSS var name for the agent's theme color, or a safe fallback. */
export function agentColorVar(name?: string): string | undefined {
  if (!name) return undefined;
  return KNOWN_AGENT_THEMES.has(name) ? `var(--agent-${name})` : "var(--brand)";
}

/** Returns the subtle background CSS var for the agent's badge. */
export function agentBgVar(name?: string): string {
  if (!name || !KNOWN_AGENT_THEMES.has(name)) return "var(--brand-bg, var(--bg-secondary))";
  return `var(--agent-${name}-bg, var(--bg-secondary))`;
}

// ── Formatting helpers ──────────────────────────────────────────────────

export function formatCompactTokens(tokens: number): string {
  if (tokens >= 10000) return `${(tokens / 1000).toFixed(1)}k`;
  return tokens.toLocaleString();
}

export function formatElapsed(seconds: number): string {
  if (seconds < 60) return `${Number.isInteger(seconds) ? seconds : seconds.toFixed(1)}s`;
  const m = Math.floor(seconds / 60);
  const s = Math.round(seconds % 60);
  return s > 0 ? `${m}m ${s}s` : `${m}m`;
}

function stripMarkdownPreview(raw: string): string {
  return raw
    .replace(/```[\s\S]*?```/g, " [code] ")
    .replace(/`([^`]+)`/g, "$1")
    .replace(/!\[([^\]]*)\]\([^)]+\)/g, "$1")
    .replace(/\[([^\]]+)\]\([^)]+\)/g, "$1")
    .replace(/^#{1,6}\s+/gm, "")
    .replace(/[*_~>]+/g, "")
    .replace(/\s+/g, " ")
    .trim();
}

function formatArgsPretty(rawArgs: string): string {
  const trimmed = rawArgs.trim();
  if (!trimmed || trimmed === "{}") return "";
  try {
    return JSON.stringify(JSON.parse(trimmed), null, 2);
  } catch {
    return trimmed;
  }
}

// ── Segments (parsed from the live content stream) ──────────────────────

export interface SubAgentSegment {
  type: "text" | "tool_call" | "tool_result";
  content: string;
  name?: string;
}

export function parseSubAgentContent(raw: string): SubAgentSegment[] {
  const segments: SubAgentSegment[] = [];
  let remaining = /^[→←] /.test(raw) ? "\n" + raw : raw;
  while (remaining.length > 0) {
    const callIdx = remaining.indexOf("\n→ ");
    const resultIdx = remaining.indexOf("\n← ");
    const nextSpecial = Math.min(
      callIdx >= 0 ? callIdx : Infinity,
      resultIdx >= 0 ? resultIdx : Infinity,
    );
    if (nextSpecial === Infinity) {
      if (remaining.trim()) {
        segments.push({ type: "text", content: remaining.trim() });
      }
      break;
    }
    if (nextSpecial > 0) {
      const textPart = remaining.slice(0, nextSpecial).trim();
      if (textPart) segments.push({ type: "text", content: textPart });
    }
    const isCall = callIdx >= 0 && (resultIdx < 0 || callIdx <= resultIdx);
    const marker = isCall ? "\n→ " : "\n← ";
    const start = remaining.indexOf(marker);
    const end = remaining.indexOf("\n→ ", start + 1);
    const end2 = remaining.indexOf("\n← ", start + 1);
    const blockEnd = Math.min(
      end >= 0 ? end : Infinity,
      end2 >= 0 ? end2 : Infinity,
    );
    const block =
      blockEnd === Infinity
        ? remaining.slice(start + marker.length)
        : remaining.slice(start + marker.length, blockEnd);
    if (isCall) {
      const colonIdx = block.indexOf("(");
      const name = colonIdx >= 0 ? block.slice(0, colonIdx) : block;
      const args = colonIdx >= 0 ? block.slice(colonIdx) : "()";
      segments.push({ type: "tool_call", content: args, name: name.trim() });
    } else {
      const colonIdx = block.indexOf(":");
      const name = colonIdx >= 0 ? block.slice(0, colonIdx) : "";
      const result = colonIdx >= 0 ? block.slice(colonIdx + 1) : block;
      segments.push({
        type: "tool_result",
        content: result.trim(),
        name: name.trim(),
      });
    }
    remaining =
      blockEnd === Infinity ? "" : remaining.slice(blockEnd);
  }
  return segments;
}

function callLabel(seg: SubAgentSegment): string {
  const args = seg.content.slice(1, -1);
  try {
    return stepLabel(seg.name || "tool", JSON.parse(args));
  } catch {
    // Older histories contain only the first 120 characters of the argument JSON.
    const part = args.match(/"(summary|command|file_path|path)"\s*:\s*"([^"\\]+)/);
    return part ? stepLabel(seg.name || "tool", { [part[1]]: part[2] }) : (seg.name || "tool");
  }
}

interface PairedStep {
  kind: "text" | "tool";
  text?: string;
  name?: string;
  label?: string;
  argsPretty?: string;
  output?: string;
  failed?: boolean;
  pending?: boolean;
}

function buildSteps(segments: SubAgentSegment[], running: boolean): PairedStep[] {
  const steps: PairedStep[] = [];
  for (let i = 0; i < segments.length; i++) {
    const seg = segments[i];
    if (seg.type === "text") {
      steps.push({ kind: "text", text: seg.content });
      continue;
    }
    const prev = segments[i - 1];
    const next = segments[i + 1];
    if (seg.type === "tool_result" && prev?.type === "tool_call" && prev.name === seg.name) {
      continue;
    }
    const isCall = seg.type === "tool_call";
    const output = isCall
      ? (next?.type === "tool_result" && next.name === seg.name ? next.content : undefined)
      : seg.content;
    const failed = Boolean(output && isResultError(output));
    const pending = isCall && output === undefined && running;
    steps.push({
      kind: "tool",
      name: seg.name || "tool",
      label: isCall ? callLabel(seg) : (seg.name || "tool"),
      argsPretty: isCall ? formatArgsPretty(seg.content.slice(1, -1)) : "",
      output: output && output !== "[no output]" ? output : undefined,
      failed,
      pending,
    });
  }
  return steps;
}

// ── Stat badge ───────────────────────────────────────────────────────────

function StatBadge({ icon, label, kind }: { icon?: React.ReactNode; label: string; kind?: "model" }) {
  return (
    <span className={cn("subagent-stat-badge", kind === "model" && "subagent-stat-badge--model")}>
      {icon}
      {label}
    </span>
  );
}

// ── Timeline body (expanded view) ────────────────────────────────────────

const TimelineBody = memo(function TimelineBody({
  content,
  status,
  workspace,
  onPreviewImage,
}: {
  content: string;
  status: "running" | "completed" | "error";
  workspace?: string;
  onPreviewImage?: (url: string) => void;
}) {
  const zh = useTranslation().i18n.language.startsWith("zh");
  const running = status === "running";
  const isError = status === "error";

  const { result, steps, toolCount, failedCount } = useMemo(() => {
    const parsed = parseSubAgentContent(content);
    const firstResult = !running && !isError && parsed[0]?.type === "text"
      ? (parsed.shift()?.content ?? "")
      : "";
    const built = buildSteps(parsed, running);
    const tools = built.filter((s) => s.kind === "tool");
    const fails = tools.filter((s) => s.failed).length;
    return {
      result: firstResult,
      steps: built,
      toolCount: tools.length,
      failedCount: fails,
    };
  }, [content, running, isError]);

  return (
    <div className="py-2.5 space-y-2.5 text-xs text-[var(--text-secondary)]">
      {isError && (
        <div className="rounded-lg border border-[var(--danger-border)] bg-[var(--danger-bg)] px-3 py-2 text-[var(--danger)]">
          <div className="flex items-center gap-1.5 font-medium text-[11.5px] mb-1">
            <AlertTriangle size={12} className="shrink-0" />
            <span>{zh ? "子代理执行失败" : "Sub-agent failed"}</span>
          </div>
          <pre className="whitespace-pre-wrap break-words font-sans text-[12px] leading-relaxed select-text max-h-52 overflow-auto">
            {content || (zh ? "未知错误" : "Unknown error")}
          </pre>
        </div>
      )}

      {!isError && result && (
        <div className="rounded-lg bg-[var(--bg-secondary)]/55 border border-[var(--border-subtle)] px-3 py-2.5 max-h-80 overflow-auto overscroll-contain select-text">
          <div className="markdown-body subagent-markdown">
            <RichMarkdown workspace={workspace} onPreviewImage={onPreviewImage}>
              {result}
            </RichMarkdown>
          </div>
        </div>
      )}

      {!isError && !steps.length && !result && (
        <div className="flex items-center gap-2 py-1 text-[var(--text-tertiary)]">
          {running && <Loader2 size={12} className="motion-safe:animate-spin text-[var(--brand)] shrink-0" />}
          <span>{running ? (zh ? "等待输出…" : "Waiting…") : (zh ? "无输出" : "No output")}</span>
        </div>
      )}

      {!isError && steps.length > 0 && (
        <details open={running} className="group/act">
          <summary className="flex items-center gap-1.5 cursor-pointer select-none list-none py-1 text-[11px] font-medium text-[var(--text-secondary)] hover:text-[var(--text-primary)] transition-colors">
            <ChevronRight size={12} className="shrink-0 text-[var(--text-tertiary)] transition-transform group-open/act:rotate-90" />
            <Activity size={11} className="shrink-0 text-[var(--text-tertiary)]" />
            <span>{zh ? "执行过程" : "Activity"}</span>
            {toolCount > 0 && (
              <span className="tabular-nums text-[var(--text-tertiary)] font-normal">
                · {toolCount} {zh ? "次调用" : "calls"}
              </span>
            )}
            {failedCount > 0 && (
              <span className="px-1.5 py-px rounded-full text-[10px] bg-[var(--danger-bg)] text-[var(--danger)] tabular-nums">
                {failedCount} {zh ? "异常" : "err"}
              </span>
            )}
          </summary>

          <div className="mt-1.5 ml-1.5 pl-3 border-l border-[var(--border)] max-h-72 overflow-auto overscroll-contain space-y-1">
            {steps.map((step, i) => {
              if (step.kind === "text") {
                return (
                  <p
                    key={i}
                    className="whitespace-pre-wrap break-words py-1 text-[11.5px] leading-relaxed text-[var(--text-secondary)] select-text"
                  >
                    {step.text}
                  </p>
                );
              }
              const Icon = step.failed
                ? AlertTriangle
                : step.pending
                  ? Loader2
                  : step.output !== undefined
                    ? CheckCircle2
                    : Wrench;
              const hasPayload = Boolean(step.argsPretty || step.output);
              return (
                <details key={i} className="group/step rounded-md">
                  <summary className="flex items-center gap-2 list-none cursor-pointer px-2 py-1 rounded-md hover:bg-[var(--bg-secondary)] hover:text-[var(--text-primary)] transition-colors">
                    <Icon
                      size={12}
                      className={cn(
                        "shrink-0",
                        step.pending && "motion-safe:animate-spin text-[var(--brand)]",
                      )}
                      style={{
                        color: step.failed
                          ? "var(--danger)"
                          : step.pending
                            ? undefined
                            : step.output !== undefined
                              ? "var(--success)"
                              : "var(--text-tertiary)",
                      }}
                    />
                    <span className="truncate text-[11.5px] font-mono">{step.label}</span>
                    {step.failed && (
                      <span className="px-1.5 py-px rounded text-[10px] bg-[var(--danger-bg)] text-[var(--danger)] shrink-0">
                        {zh ? "异常" : "Error"}
                      </span>
                    )}
                    {hasPayload && (
                      <ChevronRight
                        size={11}
                        className="ml-auto shrink-0 text-[var(--text-tertiary)] transition-transform group-open/step:rotate-90"
                      />
                    )}
                  </summary>
                  {hasPayload && (
                    <div className="mt-1 mb-1.5 ml-5 space-y-1.5">
                      {step.argsPretty && (
                        <div className="rounded-md bg-[var(--code-bg,var(--bg-tertiary))] border border-[var(--border-subtle)] overflow-hidden">
                          <div className="px-2 py-0.5 text-[10px] text-[var(--text-tertiary)] border-b border-[var(--border-subtle)]">
                            {zh ? "参数" : "Arguments"}
                          </div>
                          <pre className="text-[11px] leading-relaxed whitespace-pre-wrap break-all max-h-36 overflow-auto p-2 font-mono text-[var(--text-secondary)] select-text">
                            {step.argsPretty}
                          </pre>
                        </div>
                      )}
                      {step.output && (
                        <div
                          className={cn(
                            "rounded-md border overflow-hidden",
                            step.failed
                              ? "bg-[var(--danger-bg)] border-[var(--danger-border)]"
                              : "bg-[var(--bg-tertiary)] border-[var(--border-subtle)]",
                          )}
                        >
                          <div className="px-2 py-0.5 text-[10px] text-[var(--text-tertiary)] border-b border-[var(--border-subtle)]">
                            {zh ? "输出" : "Output"}
                          </div>
                          <pre className="text-[11px] leading-relaxed whitespace-pre-wrap break-all max-h-44 overflow-auto p-2 font-mono select-text">
                            {step.output}
                          </pre>
                        </div>
                      )}
                    </div>
                  )}
                </details>
              );
            })}
          </div>
        </details>
      )}
    </div>
  );
});

// ── Main card ────────────────────────────────────────────────────────────

export interface SubAgentCardProps {
  agentId?: string;
  agentName?: string;
  agentDisplay?: string;
  task?: string;
  status: "running" | "completed" | "error";
  model?: string;
  iterations?: number;
  elapsed?: number;
  tokens?: number;
  /** The raw live-streamed or persisted content (text + tool calls). */
  content: string;
  /** Controlled expanded state (optional). Uncontrolled when omitted. */
  expanded?: boolean;
  onToggleExpand?: () => void;
  onClick?: () => void;
  isActive?: boolean;
  /** Show the vertical connector line below this card (pipeline mode). */
  showConnector?: boolean;
  workspace?: string;
  onPreviewImage?: (url: string) => void;
}

export const SubAgentCard = memo(function SubAgentCard({
  agentId,
  agentName,
  agentDisplay,
  task,
  status,
  model,
  iterations,
  elapsed,
  tokens,
  content,
  expanded,
  onToggleExpand,
  onClick,
  isActive,
  showConnector,
  workspace,
  onPreviewImage,
}: SubAgentCardProps) {
  const { t, i18n } = useTranslation();
  const zh = i18n.language.startsWith("zh");
  const [internalExpanded, setInternalExpanded] = useState(false);
  const [copied, setCopied] = useState(false);
  const [startedAt] = useState(() => Date.now());
  const [liveElapsed, setLiveElapsed] = useState(0);

  const isExpanded = expanded !== undefined ? expanded : internalExpanded;
  const toggle = onToggleExpand || onClick || (() => setInternalExpanded((v) => !v));

  useEffect(() => {
    if (status !== "running") return;
    setLiveElapsed(Math.max(0, Math.floor((Date.now() - startedAt) / 1000)));
    const timer = window.setInterval(() => {
      setLiveElapsed(Math.max(0, Math.floor((Date.now() - startedAt) / 1000)));
    }, 1000);
    return () => window.clearInterval(timer);
  }, [status, startedAt]);

  const summaryInfo = useMemo(() => {
    const parsed = parseSubAgentContent(content);
    let calls = 0;
    let lastCall = "";
    let firstText = "";
    for (const seg of parsed) {
      if (seg.type === "tool_call") {
        calls++;
        lastCall = callLabel(seg);
      } else if (seg.type === "text" && !firstText) {
        firstText = seg.content;
      }
    }
    return {
      toolCount: calls,
      lastActivity: lastCall,
      preview: firstText ? stripMarkdownPreview(firstText).slice(0, 140) : "",
      rawResult: firstText || content,
    };
  }, [content]);

  const agentIcon = AGENT_ICONS[agentName || ""] || <Bot size={13} />;
  const colorVar = agentColorVar(agentName);
  const bgVar = agentBgVar(agentName);

  const statusIcon =
    status === "completed" ? (
      <CheckCircle2 size={11} className="text-[var(--success)] shrink-0" />
    ) : status === "error" ? (
      <AlertTriangle size={11} className="text-[var(--danger)] shrink-0" />
    ) : (
      <Loader2 size={11} className="motion-safe:animate-spin text-[var(--brand)] shrink-0" />
    );

  const statusLabel =
    status === "completed"
      ? t("subAgent.completed")
      : status === "error"
        ? t("subAgent.failed")
        : t("subAgent.running");

  const statusBadgeClass =
    status === "completed"
      ? "bg-[var(--success-bg)] text-[var(--success)]"
      : status === "error"
        ? "bg-[var(--danger-bg)] text-[var(--danger)]"
        : "bg-[var(--brand-bg,var(--bg-tertiary))] text-[var(--brand)]";

  const displayElapsed = status === "running" ? liveElapsed : elapsed;
  const label = agentLabel(agentDisplay || agentName);
  const collapsedHint =
    !isExpanded
      ? status === "running"
        ? summaryInfo.lastActivity
        : status === "error"
          ? content.split("\n")[0]?.slice(0, 120)
          : summaryInfo.preview
      : "";

  const handleCopyResult = async () => {
    const text = summaryInfo.rawResult;
    if (!text) return;
    try {
      await navigator.clipboard.writeText(text);
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1500);
    } catch {
      // ignore clipboard errors
    }
  };

  return (
    <>
      <section
        data-agent-id={agentId}
        className={cn(
          "subagent-card rounded-xl border mb-2.5 overflow-hidden",
          isActive
            ? "border-[var(--brand)] bg-[var(--bg-elevated)] shadow-[var(--shadow-sm)]"
            : status === "error"
              ? "border-[var(--danger-border)] bg-[var(--bg-primary)]"
              : status === "running"
                ? "border-[var(--brand)]/40 bg-[var(--bg-primary)]"
                : "border-[var(--border)] bg-[var(--bg-primary)]",
        )}
        style={{ "--agent-color": colorVar } as React.CSSProperties}
        onKeyDown={(e) => {
          if (e.key === "Escape" && isExpanded) {
            e.stopPropagation();
            toggle();
          }
        }}
      >
        <button
          type="button"
          aria-expanded={isExpanded}
          onClick={toggle}
          className="flex w-full gap-3 items-start px-3 py-2.5 text-left hover:bg-[var(--bg-secondary)]/80 focus-visible:outline-offset-[-3px] transition-colors"
        >
          <span
            className="mt-0.5 flex items-center justify-center size-7 shrink-0 rounded-lg border border-transparent"
            style={{ color: colorVar, background: bgVar }}
          >
            {agentIcon}
          </span>

          <span className="flex-1 min-w-0">
            <span className="flex items-start justify-between gap-2">
              <span
                className="text-[13px] font-medium text-[var(--text-primary)] leading-5 line-clamp-2 break-words"
                title={task}
              >
                {taskTitle(task) || label}
              </span>
              <span
                className={cn(
                  "mt-0.5 inline-flex items-center gap-1 px-1.5 py-0.5 rounded-full text-[10.5px] font-medium shrink-0",
                  statusBadgeClass,
                )}
              >
                {statusIcon}
                {statusLabel}
              </span>
            </span>

            {collapsedHint && (
              <span
                className={cn(
                  "block mt-1 text-[11.5px] truncate",
                  status === "error"
                    ? "text-[var(--danger)]"
                    : status === "running"
                      ? "text-[var(--text-secondary)] agent-shimmer-text"
                      : "text-[var(--text-tertiary)]",
                )}
              >
                {collapsedHint}
              </span>
            )}

            <span className="flex items-center flex-wrap gap-x-2 gap-y-1 text-[11px] text-[var(--text-tertiary)] mt-1 tabular-nums">
              <span className="break-all text-[var(--text-secondary)]">{label}</span>
              {summaryInfo.toolCount > 0 && (
                <span>
                  · {summaryInfo.toolCount} {zh ? "次调用" : "calls"}
                </span>
              )}
              {displayElapsed != null && (
                <span>· {formatElapsed(displayElapsed)}</span>
              )}
              {!!tokens && (
                <span>· {formatCompactTokens(tokens)} tokens</span>
              )}
            </span>
          </span>

          <ChevronRight
            size={15}
            className={cn(
              "mt-1 shrink-0 text-[var(--text-tertiary)] transition-transform duration-150",
              isExpanded && "rotate-90",
            )}
          />
        </button>

        {isExpanded && (
          <div className="px-3 pb-1 border-t border-[var(--border-subtle)] bg-[var(--bg-primary)]">
            {(model || iterations != null || (status === "completed" && summaryInfo.rawResult)) && (
              <div className="flex items-center justify-between gap-2 flex-wrap pt-2 text-[11px] text-[var(--text-secondary)]">
                <div className="flex items-center gap-1.5 flex-wrap">
                  {model && <StatBadge icon={<Cpu size={10} />} label={model} kind="model" />}
                  {iterations != null && (
                    <StatBadge
                      icon={<Layers size={10} />}
                      label={`${iterations} ${zh ? "轮" : "iterations"}`}
                    />
                  )}
                  {status === "running" && displayElapsed != null && (
                    <StatBadge icon={<Clock size={10} />} label={formatElapsed(displayElapsed)} />
                  )}
                </div>
                {status !== "running" && summaryInfo.rawResult && (
                  <button
                    type="button"
                    onClick={() => void handleCopyResult()}
                    className="inline-flex items-center gap-1 px-1.5 py-0.5 rounded text-[10.5px] text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-secondary)] transition-colors"
                    title={zh ? "复制输出" : "Copy output"}
                  >
                    {copied ? (
                      <>
                        <Check size={11} className="text-[var(--success)]" />
                        <span className="text-[var(--success)]">{zh ? "已复制" : "Copied"}</span>
                      </>
                    ) : (
                      <>
                        <Copy size={11} />
                        <span>{zh ? "复制" : "Copy"}</span>
                      </>
                    )}
                  </button>
                )}
              </div>
            )}

            {task && (
              <details className="group/task mt-2 text-[11px] text-[var(--text-tertiary)]">
                <summary className="inline-flex items-center gap-1 cursor-pointer select-none list-none hover:text-[var(--text-secondary)] transition-colors">
                  <ChevronRight
                    size={11}
                    className="shrink-0 transition-transform group-open/task:rotate-90"
                  />
                  <span>{zh ? "委派说明" : "Instructions"}</span>
                </summary>
                <p className="mt-1.5 rounded-lg bg-[var(--bg-secondary)]/60 border border-[var(--border-subtle)] px-2.5 py-2 whitespace-pre-wrap break-words text-[var(--text-secondary)] leading-relaxed select-text">
                  {task}
                </p>
              </details>
            )}

            <TimelineBody
              key={status}
              content={content}
              status={status}
              workspace={workspace}
              onPreviewImage={onPreviewImage}
            />
          </div>
        )}
      </section>
      {showConnector && <div className="subagent-card__connector" />}
    </>
  );
});

// ── Delegate group (wrapper for pipeline/parallel/sequential) ────────────

export interface DelegateGroupProps {
  mode: "single" | "pipeline" | "parallel";
  children: React.ReactNode;
  title?: string;
}

export function DelegateGroup({ mode, children, title }: DelegateGroupProps) {
  const { t } = useTranslation();
  const label =
    mode === "pipeline"
      ? title || t("subAgent.pipeline")
      : mode === "parallel"
        ? title || t("subAgent.parallel")
        : title || t("subAgent.delegation");

  return (
    <div className="mb-3 ml-3">
      <div className="flex items-center gap-1.5 px-1 mb-1.5 text-[10px] font-semibold uppercase tracking-wider text-[var(--text-tertiary)]">
        <span className="w-3 h-px bg-[var(--border-strong)]" />
        {label}
      </div>
      <div className={cn(mode === "parallel" && "grid grid-cols-1 lg:grid-cols-2 gap-2")}>
        {children}
      </div>
    </div>
  );
}
