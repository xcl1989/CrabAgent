import { Button } from "./ui";
import { cn } from "../lib/cn";
import type { NormalizedProviderQuota, NormalizedQuotaWindow } from "../api/quota";

/**
 * Format a unified Chinese countdown string for reset times across all providers.
 * Prefers `reset_at` (recomputed dynamically from now) and falls back to `reset_after_seconds`.
 */
export function formatResetCountdown(resetAfterSeconds?: number | null, resetAt?: string | null): {
  countdown: string;
  exactTitle: string;
} {
  let secs: number | null = null;
  let exactTitle = "";

  if (resetAt) {
    const parsed = Date.parse(resetAt);
    if (Number.isFinite(parsed)) {
      secs = Math.max(0, Math.floor((parsed - Date.now()) / 1000));
      exactTitle = `重置时间：${new Date(parsed).toLocaleString("zh-CN")}`;
    }
  }
  if (secs === null && typeof resetAfterSeconds === "number" && Number.isFinite(resetAfterSeconds)) {
    secs = Math.max(0, Math.floor(resetAfterSeconds));
    exactTitle = `重置时间：${new Date(Date.now() + secs * 1000).toLocaleString("zh-CN")}`;
  }
  if (secs === null) {
    return { countdown: "", exactTitle: "" };
  }
  if (secs < 60) {
    return { countdown: "即将重置", exactTitle };
  }
  const totalMin = Math.floor(secs / 60);
  const days = Math.floor(totalMin / 1440);
  const hours = Math.floor((totalMin % 1440) / 60);
  const mins = totalMin % 60;
  if (days > 0) {
    return { countdown: hours > 0 ? `${days} 天 ${hours} 小时后重置` : `${days} 天后重置`, exactTitle };
  }
  if (hours > 0) {
    return { countdown: mins > 0 ? `${hours} 小时 ${mins} 分后重置` : `${hours} 小时后重置`, exactTitle };
  }
  return { countdown: `${totalMin} 分钟后重置`, exactTitle };
}

function currencyMeta(code: string): { symbol: string; name: string } {
  switch (code.toUpperCase()) {
    case "CNY":
    case "RMB":
      return { symbol: "¥", name: "人民币" };
    case "USD":
      return { symbol: "$", name: "美元" };
    case "EUR":
      return { symbol: "€", name: "欧元" };
    default:
      return { symbol: code ? `${code} ` : "", name: code || "账户余额" };
  }
}

function statusDotClass(status: NormalizedProviderQuota["status"]): string {
  switch (status) {
    case "ok":
      return "bg-emerald-500";
    case "warning":
      return "bg-amber-500";
    case "critical":
    case "exhausted":
    case "unavailable":
      return "bg-[var(--danger)]";
  }
}

function remainingColors(remainingPct: number): { bar: string; text: string } {
  if (remainingPct <= 15) {
    return { bar: "bg-[var(--danger)]", text: "text-[var(--danger)]" };
  }
  if (remainingPct <= 30) {
    return { bar: "bg-amber-500", text: "text-amber-500" };
  }
  return { bar: "bg-[var(--brand)]", text: "text-[var(--text-primary)]" };
}

function QuotaWindowRow({ win }: { win: NormalizedQuotaWindow }) {
  const rem = Math.max(0, Math.min(100, win.remaining_percent));
  const used = Math.max(0, Math.min(100, win.used_percent));
  const { bar, text } = remainingColors(rem);
  const { countdown, exactTitle } = formatResetCountdown(win.reset_after_seconds, win.reset_at);

  const leftNote =
    win.remaining_value != null && win.limit_value != null
      ? `剩余 ${win.remaining_value} / ${win.limit_value}${win.unit ? ` ${win.unit}` : ""}`
      : `已用 ${used.toFixed(1)}%`;

  return (
    <div className="space-y-1.5">
      <div className="flex items-baseline justify-between gap-2">
        <span className="text-[11px] font-medium text-[var(--text-secondary)] truncate">{win.label}</span>
        <span className={cn("text-[11px] font-semibold tabular-nums shrink-0", text)}>
          剩余 {rem.toFixed(1)}%
        </span>
      </div>
      <div className="h-1.5 rounded-full bg-[var(--bg-tertiary)] overflow-hidden">
        <div
          className={cn("h-full rounded-full transition-all duration-500", bar)}
          style={{ width: `${rem}%` }}
        />
      </div>
      <div className="flex items-center justify-between gap-2 text-[10px] text-[var(--text-tertiary)] tabular-nums">
        <span>{leftNote}</span>
        {countdown && (
          <span title={exactTitle} className="truncate">
            {countdown}
          </span>
        )}
      </div>
    </div>
  );
}

/**
 * Unified Provider Quota & Balance Card:
 * - `kind === "balance"` renders a clean monetary asset card (no progress bar).
 * - `kind === "quota"` renders a remaining-first compact progress list (Form A).
 */
export function ProviderQuotaCard({
  data,
  onConsumeReset,
  resetBusy = false,
}: {
  data: NormalizedProviderQuota;
  onConsumeReset?: () => void;
  resetBusy?: boolean;
}) {
  const headerRight = data.plan || (data.kind === "balance" ? "按量计费" : "");

  if (data.kind === "balance") {
    return (
      <div className="p-3 rounded-lg bg-[var(--bg-secondary)] border border-[var(--border)] text-[11px] space-y-2.5">
        <div className="flex items-center justify-between gap-2">
          <div className="flex items-center gap-1.5 min-w-0">
            <span className={cn("w-2 h-2 rounded-full shrink-0", statusDotClass(data.status))} />
            <span className="text-[var(--text-primary)] font-medium truncate">{data.status_label}</span>
          </div>
          {headerRight && (
            <span className="px-1.5 py-0.5 rounded bg-[var(--bg-tertiary)] text-[var(--text-secondary)] border border-[var(--border)] font-medium text-[10px] shrink-0">
              {headerRight}
            </span>
          )}
        </div>

        {data.balances.length === 0 ? (
          <div className="text-[var(--text-tertiary)]">暂无余额明细</div>
        ) : (
          <div className="space-y-2">
            {data.balances.map((b, idx) => {
              const { symbol, name } = currencyMeta(b.currency);
              return (
                <div
                  key={`${b.currency}-${idx}`}
                  className={cn(
                    "space-y-1",
                    idx > 0 && "pt-2 border-t border-[var(--border)]"
                  )}
                >
                  <div className="flex items-baseline justify-between gap-2">
                    <span className="text-base font-semibold tracking-tight tabular-nums text-[var(--text-primary)]">
                      {symbol}
                      {b.total}
                    </span>
                    <span className="text-[10px] text-[var(--text-tertiary)]">{name}</span>
                  </div>
                  <div className="flex items-center gap-3 text-[10px] text-[var(--text-tertiary)] tabular-nums">
                    <span>
                      充值 {symbol}
                      {b.topped_up}
                    </span>
                    <span>·</span>
                    <span>
                      赠送 {symbol}
                      {b.granted}
                    </span>
                  </div>
                </div>
              );
            })}
          </div>
        )}
      </div>
    );
  }

  // Group windows when `group` is provided (e.g. Antigravity ACP pools); otherwise flat list.
  const hasGroups = data.windows.some((w) => Boolean(w.group));
  const groupedWindows: Array<{ group: string; items: NormalizedQuotaWindow[] }> = [];
  if (hasGroups) {
    const map = new Map<string, NormalizedQuotaWindow[]>();
    for (const w of data.windows) {
      const key = w.group || "";
      const list = map.get(key) ?? [];
      list.push(w);
      map.set(key, list);
    }
    for (const [group, items] of map.entries()) {
      groupedWindows.push({ group, items });
    }
  } else {
    groupedWindows.push({ group: "", items: data.windows });
  }

  return (
    <div className="p-3 rounded-lg bg-[var(--bg-secondary)] border border-[var(--border)] text-[11px] space-y-2.5">
      {/* Unified header */}
      <div className="flex items-center justify-between gap-2">
        <div className="flex items-center gap-1.5 min-w-0">
          <span className={cn("w-2 h-2 rounded-full shrink-0", statusDotClass(data.status))} />
          <span className="text-[var(--text-primary)] font-medium shrink-0">{data.status_label}</span>
          {data.account && (
            <span className="text-[var(--text-tertiary)] truncate">· {data.account}</span>
          )}
        </div>
        {headerRight && (
          <span className="px-1.5 py-0.5 rounded bg-[var(--brand-bg)] text-[var(--brand)] border border-[var(--brand-border)] font-medium uppercase text-[10px] shrink-0">
            {headerRight}
          </span>
        )}
      </div>

      {/* Windows (Form A: compact remaining-first progress list) */}
      {data.error ? (
        <div className="pt-2 border-t border-[var(--border)] text-[var(--danger)]">{data.error}</div>
      ) : data.windows.length > 0 ? (
        <div className="pt-2 border-t border-[var(--border)] space-y-3">
          {groupedWindows.map(({ group, items }, gIdx) => (
            <div key={group || gIdx} className={cn("space-y-2.5", gIdx > 0 && "pt-2 border-t border-[var(--border)]")}>
              {group && (
                <div className="text-[10px] uppercase tracking-wide text-[var(--text-tertiary)] font-medium">
                  {group}
                </div>
              )}
              {items.map((win) => (
                <QuotaWindowRow key={win.id} win={win} />
              ))}
            </div>
          ))}
        </div>
      ) : (
        <div className="pt-2 border-t border-[var(--border)] text-[var(--text-tertiary)]">
          当前暂无周期窗口数据
        </div>
      )}

      {/* Optional extra monetary credits (e.g. ChatGPT Credits) */}
      {data.credits && (
        <div className="pt-2 border-t border-[var(--border)] flex items-center justify-between text-[10px] text-[var(--text-tertiary)]">
          <span>额外 Credits</span>
          <span className="text-[var(--text-primary)] font-medium tabular-nums">
            {data.credits.unlimited
              ? "无限"
              : data.credits.has_credits
                ? `余额 ${data.credits.balance || "—"}`
                : "无"}
          </span>
        </div>
      )}

      {/* Optional manual reset credits (ChatGPT) */}
      {data.banked_resets && (
        <div className="pt-2 border-t border-[var(--border)] space-y-1.5">
          <div className="flex items-center justify-between">
            <span className="text-[var(--text-secondary)] font-medium">手动重置卡</span>
            <span
              className={cn(
                "text-[10px] px-1.5 py-0.5 rounded font-medium",
                (data.banked_resets.available_count ?? 0) > 0
                  ? "bg-[var(--success-bg)] text-[var(--success)]"
                  : "bg-[var(--bg-tertiary)] text-[var(--text-tertiary)]"
              )}
            >
              {data.banked_resets.available_count ?? 0} 张可用
            </span>
          </div>
          {data.banked_resets.credits && data.banked_resets.credits.length > 0 && (
            <div className="space-y-1">
              {data.banked_resets.credits.map((c, idx) => (
                <div key={c.id || idx} className="flex justify-between text-[10px] text-[var(--text-tertiary)]">
                  <span>{c.reset_type === "codex_rate_limits" ? "Codex 限流重置" : c.reset_type || "限流重置"}</span>
                  {c.expires_at && <span>到期：{new Date(c.expires_at).toLocaleDateString("zh-CN")}</span>}
                </div>
              ))}
            </div>
          )}
          {(data.banked_resets.available_count ?? 0) > 0 && onConsumeReset && (
            <Button
              variant="brand"
              size="sm"
              onClick={onConsumeReset}
              loading={resetBusy}
              className="w-full mt-1"
            >
              {resetBusy ? "重置中..." : "立即使用重置卡"}
            </Button>
          )}
        </div>
      )}
    </div>
  );
}
