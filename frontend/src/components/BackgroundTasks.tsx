import { useState } from "react";
import {
  AlertTriangle,
  Ban,
  Bot,
  Check,
  CheckCircle2,
  ChevronDown,
  Clock,
  Copy,
  Eye,
  GitBranch,
  Layers,
  Loader2,
  RefreshCw,
  ShieldAlert,
  Sparkles,
  Trash2,
  X,
  XCircle,
} from "lucide-react";
import type { BackgroundGroup, BackgroundTask, DeliveryCard } from "../api/backgroundTasks";
import { useBackgroundTasks, type BackgroundTasksController } from "../hooks/useBackgroundTasks";
import { cn } from "../lib/cn";
import { agentLabel } from "../lib/agentPresentation";
import { AGENT_ICONS, agentBgVar, agentColorVar } from "./SubAgentCard";

export const BACKGROUND_STATUS_LABELS: Record<string, string> = {
  queued: "排队中",
  running: "运行中",
  succeeded: "已完成",
  failed: "失败",
  cancelled: "已取消",
  cancelling: "取消中",
  interrupted: "已中断",
  skipped: "已跳过",
  pending: "等待中",
};

export function normalizeBackgroundStatus(status: string): "running" | "done" | "error" | "other" {
  if (status === "running" || status === "queued" || status === "pending" || status === "cancelling") {
    return "running";
  }
  if (status === "succeeded") return "done";
  if (status === "failed" || status === "interrupted") return "error";
  return "other";
}

export function BackgroundStatusBadge({ status, mobile }: { status: string; mobile?: boolean }) {
  const label = BACKGROUND_STATUS_LABELS[status] ?? status;
  const isRunning = status === "running";
  const isActiveWait = status === "queued" || status === "pending" || status === "cancelling";
  const isDone = status === "succeeded";
  const isError = status === "failed" || status === "interrupted";

  const Icon = isRunning
    ? Loader2
    : isDone
      ? CheckCircle2
      : isError
        ? AlertTriangle
        : isActiveWait
          ? Clock
          : Ban;

  const tone = isRunning
    ? mobile
      ? "bg-sky-500/15 text-sky-300 border-sky-500/30"
      : "bg-[var(--brand-bg,var(--bg-tertiary))] text-[var(--brand)] border-[var(--brand)]/25"
    : isDone
      ? mobile
        ? "bg-emerald-500/15 text-emerald-300 border-emerald-500/30"
        : "bg-[var(--success-bg)] text-[var(--success)] border-[var(--success)]/25"
      : isError
        ? mobile
          ? "bg-red-500/15 text-red-300 border-red-500/30"
          : "bg-[var(--danger-bg)] text-[var(--danger)] border-[var(--danger-border)]"
        : isActiveWait
          ? mobile
            ? "bg-amber-500/15 text-amber-300 border-amber-500/30"
            : "bg-[var(--warning-bg,var(--bg-tertiary))] text-[var(--warning,var(--text-secondary))] border-[var(--border)]"
          : mobile
            ? "bg-zinc-800 text-zinc-400 border-zinc-700"
            : "bg-[var(--bg-tertiary)] text-[var(--text-tertiary)] border-[var(--border-subtle)]";

  return (
    <span className={cn("inline-flex items-center gap-1 px-1.5 py-0.5 rounded-full text-[10.5px] font-medium border shrink-0", tone)}>
      <Icon size={10} className={cn("shrink-0", isRunning && "motion-safe:animate-spin")} />
      <span>{label}</span>
    </span>
  );
}

function CopyTextButton({ text, mobile }: { text: string; mobile?: boolean }) {
  const [copied, setCopied] = useState(false);
  if (!text) return null;
  const onCopy = async () => {
    try {
      await navigator.clipboard.writeText(text);
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1500);
    } catch {
      // ignore clipboard errors
    }
  };
  return (
    <button
      type="button"
      onClick={() => void onCopy()}
      aria-label={copied ? "已复制" : "复制输出"}
      className={cn(
        "p-1 rounded transition-colors",
        mobile
          ? "text-zinc-400 hover:text-zinc-100 hover:bg-zinc-800"
          : "text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-secondary)]",
      )}
    >
      {copied ? <Check size={11} className="text-[var(--success)]" /> : <Copy size={11} />}
    </button>
  );
}

function getButtonStyles(mobile?: boolean) {
  const btnBase =
    "inline-flex items-center gap-1 px-2 py-1 rounded-md text-[11px] font-medium border transition-colors disabled:opacity-45 disabled:cursor-not-allowed cursor-pointer";
  return {
    secondary: mobile
      ? cn(btnBase, "bg-zinc-900 border-zinc-700 text-zinc-200 hover:bg-zinc-800")
      : cn(btnBase, "bg-[var(--bg-primary)] border-[var(--border)] text-[var(--text-secondary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)]"),
    primary: mobile
      ? cn(btnBase, "bg-sky-500/15 border-sky-500/35 text-sky-300 hover:bg-sky-500/25")
      : cn(btnBase, "bg-[var(--brand-bg,var(--bg-tertiary))] border-[var(--brand)]/35 text-[var(--brand)] hover:border-[var(--brand)]"),
    danger: mobile
      ? cn(btnBase, "bg-red-500/10 border-red-500/30 text-red-300 hover:bg-red-500/20")
      : cn(btnBase, "bg-[var(--danger-bg)] border-[var(--danger-border)] text-[var(--danger)] hover:brightness-110"),
    cardSurface: mobile
      ? "rounded-xl border border-zinc-800 bg-zinc-900/80 p-3"
      : "rounded-xl border border-[var(--border)] bg-[var(--bg-primary)] p-3",
    subSurface: mobile
      ? "rounded-lg border border-zinc-800 bg-zinc-950/80 p-2.5"
      : "rounded-lg border border-[var(--border-subtle)] bg-[var(--bg-secondary)]/65 p-2.5",
    preSurface: mobile
      ? "mt-1.5 rounded-md border border-zinc-800 bg-zinc-950 p-2.5 text-[11.5px] leading-relaxed whitespace-pre-wrap break-words font-sans text-zinc-200 max-h-56 overflow-auto select-text"
      : "mt-1.5 rounded-md border border-[var(--border-subtle)] bg-[var(--bg-tertiary)] p-2.5 text-[11.5px] leading-relaxed whitespace-pre-wrap break-words font-sans text-[var(--text-primary)] max-h-56 overflow-auto select-text",
  };
}

export function BackgroundNotices({
  error,
  deliveryNotice,
  mobile = false,
}: {
  error: string;
  deliveryNotice: string;
  mobile?: boolean;
}) {
  return (
    <>
      {error && (
        <div
          role="alert"
          className={cn(
            "flex items-center gap-2 rounded-lg border px-2.5 py-1.5 text-[11.5px]",
            mobile
              ? "border-red-500/35 bg-red-500/10 text-red-300"
              : "border-[var(--danger-border)] bg-[var(--danger-bg)] text-[var(--danger)]",
          )}
        >
          <AlertTriangle size={13} className="shrink-0" />
          <span>{error}</span>
        </div>
      )}
      {deliveryNotice && (
        <div
          role="status"
          className={cn(
            "flex items-center gap-2 rounded-lg border px-2.5 py-1.5 text-[11.5px]",
            mobile
              ? "border-emerald-500/30 bg-emerald-500/10 text-emerald-300"
              : "border-[var(--success)]/30 bg-[var(--success-bg)] text-[var(--success)]",
          )}
        >
          <CheckCircle2 size={13} className="shrink-0" />
          <span>{deliveryNotice}</span>
        </div>
      )}
    </>
  );
}

export function BackgroundDeliveryCards({
  deliveries,
  busy,
  onRevoke,
  mobile = false,
}: {
  deliveries: DeliveryCard[];
  busy: boolean;
  onRevoke: (id: string) => void;
  mobile?: boolean;
}) {
  const styles = getButtonStyles(mobile);
  if (!deliveries.length) return null;
  return (
    <>
      {deliveries.map((card) => (
        <article
          key={card.id}
          className={cn(
            "rounded-xl border p-3 space-y-2.5",
            mobile
              ? "border-amber-500/30 bg-zinc-900/90"
              : "border-[var(--border-strong)] bg-[var(--bg-primary)] shadow-[var(--shadow-sm)]",
          )}
          aria-label="后台结果卡"
        >
          <div className="flex flex-wrap items-center justify-between gap-2">
            <div className="flex items-center gap-2 min-w-0">
              <strong className="text-[12.5px] font-semibold truncate">
                后台结果 · {card.id}
              </strong>
              <BackgroundStatusBadge status={card.status} mobile={mobile} />
            </div>
            <button
              type="button"
              className={styles.danger}
              disabled={busy}
              onClick={() => onRevoke(card.id)}
            >
              <XCircle size={11} />
              撤销展示授权
            </button>
          </div>
          <div
            className={cn(
              "flex items-center gap-1.5 rounded-md px-2 py-1 text-[11px]",
              mobile
                ? "bg-amber-500/10 text-amber-300 border border-amber-500/20"
                : "bg-[var(--warning-bg,var(--bg-secondary))] text-[var(--text-secondary)] border border-[var(--border-subtle)]",
            )}
          >
            <ShieldAlert size={12} className="shrink-0 text-[var(--warning,#e5a93c)]" />
            <span>独立展示的未验证数据，不会发送给模型。</span>
          </div>
          <div className="space-y-2 max-h-64 overflow-auto overscroll-contain">
            {card.steps.map((step) => (
              <div key={step.step_id} className={styles.subSurface}>
                <div className="flex items-center justify-between gap-2">
                  <div className="flex items-center gap-1.5 min-w-0">
                    <span className="font-mono text-[11.5px] font-medium truncate">{step.step_id}</span>
                    <BackgroundStatusBadge status={step.status} mobile={mobile} />
                  </div>
                  <CopyTextButton text={step.result} mobile={mobile} />
                </div>
                <pre className={styles.preSurface}>{step.result || "暂无结果"}</pre>
              </div>
            ))}
          </div>
        </article>
      ))}
    </>
  );
}

export function BackgroundGroupCard({
  group,
  ctrl,
  mobile = false,
  compact = false,
  showModeTag = false,
}: {
  group: BackgroundGroup;
  ctrl: BackgroundTasksController;
  mobile?: boolean;
  compact?: boolean;
  showModeTag?: boolean;
}) {
  const styles = getButtonStyles(mobile);
  const isExpanded = ctrl.groupDetail?.id === group.id;
  const steps = isExpanded ? ctrl.groupDetail?.steps ?? [] : [];
  const doneSteps = steps.filter((s) => s.status === "succeeded").length;
  const isGroupActive = group.status === "queued" || group.status === "running";

  return (
    <div
      className={cn(
        compact
          ? "px-3 py-2.5 border-b border-[var(--border-subtle)] bg-[var(--bg-primary)] text-xs"
          : styles.cardSurface,
      )}
    >
      <div className="flex flex-wrap items-start justify-between gap-2">
        <div className="flex items-center gap-2 min-w-0">
          <span
            className={cn(
              "flex items-center justify-center rounded-lg shrink-0",
              compact ? "size-5 rounded-md" : "size-6",
              mobile ? "bg-zinc-800 text-sky-300" : "bg-[var(--bg-secondary)] text-[var(--brand)]",
            )}
          >
            <Layers size={compact ? 12 : 13} />
          </span>
          <div className="min-w-0">
            <div className="flex items-center gap-1.5 flex-wrap">
              <strong className="text-[12.5px] font-semibold">任务组 {group.id}</strong>
              {showModeTag && (
                <span className="px-1.5 py-px rounded text-[10px] font-medium bg-[var(--bg-tertiary)] text-[var(--text-secondary)] border border-[var(--border-subtle)]">
                  后台组
                </span>
              )}
              <BackgroundStatusBadge status={group.status} mobile={mobile} />
              {isExpanded && steps.length > 0 && (
                <span className={cn("text-[11px] tabular-nums", mobile ? "text-zinc-400" : "text-[var(--text-tertiary)]")}>
                  {doneSteps}/{steps.length} 步骤完成
                </span>
              )}
            </div>
          </div>
        </div>

        <div className="flex flex-wrap items-center gap-1.5">
          <button
            type="button"
            disabled={ctrl.busy}
            onClick={() => void ctrl.groupAction(group.id)}
            className={styles.secondary}
          >
            <Eye size={11} />
            查看详情
          </button>
          {isGroupActive && (
            <button
              type="button"
              disabled={ctrl.busy}
              className={styles.primary}
              onClick={() => void ctrl.deliveryAction(group.id, true)}
            >
              授权自动展示
            </button>
          )}
          <button
            type="button"
            disabled={ctrl.busy}
            className={styles.secondary}
            onClick={() => void ctrl.deliveryAction(group.id, false)}
          >
            撤销展示授权
          </button>
          {isGroupActive && (
            <button
              type="button"
              disabled={ctrl.busy}
              onClick={() => void ctrl.groupAction(group.id, true)}
              className={styles.danger}
            >
              <XCircle size={11} />
              取消任务组
            </button>
          )}
          {isExpanded && (
            <button
              type="button"
              aria-label="收起详情"
              onClick={() => ctrl.setGroupDetail(null)}
              className={cn(
                "p-1 rounded-md transition-colors",
                mobile ? "text-zinc-400 hover:bg-zinc-800" : "text-[var(--text-tertiary)] hover:bg-[var(--bg-secondary)]",
              )}
            >
              <X size={13} />
            </button>
          )}
        </div>
      </div>

      {isExpanded && ctrl.groupDetail && (
        <div className="mt-3 pt-2.5 border-t border-[var(--border-subtle)] space-y-2.5">
          {steps.length > 0 && (
            <div className="space-y-2">
              {steps.map((step, idx) => {
                const stepIcon = AGENT_ICONS[step.agent_name] || <Bot size={12} />;
                return (
                  <div key={step.step_id} className={cn(styles.subSurface, "break-words space-y-1.5")}>
                    <div className="flex flex-wrap items-center justify-between gap-2">
                      <div className="flex items-center gap-1.5 flex-wrap min-w-0">
                        <span
                          className={cn(
                            "inline-flex items-center justify-center size-5 rounded text-[10px] font-mono tabular-nums shrink-0",
                            mobile ? "bg-zinc-800 text-zinc-300" : "bg-[var(--bg-tertiary)] text-[var(--text-secondary)]",
                          )}
                        >
                          {idx + 1}
                        </span>
                        <strong className="font-mono text-[11.5px]">{step.step_id}</strong>
                        <span
                          className="inline-flex items-center gap-1 px-1.5 py-0.5 rounded text-[10.5px]"
                          style={{
                            color: agentColorVar(step.agent_name),
                            background: agentBgVar(step.agent_name),
                          }}
                        >
                          {stepIcon}
                          <span>{agentLabel(step.agent_name)}</span>
                        </span>
                        <BackgroundStatusBadge status={step.status} mobile={mobile} />
                      </div>
                      <CopyTextButton text={step.result} mobile={mobile} />
                    </div>

                    <p className={cn("text-[11.5px] leading-relaxed", mobile ? "text-zinc-300" : "text-[var(--text-secondary)]")}>
                      {step.task}
                    </p>

                    <p className={cn("text-[10.5px]", mobile ? "text-zinc-400" : "text-[var(--text-tertiary)]")}>
                      依赖：{step.depends_on.join(", ") || "无"}
                    </p>

                    <div>
                      <p className={cn("text-[10.5px]", mobile ? "text-zinc-400" : "text-[var(--text-tertiary)]")}>
                        子任务输出（未经验证）
                      </p>
                      <pre className={styles.preSurface}>{step.result || "暂无结果"}</pre>
                    </div>
                  </div>
                );
              })}
            </div>
          )}

          <div className={cn(styles.subSurface, "space-y-2")}>
            <div className="flex flex-wrap items-center justify-between gap-2">
              <div className="flex items-center gap-1.5 flex-wrap">
                <Sparkles size={12} className="text-[var(--brand)] shrink-0" />
                <span className="font-medium text-[11.5px]">语义汇总（模型生成，未经验证）</span>
                {ctrl.semantic && <BackgroundStatusBadge status={ctrl.semantic.status} mobile={mobile} />}
              </div>
              {ctrl.semantic?.text && <CopyTextButton text={ctrl.semantic.text} mobile={mobile} />}
            </div>

            {ctrl.semantic && <pre className={styles.preSurface}>{ctrl.semantic.text || "暂无结果"}</pre>}

            <div className="flex flex-wrap items-center gap-1.5">
              <button
                type="button"
                disabled={ctrl.busy}
                onClick={() => void ctrl.summaryAction("refresh")}
                className={styles.secondary}
              >
                <RefreshCw size={11} />
                刷新语义汇总状态
              </button>
              {ctrl.semantic && ["pending", "running", "cancelling"].includes(ctrl.semantic.status) && (
                <button
                  type="button"
                  disabled={ctrl.busy}
                  onClick={() => void ctrl.summaryAction("cancel")}
                  className={styles.danger}
                >
                  取消语义汇总
                </button>
              )}
              {ctrl.semantic &&
                ["succeeded", "failed", "interrupted", "cancelled"].includes(ctrl.semantic.status) &&
                !ctrl.deleteOpen && (
                  <button
                    type="button"
                    disabled={ctrl.busy}
                    onClick={() => ctrl.setDeleteOpen(true)}
                    className={styles.danger}
                  >
                    <Trash2 size={11} />
                    清理本地语义汇总
                  </button>
                )}
              {(!ctrl.semantic || ["failed", "interrupted", "cancelled"].includes(ctrl.semantic.status)) &&
                ["succeeded", "failed"].includes(group.status) &&
                !ctrl.consentOpen && (
                  <button
                    type="button"
                    disabled={ctrl.busy}
                    onClick={() => void ctrl.openConsent()}
                    className={styles.primary}
                  >
                    <Sparkles size={11} />
                    申请语义汇总
                  </button>
                )}
            </div>

            {ctrl.deleteOpen && (
              <div
                className={cn(
                  "rounded-lg border p-2.5 space-y-2 text-[11.5px]",
                  mobile
                    ? "border-red-500/30 bg-red-500/10 text-red-200"
                    : "border-[var(--danger-border)] bg-[var(--danger-bg)] text-[var(--text-primary)]",
                )}
              >
                <p className="leading-relaxed">
                  确认删除本地语义汇总及其步骤快照？此操作不可撤销，不会删除原任务结果、数据库备份或供应商保存的数据，也不保证从存储介质彻底擦除。
                </p>
                <div className="flex items-center gap-1.5">
                  <button
                    type="button"
                    disabled={ctrl.busy}
                    onClick={() => void ctrl.deleteSummary()}
                    className={styles.danger}
                  >
                    确认清理
                  </button>
                  <button
                    type="button"
                    onClick={() => ctrl.setDeleteOpen(false)}
                    className={styles.secondary}
                  >
                    取消清理
                  </button>
                </div>
              </div>
            )}

            {ctrl.consentOpen && (
              <div
                className={cn(
                  "rounded-lg border p-3 space-y-2.5 text-[11.5px]",
                  mobile
                    ? "border-amber-500/30 bg-zinc-900 text-zinc-200"
                    : "border-[var(--border-strong)] bg-[var(--bg-primary)] text-[var(--text-secondary)]",
                )}
              >
                <div className="flex items-start gap-2">
                  <ShieldAlert size={14} className="shrink-0 mt-0.5 text-[var(--warning,#e5a93c)]" />
                  <p className="leading-relaxed">
                    将发送此任务组所有步骤的状态和结果至本会话配置的模型供应商，可能包含敏感信息；供应商可能保存或处理这些数据。步骤结果快照和汇总文本将额外以明文保存在本地数据库，目前没有自动过期机制，可在汇总结束后手动清理。取消不保证远端停止。请先检查步骤结果。
                  </p>
                </div>
                <div
                  className={cn(
                    "rounded-md border px-2.5 py-2 text-[11px] leading-relaxed",
                    mobile
                      ? "border-zinc-800 bg-zinc-950 text-zinc-300"
                      : "border-[var(--border-subtle)] bg-[var(--bg-secondary)] text-[var(--text-secondary)]",
                  )}
                >
                  <p>
                    供应商：{ctrl.provider?.name}（{ctrl.provider?.type}）；模型：{ctrl.provider?.model}；端点：{ctrl.provider?.endpoint}；当前代理：{ctrl.provider?.proxy}
                  </p>
                  <p className="mt-1 opacity-85">
                    摘要请求与你日常对话使用完全相同的供应商、模型和网络路径（代理跟随全局配置）；供应商或模型配置变化后需重新确认。
                  </p>
                </div>
                <label className="flex items-start gap-2 cursor-pointer select-none">
                  <input
                    type="checkbox"
                    checked={ctrl.consent}
                    onChange={(e) => ctrl.setConsent(e.target.checked)}
                    className="mt-0.5"
                  />
                  <span>我明确同意发送上述数据以生成语义汇总</span>
                </label>
                <label className="flex flex-wrap items-center gap-2">
                  <span>输入账户密码以确认</span>
                  <input
                    type="password"
                    autoComplete="current-password"
                    value={ctrl.password}
                    onChange={(e) => ctrl.setPassword(e.target.value)}
                    className={cn(
                      "h-7 px-2 rounded-md border text-xs min-w-[160px] flex-1",
                      mobile
                        ? "bg-zinc-950 border-zinc-700 text-zinc-100"
                        : "bg-[var(--bg-tertiary)] border-[var(--border)] text-[var(--text-primary)]",
                    )}
                  />
                </label>
                <div className="flex items-center gap-1.5 pt-0.5">
                  <button
                    type="button"
                    disabled={ctrl.busy || !ctrl.consent || !ctrl.password || !ctrl.provider}
                    onClick={() => void ctrl.summaryAction("start")}
                    className={styles.primary}
                  >
                    确认发送并生成
                  </button>
                  <button
                    type="button"
                    onClick={() => {
                      ctrl.setConsentOpen(false);
                      ctrl.setPassword("");
                      ctrl.setConsent(false);
                    }}
                    className={styles.secondary}
                  >
                    返回
                  </button>
                </div>
              </div>
            )}
          </div>

          {ctrl.groupDetail.summary && (
            <div className={styles.subSurface}>
              <div className="flex items-center justify-between gap-2">
                <div className="flex items-center gap-1.5">
                  <span className="font-medium text-[11.5px]">汇总（未经验证）</span>
                  <BackgroundStatusBadge status={ctrl.groupDetail.summary.status} mobile={mobile} />
                </div>
                <CopyTextButton text={ctrl.groupDetail.summary.text} mobile={mobile} />
              </div>
              <pre className={styles.preSurface}>{ctrl.groupDetail.summary.text || "暂无结果"}</pre>
            </div>
          )}
        </div>
      )}
    </div>
  );
}

export function BackgroundTaskCard({
  task,
  ctrl,
  mobile = false,
  compact = false,
  showModeTag = false,
}: {
  task: BackgroundTask;
  ctrl: BackgroundTasksController;
  mobile?: boolean;
  compact?: boolean;
  showModeTag?: boolean;
}) {
  const styles = getButtonStyles(mobile);
  const isTaskExpanded = ctrl.detail?.id === task.id;
  const isTaskActive = task.status === "queued" || task.status === "running";
  const taskIcon = AGENT_ICONS[task.agent_name] || <Bot size={compact ? 12 : 13} />;
  const colorVar = agentColorVar(task.agent_name);
  const bgVar = agentBgVar(task.agent_name);

  return (
    <div
      className={cn(
        compact
          ? "px-3 py-2.5 border-b border-[var(--border-subtle)] bg-[var(--bg-primary)] text-xs"
          : styles.cardSurface,
      )}
    >
      <div className="flex items-start gap-2">
        <span
          className={cn(
            "mt-0.5 flex items-center justify-center shrink-0",
            compact ? "size-5 rounded-md" : "size-6 rounded-lg",
          )}
          style={{ color: colorVar, background: bgVar }}
        >
          {taskIcon}
        </span>

        <div className="min-w-0 flex-1">
          <div className="flex flex-wrap items-center gap-1.5">
            <strong className="text-[12.5px] font-semibold truncate">
              {agentLabel(task.agent_name)}
            </strong>
            {showModeTag && (
              <span className="px-1.5 py-px rounded text-[10px] font-medium bg-[var(--bg-tertiary)] text-[var(--text-secondary)] border border-[var(--border-subtle)]">
                后台
              </span>
            )}
            <BackgroundStatusBadge status={task.status} mobile={mobile} />
          </div>

          <p
            className={cn(
              "mt-1 text-[12px] leading-relaxed break-words line-clamp-2",
              mobile ? "text-zinc-300" : "text-[var(--text-secondary)]",
            )}
            title={task.task}
          >
            {task.task}
          </p>

          <div className="mt-2 flex flex-wrap items-center gap-1.5">
            <button
              type="button"
              disabled={ctrl.busy}
              onClick={() => void ctrl.action(task.id)}
              className={styles.secondary}
            >
              <Eye size={11} />
              查看结果
            </button>
            {isTaskActive && (
              <button
                type="button"
                disabled={ctrl.busy}
                onClick={() => void ctrl.action(task.id, true)}
                className={styles.danger}
              >
                <XCircle size={11} />
                取消任务
              </button>
            )}
          </div>
        </div>
      </div>

      {isTaskExpanded && ctrl.detail && (
        <div className="mt-2.5 pt-2 border-t border-[var(--border-subtle)]">
          <div className="flex items-center justify-between gap-2">
            <p className={cn("text-[11px]", mobile ? "text-zinc-400" : "text-[var(--text-tertiary)]")}>
              子任务输出（未经验证）
            </p>
            <div className="flex items-center gap-1">
              <CopyTextButton text={ctrl.detail.result || ""} mobile={mobile} />
              <button
                type="button"
                aria-label="收起结果"
                onClick={() => ctrl.setDetail(null)}
                className={cn(
                  "p-1 rounded transition-colors",
                  mobile
                    ? "text-zinc-400 hover:text-zinc-100 hover:bg-zinc-800"
                    : "text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-secondary)]",
                )}
              >
                <X size={12} />
              </button>
            </div>
          </div>
          <pre className={styles.preSurface}>{ctrl.detail.result || "暂无结果"}</pre>
        </div>
      )}
    </div>
  );
}

export function BackgroundTasks({
  sessionId,
  activeBranch,
  mobile = false,
}: {
  sessionId: string;
  activeBranch?: string;
  mobile?: boolean;
}) {
  const [open, setOpen] = useState(false);
  const ctrl = useBackgroundTasks(sessionId, activeBranch);

  if (
    ctrl.tasks.length === 0 &&
    ctrl.groups.length === 0 &&
    ctrl.deliveries.length === 0 &&
    !ctrl.error &&
    !ctrl.deliveryNotice
  ) {
    return null;
  }

  const activeCount =
    ctrl.tasks.filter((t) => normalizeBackgroundStatus(t.status) === "running").length +
    ctrl.groups.filter((g) => normalizeBackgroundStatus(g.status) === "running").length;
  const failedCount =
    ctrl.tasks.filter((t) => normalizeBackgroundStatus(t.status) === "error").length +
    ctrl.groups.filter((g) => normalizeBackgroundStatus(g.status) === "error").length;

  return (
    <section
      className={cn(
        "border-b text-xs",
        mobile
          ? "border-zinc-800 bg-zinc-950/95 px-3 py-1.5 text-zinc-100"
          : "border-[var(--border)] bg-[var(--bg-secondary)]/75 px-4 py-1.5 text-[var(--text-primary)]",
      )}
    >
      <div className="flex items-center justify-between gap-2">
        <button
          type="button"
          onClick={() => setOpen(!open)}
          aria-expanded={open}
          className={cn(
            "flex items-center gap-2 w-full rounded-lg px-2 py-1 text-left transition-colors focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2",
            mobile
              ? "text-zinc-200 hover:bg-zinc-900"
              : "text-[var(--text-secondary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)]/70",
          )}
        >
          <span className="flex items-center justify-center shrink-0">
            {activeCount > 0 ? (
              <Loader2 size={13} className="motion-safe:animate-spin text-[var(--brand)]" />
            ) : failedCount > 0 ? (
              <AlertTriangle size={13} className="text-[var(--danger)]" />
            ) : (
              <Layers size={13} className={mobile ? "text-zinc-400" : "text-[var(--text-tertiary)]"} />
            )}
          </span>
          <span className="font-medium tabular-nums">
            后台子任务 ({ctrl.tasks.length}) · 任务组 ({ctrl.groups.length})
          </span>
          {activeCount > 0 && (
            <span
              className={cn(
                "inline-flex items-center gap-1 px-1.5 py-px rounded-full text-[10.5px] font-medium tabular-nums",
                mobile ? "bg-sky-500/15 text-sky-300" : "bg-[var(--brand-bg,var(--bg-tertiary))] text-[var(--brand)]",
              )}
            >
              <span className="size-1.5 rounded-full bg-current motion-safe:animate-pulse" />
              {activeCount} 进行中
            </span>
          )}
          {failedCount > 0 && (
            <span
              className={cn(
                "inline-flex items-center px-1.5 py-px rounded-full text-[10.5px] font-medium tabular-nums",
                mobile ? "bg-red-500/15 text-red-300" : "bg-[var(--danger-bg)] text-[var(--danger)]",
              )}
            >
              {failedCount} 异常
            </span>
          )}
          <ChevronDown
            size={14}
            className={cn(
              "ml-auto shrink-0 transition-transform duration-150",
              mobile ? "text-zinc-400" : "text-[var(--text-tertiary)]",
              open && "rotate-180",
            )}
          />
        </button>
      </div>

      {(ctrl.error || ctrl.deliveryNotice) && (
        <div className="mt-2 space-y-1.5">
          <BackgroundNotices error={ctrl.error} deliveryNotice={ctrl.deliveryNotice} mobile={mobile} />
        </div>
      )}

      {ctrl.deliveries.length > 0 && (
        <div className="my-2 space-y-2">
          <BackgroundDeliveryCards
            deliveries={ctrl.deliveries}
            busy={ctrl.busy}
            onRevoke={(id) => void ctrl.deliveryAction(id, false)}
            mobile={mobile}
          />
        </div>
      )}

      {open && (
        <div className="mt-2 pb-1 max-h-[26rem] overflow-auto overscroll-contain space-y-2.5">
          <div
            className={cn(
              "flex items-center gap-1.5 px-1 text-[11px]",
              mobile ? "text-zinc-400" : "text-[var(--text-tertiary)]",
            )}
          >
            <GitBranch size={11} className="shrink-0" />
            <span>仅显示当前会话活动分支；结果不会自动合并到对话。</span>
          </div>

          {!ctrl.error && ctrl.tasks.length === 0 && ctrl.groups.length === 0 && (
            <p className={cn("px-2 py-3 text-center", mobile ? "text-zinc-400" : "text-[var(--text-tertiary)]")}>
              暂无后台任务
            </p>
          )}

          {ctrl.groups.map((group) => (
            <BackgroundGroupCard key={group.id} group={group} ctrl={ctrl} mobile={mobile} />
          ))}

          {ctrl.tasks.map((task) => (
            <BackgroundTaskCard key={task.id} task={task} ctrl={ctrl} mobile={mobile} />
          ))}
        </div>
      )}
    </section>
  );
}
