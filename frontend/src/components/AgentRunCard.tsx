import { useTranslation } from "react-i18next";
import { Bot, CheckCircle2, CircleAlert, Loader2 } from "lucide-react";
import type { TaskInfo } from "./AgentRunBoard.types";
import { agentLabel, taskTitle } from "../lib/agentPresentation";
import { AGENT_ICONS, agentBgVar, agentColorVar, formatCompactTokens, formatElapsed } from "./SubAgentCard";
import { cn } from "../lib/cn";

function cleanNote(raw: string): string {
  return raw
    .replace(/```[\s\S]*?```/g, " [code] ")
    .replace(/^#{1,6}\s+/gm, "")
    .replace(/[*_`~>]+/g, "")
    .replace(/\s+/g, " ")
    .trim();
}

export function TaskCard({
  task,
  onClick,
  now,
  selected,
  showModeTag = true,
}: {
  task: TaskInfo;
  onClick: () => void;
  now: number;
  selected: boolean;
  showModeTag?: boolean;
}) {
  const { t, i18n } = useTranslation();
  const zh = i18n.language.startsWith("zh");
  const running = task.status === "running";
  const failed = task.status === "error";
  const StatusIcon = running ? Loader2 : failed ? CircleAlert : CheckCircle2;
  const seconds = running ? Math.max(0, Math.floor((now - task.startedAt) / 1000)) : task.elapsed;
  const note = failed
    ? task.error
    : running
      ? task.activity || (zh ? "思考中…" : "Thinking…")
      : cleanNote(task.content);
  const agentIcon = AGENT_ICONS[task.agentName] || <Bot size={12} />;
  const colorVar = agentColorVar(task.agentName);
  const bgVar = agentBgVar(task.agentName);

  return (
    <button
      type="button"
      aria-pressed={selected}
      title={task.task}
      onClick={onClick}
      className={cn(
        "block w-full text-left px-3 py-2.5 border-b border-[var(--border-subtle)] hover:bg-[var(--bg-secondary)] aria-pressed:bg-[var(--bg-secondary)] focus-visible:outline-offset-[-2px] transition-colors",
        failed && !selected && "bg-[var(--danger-bg)]/35",
      )}
      style={{ boxShadow: selected ? "inset 3px 0 var(--brand)" : undefined }}
    >
      <div className="flex items-start gap-2">
        <span
          className="mt-0.5 flex items-center justify-center size-5 shrink-0 rounded-md"
          style={{ color: colorVar, background: bgVar }}
        >
          {agentIcon}
        </span>
        <span className="text-[12.5px] font-medium leading-[1.35] line-clamp-2 break-words flex-1 min-w-0 text-[var(--text-primary)]">
          {taskTitle(task.task) || agentLabel(task.displayName)}
        </span>
        <StatusIcon
          size={13}
          aria-label={t(`taskBoard.${running ? "inProgress" : failed ? "failed" : "completed"}`)}
          className={cn(
            "mt-0.5 shrink-0",
            running
              ? "motion-safe:animate-spin text-[var(--brand)]"
              : failed
                ? "text-[var(--danger)]"
                : "text-[var(--success)]",
          )}
        />
      </div>

      <div className="ml-7 mt-1.5 space-y-1 text-[11px] text-[var(--text-secondary)]">
        {note && (
          <p
            className={cn(
              "truncate",
              failed
                ? "text-[var(--danger)]"
                : running
                  ? "text-[var(--text-secondary)]"
                  : "text-[var(--text-tertiary)]",
            )}
          >
            {note}
          </p>
        )}
        <div className="flex gap-1.5 items-center tabular-nums text-[10.5px] text-[var(--text-tertiary)]">
          {showModeTag && (
            <span className="px-1.5 py-px rounded text-[10px] font-medium bg-[var(--brand-bg,var(--bg-tertiary))] text-[var(--brand)] shrink-0">
              {zh ? "前台" : "FG"}
            </span>
          )}
          <span className="truncate text-[var(--text-secondary)]">{agentLabel(task.displayName)}</span>
          {task.toolCalls > 0 && (
            <span className="shrink-0">
              · {task.toolCalls} {zh ? "次调用" : "calls"}
            </span>
          )}
          {!!task.tokens && (
            <span className="shrink-0">· {formatCompactTokens(task.tokens)}</span>
          )}
          {seconds != null && (
            <span className="ml-auto shrink-0">{formatElapsed(seconds)}</span>
          )}
        </div>
      </div>
    </button>
  );
}
