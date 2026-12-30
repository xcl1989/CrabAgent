import { useEffect, useState } from "react";
import { useTranslation } from "react-i18next";
import { GitBranch, Loader2, PanelRightClose, PanelRightOpen, Workflow, X } from "lucide-react";
import type { TaskInfo } from "./AgentRunBoard.types";
import { TaskCard } from "./AgentRunCard";
import { cn } from "../lib/cn";
import { useBackgroundTasks, type BackgroundTasksController } from "../hooks/useBackgroundTasks";
import {
  BackgroundDeliveryCards,
  BackgroundGroupCard,
  BackgroundNotices,
  BackgroundTaskCard,
  normalizeBackgroundStatus,
} from "./BackgroundTasks";

interface Props {
  tasks: TaskInfo[];
  selected?: string | null;
  onTaskClick: (task: TaskInfo) => void;
  sessionId?: string | null;
  activeBranch?: string;
}

type StatusFilter = "all" | "running" | "done" | "error";
type SourceFilter = "all" | "foreground" | "background";

function RunList({
  tasks,
  selected,
  onTaskClick,
  bg,
}: {
  tasks: TaskInfo[];
  selected?: string | null;
  onTaskClick: (task: TaskInfo) => void;
  bg: BackgroundTasksController;
}) {
  const zh = useTranslation().i18n.language.startsWith("zh");
  const [filter, setFilter] = useState<StatusFilter>("all");
  const [source, setSource] = useState<SourceFilter>("all");
  const [now, setNow] = useState(Date.now);

  const fgCount = tasks.length;
  const bgCount = bg.tasks.length + bg.groups.length;
  const hasBothSources = fgCount > 0 && bgCount > 0;
  const effectiveSource: SourceFilter = hasBothSources ? source : "all";

  const hasForegroundRunning = tasks.some((task) => task.status === "running");
  useEffect(() => {
    if (!hasForegroundRunning) return;
    const timer = window.setInterval(() => setNow(Date.now()), 1000);
    return () => window.clearInterval(timer);
  }, [hasForegroundRunning]);

  const showForeground = effectiveSource !== "background";
  const showBackground = effectiveSource !== "foreground";

  const countByStatus = (id: StatusFilter) => {
    let n = 0;
    if (showForeground) {
      n += id === "all" ? tasks.length : tasks.filter((t) => t.status === id).length;
    }
    if (showBackground) {
      n +=
        id === "all"
          ? bg.tasks.length + bg.groups.length
          : bg.tasks.filter((t) => normalizeBackgroundStatus(t.status) === id).length +
            bg.groups.filter((g) => normalizeBackgroundStatus(g.status) === id).length;
    }
    return n;
  };

  const tabs: readonly [StatusFilter, string][] = [
    ["all", zh ? "全部" : "All"],
    ["running", zh ? "进行中" : "Running"],
    ["done", zh ? "完成" : "Done"],
    ["error", zh ? "失败" : "Failed"],
  ];

  const visibleFg = showForeground
    ? tasks.filter((task) => filter === "all" || task.status === filter)
    : [];
  const visibleBgGroups = showBackground
    ? bg.groups.filter((g) => filter === "all" || normalizeBackgroundStatus(g.status) === filter)
    : [];
  const visibleBgTasks = showBackground
    ? bg.tasks.filter((t) => filter === "all" || normalizeBackgroundStatus(t.status) === filter)
    : [];

  const totalVisible = visibleFg.length + visibleBgGroups.length + visibleBgTasks.length;

  return (
    <>
      <div className="border-b border-[var(--border)] bg-[var(--bg-secondary)]/35">
        {hasBothSources && (
          <div className="flex items-center gap-1 px-2.5 pt-2">
            {(
              [
                ["all", zh ? "全部" : "All", fgCount + bgCount],
                ["foreground", zh ? "前台" : "Foreground", fgCount],
                ["background", zh ? "后台" : "Background", bgCount],
              ] as const
            ).map(([id, label, count]) => {
              const active = effectiveSource === id;
              return (
                <button
                  key={id}
                  type="button"
                  aria-pressed={active}
                  onClick={() => setSource(id)}
                  className={cn(
                    "inline-flex items-center gap-1 text-[11px] rounded-md px-2 py-0.5 transition-colors tabular-nums",
                    active
                      ? "bg-[var(--bg-elevated)] text-[var(--text-primary)] font-medium shadow-[var(--shadow-xs,none)] border border-[var(--border)]"
                      : "text-[var(--text-secondary)] hover:bg-[var(--bg-secondary)] hover:text-[var(--text-primary)] border border-transparent",
                  )}
                >
                  <span>{label}</span>
                  <span className="opacity-70">{count}</span>
                </button>
              );
            })}
          </div>
        )}

        <div className="flex items-center gap-1 px-2.5 py-2 flex-wrap">
          {tabs.map(([id, label]) => {
            const count = countByStatus(id);
            if (!count && id === "error" && filter !== id) return null;
            const active = id === filter;
            return (
              <button
                key={id}
                type="button"
                aria-pressed={active}
                onClick={() => setFilter(id)}
                className={cn(
                  "inline-flex items-center gap-1 text-[11px] rounded-full px-2 py-0.5 transition-colors tabular-nums",
                  active
                    ? id === "error"
                      ? "bg-[var(--danger-bg)] text-[var(--danger)] font-medium"
                      : "bg-[var(--bg-tertiary)] text-[var(--text-primary)] font-medium"
                    : "text-[var(--text-secondary)] hover:bg-[var(--bg-secondary)] hover:text-[var(--text-primary)]",
                )}
              >
                <span>{label}</span>
                <span className="opacity-75">{count}</span>
              </button>
            );
          })}
        </div>
      </div>

      <div className="min-h-0 flex-1 overflow-y-auto overscroll-contain">
        {(bg.error || bg.deliveryNotice) && (
          <div className="p-2.5 space-y-1.5 border-b border-[var(--border-subtle)]">
            <BackgroundNotices error={bg.error} deliveryNotice={bg.deliveryNotice} />
          </div>
        )}

        {bg.deliveries.length > 0 && (
          <div className="p-2.5 space-y-2 border-b border-[var(--border)] bg-[var(--bg-secondary)]/30">
            <BackgroundDeliveryCards
              deliveries={bg.deliveries}
              busy={bg.busy}
              onRevoke={(id) => void bg.deliveryAction(id, false)}
            />
          </div>
        )}

        {visibleFg.map((task) => (
          <TaskCard
            key={task.subId}
            now={now}
            task={task}
            selected={selected === task.subId}
            onClick={() => onTaskClick(task)}
            showModeTag={true}
          />
        ))}

        {(visibleBgGroups.length > 0 || visibleBgTasks.length > 0) && (
          <div>
            <div className="flex items-center gap-1.5 px-3 py-1.5 text-[10.5px] text-[var(--text-tertiary)] bg-[var(--bg-secondary)]/45 border-b border-[var(--border-subtle)]">
              <GitBranch size={11} className="shrink-0" />
              <span className="truncate">
                {zh ? "当前分支后台任务 · 结果未经验证，不自动并入对话" : "Background (current branch) · unverified, not auto-merged"}
              </span>
            </div>
            {visibleBgGroups.map((group) => (
              <BackgroundGroupCard
                key={group.id}
                group={group}
                ctrl={bg}
                compact
                showModeTag
              />
            ))}
            {visibleBgTasks.map((task) => (
              <BackgroundTaskCard
                key={task.id}
                task={task}
                ctrl={bg}
                compact
                showModeTag
              />
            ))}
          </div>
        )}

        {totalVisible === 0 && bg.deliveries.length === 0 && !bg.error && (
          <div className="p-5 text-center">
            <button
              type="button"
              className="text-xs text-[var(--text-secondary)] hover:text-[var(--text-primary)] underline underline-offset-2"
              onClick={() => {
                setFilter("all");
                setSource("all");
              }}
            >
              {zh ? "暂无匹配任务 · 查看全部" : "No matches · Show all"}
            </button>
          </div>
        )}
      </div>
    </>
  );
}

export function AgentRunBoard(props: Props) {
  const [collapsed, setCollapsed] = useState(false);
  const [open, setOpen] = useState(false);
  const zh = useTranslation().i18n.language.startsWith("zh");
  const title = zh ? "子代理" : "Subagents";
  const bg = useBackgroundTasks(props.sessionId, props.activeBranch);

  const fgTotal = props.tasks.length;
  const bgTotal = bg.tasks.length + bg.groups.length;
  const total = fgTotal + bgTotal;
  const hasAnything =
    total > 0 || bg.deliveries.length > 0 || Boolean(bg.error) || Boolean(bg.deliveryNotice);

  const running =
    props.tasks.filter((t) => t.status === "running").length +
    bg.tasks.filter((t) => normalizeBackgroundStatus(t.status) === "running").length +
    bg.groups.filter((g) => normalizeBackgroundStatus(g.status) === "running").length;
  const failed =
    props.tasks.filter((t) => t.status === "error").length +
    bg.tasks.filter((t) => normalizeBackgroundStatus(t.status) === "error").length +
    bg.groups.filter((g) => normalizeBackgroundStatus(g.status) === "error").length;
  const done =
    props.tasks.filter((t) => t.status === "done").length +
    bg.tasks.filter((t) => normalizeBackgroundStatus(t.status) === "done").length +
    bg.groups.filter((g) => normalizeBackgroundStatus(g.status) === "done").length;

  useEffect(() => {
    if (!hasAnything) setOpen(false);
  }, [hasAnything]);

  if (!hasAnything) return null;

  const donePct = total > 0 ? Math.round((done / total) * 100) : 0;
  const failedPct = total > 0 ? Math.round((failed / total) * 100) : 0;

  const header = (
    <div className="flex items-center gap-2 min-w-0">
      <span className="relative flex items-center justify-center size-6 rounded-md bg-[var(--bg-secondary)] text-[var(--text-primary)] shrink-0">
        {running > 0 ? (
          <Loader2 size={13} className="motion-safe:animate-spin text-[var(--brand)]" />
        ) : (
          <Workflow size={13} />
        )}
      </span>
      <span className="text-[13px] font-semibold text-[var(--text-primary)] truncate">{title}</span>
      {total > 0 && (
        <span className="text-[11px] font-normal tabular-nums text-[var(--text-secondary)] shrink-0">
          {total - running}/{total} {zh ? "已结束" : "finished"}
        </span>
      )}
      {bg.deliveries.length > 0 && (
        <span className="px-1.5 py-px rounded-full text-[10px] font-medium bg-[var(--warning-bg,var(--bg-tertiary))] text-[var(--warning,#e5a93c)] tabular-nums shrink-0">
          {bg.deliveries.length} {zh ? "结果卡" : "cards"}
        </span>
      )}
      {failed > 0 && (
        <span className="px-1.5 py-px rounded-full text-[10px] font-medium bg-[var(--danger-bg)] text-[var(--danger)] tabular-nums shrink-0">
          {failed} {zh ? "失败" : "err"}
        </span>
      )}
    </div>
  );

  const progressBar = (
    <div className="h-[2px] w-full bg-[var(--border-subtle)] flex overflow-hidden shrink-0">
      {donePct > 0 && (
        <div
          className="h-full bg-[var(--success)] transition-all duration-300"
          style={{ width: `${donePct}%` }}
        />
      )}
      {failedPct > 0 && (
        <div
          className="h-full bg-[var(--danger)] transition-all duration-300"
          style={{ width: `${failedPct}%` }}
        />
      )}
    </div>
  );

  return (
    <>
      <aside
        aria-label={title}
        className="hidden md:flex flex-col self-stretch min-h-0 shrink-0 overflow-hidden border-l border-[var(--border)] bg-[var(--bg-primary)] transition-[width] duration-150"
        style={{ width: collapsed ? 44 : "clamp(276px, 24vw, 360px)" }}
      >
        {collapsed ? (
          <button
            type="button"
            className="flex items-center justify-center py-3 px-2 hover:bg-[var(--bg-secondary)] transition-colors"
            aria-expanded={false}
            aria-label={title}
            onClick={() => setCollapsed(false)}
          >
            <PanelRightOpen size={15} className="text-[var(--text-secondary)]" />
          </button>
        ) : (
          <div className="flex items-center justify-between gap-1.5 px-3 py-2.5">
            {header}
            <button
              type="button"
              className="p-1 rounded-md text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-secondary)] transition-colors shrink-0"
              aria-expanded={true}
              aria-label={title}
              onClick={() => setCollapsed(true)}
            >
              <PanelRightClose size={15} />
            </button>
          </div>
        )}

        {!collapsed && progressBar}

        {collapsed ? (
          <button
            type="button"
            aria-label={zh ? `展开${title}` : `Expand ${title}`}
            onClick={() => setCollapsed(false)}
            className="mx-auto mt-1.5 flex flex-col items-center gap-1.5 px-1.5 py-2 rounded-lg hover:bg-[var(--bg-secondary)] transition-colors"
          >
            {running > 0 ? (
              <span className="size-2 rounded-full bg-[var(--brand)] motion-safe:animate-pulse" />
            ) : bg.deliveries.length > 0 ? (
              <span className="size-2 rounded-full bg-[var(--warning,#e5a93c)] motion-safe:animate-pulse" />
            ) : failed > 0 ? (
              <span className="size-2 rounded-full bg-[var(--danger)]" />
            ) : (
              <span className="size-2 rounded-full bg-[var(--success)]" />
            )}
            <span className="text-[11px] font-medium tabular-nums text-[var(--text-secondary)]">
              {total > 0 ? `${running > 0 ? running : total - running}/${total}` : bg.deliveries.length}
            </span>
          </button>
        ) : (
          <RunList
            tasks={props.tasks}
            selected={props.selected}
            onTaskClick={props.onTaskClick}
            bg={bg}
          />
        )}
      </aside>

      <div className="md:hidden">
        <button
          type="button"
          onClick={() => setOpen(true)}
          className="fixed bottom-36 left-3 z-40 flex items-center gap-2 px-3 py-2 rounded-full text-xs font-medium bg-[var(--bg-elevated)] text-[var(--text-primary)] shadow-md border border-[var(--border)]"
        >
          {running > 0 ? (
            <Loader2 size={13} className="motion-safe:animate-spin text-[var(--brand)]" />
          ) : (
            <Workflow size={13} />
          )}
          <span>{title}</span>
          <span className="tabular-nums text-[var(--text-secondary)]">
            {running > 0
              ? `${running} ${zh ? "进行中" : "active"}`
              : total > 0
                ? `${total - running}/${total}`
                : `${bg.deliveries.length} ${zh ? "结果" : "cards"}`}
          </span>
        </button>
        {open && (
          <div
            className="fixed inset-0 z-50 flex flex-col justify-end bg-[var(--bg-overlay)]"
            onClick={() => setOpen(false)}
            onKeyDown={(e) => {
              if (e.key === "Escape") setOpen(false);
            }}
          >
            <section
              role="dialog"
              aria-label={title}
              className="flex flex-col max-h-[75dvh] rounded-t-2xl bg-[var(--bg-primary)] pb-[env(safe-area-inset-bottom)] overflow-hidden"
              onClick={(e) => e.stopPropagation()}
            >
              <div className="px-3.5 py-3 flex justify-between items-center border-b border-[var(--border-subtle)]">
                {header}
                <button
                  type="button"
                  autoFocus
                  aria-label={zh ? "关闭" : "Close"}
                  onClick={() => setOpen(false)}
                  className="p-1 rounded-md text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-secondary)]"
                >
                  <X size={17} />
                </button>
              </div>
              {progressBar}
              <RunList
                tasks={props.tasks}
                selected={props.selected}
                onTaskClick={(task) => {
                  props.onTaskClick(task);
                  setOpen(false);
                }}
                bg={bg}
              />
            </section>
          </div>
        )}
      </div>
    </>
  );
}
