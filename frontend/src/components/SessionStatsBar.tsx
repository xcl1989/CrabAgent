import { useEffect, useRef, useState } from "react";
import { useTranslation } from "react-i18next";
import { Tooltip } from "./ui";
import { cn } from "../lib/cn";
import {
  getSessionUsageSummary,
  type SessionUsageSummary,
} from "../api/tokenUsage";

interface Props {
  sessionId: string | null;
  /** 变化时重新拉取（如 messages.length、sending 状态） */
  refreshKey?: number;
}

function fmtTokens(n: number): string {
  if (n >= 1_000_000) return `${(n / 1_000_000).toFixed(1)}M`;
  if (n >= 1_000) return `${(n / 1_000).toFixed(1)}k`;
  return String(n);
}

function fmtElapsed(sec: number): string {
  if (sec >= 3600) return `${(sec / 3600).toFixed(1)}h`;
  if (sec >= 60) return `${Math.floor(sec / 60)}m${Math.round(sec % 60)}s`;
  return `${sec.toFixed(sec < 10 ? 1 : 0)}s`;
}

/**
 * 会话上下文窗口紧凑计量胶囊（嵌入 Composer 底部右侧）：
 * 显示环形计量指示 + 当前上下文窗口占用 / 占比，悬停展示窗口详情与会话累计用量。
 */
export function SessionStatsBar({ sessionId, refreshKey = 0 }: Props) {
  const { t } = useTranslation();
  const [summary, setSummary] = useState<SessionUsageSummary | null>(null);
  const prevSessionRef = useRef<string | null>(null);

  useEffect(() => {
    if (!sessionId) {
      prevSessionRef.current = null;
      setSummary(null);
      return;
    }
    let cancelled = false;
    const switched = prevSessionRef.current !== sessionId;
    prevSessionRef.current = sessionId;
    if (switched) {
      setSummary(null);
    }
    const fetchSummary = () => {
      getSessionUsageSummary(sessionId)
        .then((data) => {
          if (!cancelled) setSummary(data);
        })
        .catch(() => {});
    };
    if (switched) {
      fetchSummary();
      return () => {
        cancelled = true;
      };
    }
    const timer = setTimeout(fetchSummary, 600);
    return () => {
      cancelled = true;
      clearTimeout(timer);
    };
  }, [sessionId, refreshKey]);

  if (!summary || summary.calls === 0) return null;

  const contextTokens = summary.context_tokens ?? 0;
  const contextLimit = summary.context_limit ?? 0;
  const contextRate = contextLimit > 0 ? contextTokens / contextLimit : (summary.context_usage_rate ?? 0);
  const contextPct = Math.round(contextRate * 100);
  const contextPctLabel = contextTokens > 0 && contextPct === 0 ? "<1%" : `${contextPct}%`;
  const contextLevel = contextRate >= 0.85 ? "danger" : contextRate >= 0.7 ? "warning" : "normal";

  const cacheRate = Math.round(summary.cache_hit_rate * 100);
  const nonCachedConsumed = summary.non_cached_tokens + summary.completion_tokens;
  const ringRadius = 5.5;
  const ringCircumference = 2 * Math.PI * ringRadius;
  const ringFill = contextTokens > 0 ? Math.max(0.06, Math.min(1, contextRate)) : 0;
  const ringOffset = ringCircumference * (1 - ringFill);
  const ringStroke =
    contextLevel === "danger"
      ? "var(--danger)"
      : contextLevel === "warning"
        ? "var(--warning)"
        : "var(--brand)";

  const tooltipBody = (
    <div className="space-y-1 text-[11px] tabular-nums">
      <div className="flex items-center justify-between gap-4">
        <span className="text-[var(--text-tertiary)]">当前上下文窗口</span>
        <span className="font-medium text-[var(--text-primary)]">
          {fmtTokens(contextTokens)}
          {contextLimit > 0 ? ` / ${fmtTokens(contextLimit)} (${contextPctLabel})` : ""}
        </span>
      </div>
      <div className="flex items-center justify-between gap-4 pt-1 border-t border-[var(--border-subtle)]">
        <span className="text-[var(--text-tertiary)]">{t("chatStats.total")}</span>
        <span className="text-[var(--text-secondary)]">{summary.total_tokens.toLocaleString()}</span>
      </div>
      <div className="flex items-center justify-between gap-4">
        <span className="text-[var(--text-tertiary)]">输入</span>
        <span className="text-[var(--text-secondary)]">{fmtTokens(summary.prompt_tokens)}</span>
      </div>
      {summary.cached_tokens > 0 && (
        <>
          <div className="flex items-center justify-between gap-4">
            <span className="text-[var(--text-tertiary)]">缓存命中</span>
            <span className="text-[var(--text-secondary)]">
              {fmtTokens(summary.cached_tokens)} ({cacheRate}%)
            </span>
          </div>
          <div className="flex items-center justify-between gap-4">
            <span className="text-[var(--text-tertiary)]">实耗 (非缓存+输出)</span>
            <span className="text-[var(--text-secondary)]">{fmtTokens(nonCachedConsumed)}</span>
          </div>
        </>
      )}
      <div className="flex items-center justify-between gap-4">
        <span className="text-[var(--text-tertiary)]">输出</span>
        <span className="text-[var(--text-secondary)]">
          {fmtTokens(summary.completion_tokens)}
          {summary.reasoning_tokens > 0 ? ` (推理 ${fmtTokens(summary.reasoning_tokens)})` : ""}
        </span>
      </div>
      <div className="flex items-center justify-between gap-4 pt-1 border-t border-[var(--border-subtle)]">
        <span className="text-[var(--text-tertiary)]">耗时 / 调用</span>
        <span className="text-[var(--text-secondary)]">
          {fmtElapsed(summary.elapsed)} · {summary.calls} 次
        </span>
      </div>
    </div>
  );

  return (
    <Tooltip content={tooltipBody} side="top">
      <div
        className="inline-flex items-center gap-1.5 px-2 h-7 rounded-lg text-[11px] text-[var(--text-tertiary)] hover:text-[var(--text-secondary)] hover:bg-[var(--bg-tertiary)]/70 transition-colors select-none tabular-nums cursor-default"
        aria-label="当前上下文窗口"
      >
        <svg width="14" height="14" viewBox="0 0 14 14" className="shrink-0 -rotate-90" aria-hidden="true">
          <circle
            cx="7"
            cy="7"
            r={ringRadius}
            fill="none"
            stroke="var(--border-strong)"
            strokeWidth="1.6"
            opacity="0.6"
          />
          {ringFill > 0 && (
            <circle
              cx="7"
              cy="7"
              r={ringRadius}
              fill="none"
              stroke={ringStroke}
              strokeWidth="1.6"
              strokeLinecap="round"
              strokeDasharray={ringCircumference}
              strokeDashoffset={ringOffset}
            />
          )}
        </svg>
        <span className="font-medium text-[var(--text-secondary)]">{fmtTokens(contextTokens)}</span>
        {contextLimit > 0 && (
          <span
            className={cn(
              "hidden sm:inline",
              contextLevel === "danger"
                ? "text-[var(--danger)]"
                : contextLevel === "warning"
                  ? "text-[var(--warning)]"
                  : "text-[var(--text-tertiary)]",
            )}
          >
            · {contextPctLabel}
          </span>
        )}
      </div>
    </Tooltip>
  );
}
