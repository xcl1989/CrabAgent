import { Check, ChevronDown, Loader2 } from "lucide-react";
import { useEffect, useRef } from "react";
import { useTranslation } from "react-i18next";
import { cn } from "../lib/cn";
import FloatingMenu from "./ui/FloatingMenu";
import type { AcpModelCatalogue, AcpUsageWindow } from "../api/agents";

/**
 * Map a model id onto the quota pool it draws from, as named by `agy usage`
 * (`Gemini Models` / `Claude and GPT models`). Pools are matched by keyword so a
 * reworded pool label still resolves; unknown models fall back to every window.
 */
export function quotaPoolForModel(modelId: string, windows: AcpUsageWindow[]): AcpUsageWindow[] {
  const id = modelId.toLowerCase();
  const family = id.startsWith("claude")
    ? "claude"
    : id.startsWith("gpt") || /^o[134](-|$)/.test(id)
      ? "gpt"
      : id.startsWith("gemini")
        ? "gemini"
        : null;
  if (!family) return windows;
  return windows.filter((w) => w.pool.toLowerCase().includes(family));
}

/**
 * Model picker for an external (ACP) agent such as Antigravity.
 *
 * Lists the account's models as reported by the official CLI (not the litellm
 * providers). The chosen bare model id is kept separate from the internal provider selection and
 * travels to the backend as `req.model`, which the ACP branch maps onto
 * `session/set_config_option`. Shows an explanatory state when the agent binary or
 * login is unavailable so the user knows why the list is empty.
 *
 * The top of the menu shows the account's remaining quota (`agy usage`), grouped by
 * pool (Gemini / Claude+GPT) with the weekly and five-hour windows side by side.
 */
export default function AcpModelPicker({
  catalogue,
  value,
  onChange,
  label,
  open,
  onOpenChange,
  onVerifyAccount,
  variant = "default",
  hideLabel = false,
}: {
  catalogue: AcpModelCatalogue | null;
  value: string;
  onChange: (modelId: string) => void;
  label: string;
  open: boolean;
  onOpenChange: (open: boolean) => void;
  onVerifyAccount?: () => void;
  variant?: "default" | "ghost";
  hideLabel?: boolean;
}) {
  const { t, i18n } = useTranslation();
  const anchorRef = useRef<HTMLDivElement>(null);
  const menuRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (!open) return;
    const closeOnOutside = (event: PointerEvent) => {
      const target = event.target as Node;
      if (!anchorRef.current?.contains(target) && !menuRef.current?.contains(target)) onOpenChange(false);
    };
    document.addEventListener("pointerdown", closeOnOutside);
    return () => document.removeEventListener("pointerdown", closeOnOutside);
  }, [open, onOpenChange]);

  if (!catalogue) {
    return (
      <div className="flex items-center gap-1.5">
        <span className="text-[11px] text-[var(--text-tertiary)]">{label}</span>
        <Loader2 size={12} className="animate-spin text-[var(--text-tertiary)]" />
      </div>
    );
  }
  if (catalogue.verification_required && onVerifyAccount) {
    return (
      <button
        type="button"
        className="rounded-md border border-[var(--brand)] px-2 py-1 text-xs text-[var(--brand)] hover:bg-[var(--brand)]/10"
        onClick={onVerifyAccount}
      >
        {t("agentsPage.verifyGoogleAccount")}
      </button>
    );
  }
  if (!catalogue.available) {
    return (
      <div className="flex items-center gap-1.5" title="agy CLI not found or not signed in">
        <span className="text-[11px] text-[var(--text-tertiary)]">{label}</span>
        <span className="text-[11px] text-[var(--text-tertiary)]">agy unavailable</span>
      </div>
    );
  }

  const current = catalogue.models.find((m) => m.id === value);
  // Lowest remaining window *of the selected model's pool*, so the collapsed button
  // hints at the pressure that model actually faces (Gemini and Claude+GPT are
  // separate pools). Without a selection or for an unknown family, every window counts.
  let lowest: number | null = null;
  let lowestWindow: AcpUsageWindow | null = null;
  for (const w of quotaPoolForModel(value, catalogue.usage?.windows ?? [])) {
    if (lowest === null || w.remaining_percent < lowest) {
      lowest = w.remaining_percent;
      lowestWindow = w;
    }
  }
  const lowestLabel =
    lowestWindow?.kind === "weekly"
      ? t("chatPage.quotaWeekly")
      : lowestWindow?.kind === "five_hour"
        ? t("chatPage.quotaFiveHour")
        : lowestWindow?.label ?? t("chatPage.quotaWeekly");
  const lowestTitle =
    lowestWindow?.resets_at && !lowestWindow.resets_at.startsWith("1970")
      ? `${lowestWindow.pool} · ${lowestLabel} · ${t("chatPage.quotaResets", { time: new Date(lowestWindow.resets_at).toLocaleString(i18n.language) })}`
      : `${lowestWindow?.pool ?? ""} · ${lowestLabel}`;

  return (
    <div ref={anchorRef} className="flex items-center gap-1.5 relative">
      {!hideLabel && <span className="text-[11px] text-[var(--text-tertiary)]">{label}</span>}
      <button
        aria-expanded={open}
        onClick={() => onOpenChange(!open)}
        title={current?.name || t("chatPage.acpAgentDefault")}
        className={cn(
          "flex items-center gap-1 text-xs h-7 pl-2 pr-1.5 rounded-lg transition-colors max-w-[160px] sm:max-w-[220px] focus:outline-none focus-visible:border-[var(--brand)] focus-visible:ring-2 focus-visible:ring-[var(--brand)]/30",
          variant === "ghost"
            ? "bg-transparent border border-transparent text-[var(--text-secondary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)]/80"
            : "bg-[var(--bg-tertiary)] border border-[var(--border)] text-[var(--text-primary)] font-mono",
        )}
      >
        <span className="truncate">{current?.name || t("chatPage.acpAgentDefault")}</span>
        {lowest !== null && (
          <span
            className={cn(
              "text-[10px] font-mono leading-none px-1 py-0.5 rounded",
              lowest <= 10 ? "text-[var(--danger)] bg-[var(--danger)]/10" : "text-[var(--text-tertiary)]",
            )}
            title={lowestTitle}
          >
            {lowest}%
          </span>
        )}
        <ChevronDown size={13} className={cn("text-[var(--text-tertiary)] transition-transform shrink-0", open && "rotate-180")} />
      </button>
      {open && (
        <FloatingMenu
          open={open}
          anchorRef={anchorRef}
          menuRef={menuRef}
          placement="top-end"
          gap={6}
          className="min-w-[260px] rounded-lg border border-[var(--border)] bg-[var(--bg-secondary)] shadow-[var(--shadow-lg)] py-1.5 max-h-80 overflow-y-auto"
        >
          <QuotaSection
            windows={catalogue.usage?.windows ?? null}
            t={t}
            locale={i18n.language}
            // `fetched_at` is epoch seconds from `time.time()` on the server.
            updatedAt={catalogue.usage ? catalogue.usage.fetched_at * 1000 : null}
          />
          <div className="my-1 h-px bg-[var(--border)]" />
          {catalogue.models.map((m) => {
            const isSelected = m.id === value;
            const poolWindows = quotaPoolForModel(m.id, catalogue.usage?.windows ?? []);
            const poolLowest = poolWindows.length
              ? Math.min(...poolWindows.map((w) => w.remaining_percent))
              : null;
            return (
              <button
                key={m.id}
                onClick={() => {
                  onChange(m.id);
                  onOpenChange(false);
                }}
                className={cn(
                  "w-full flex items-center gap-2 px-3 py-1.5 text-xs text-left transition-colors",
                  isSelected ? "bg-[var(--brand-bg)] text-[var(--brand)]" : "text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)]",
                )}
              >
                <span className="flex-1 truncate">{m.name}</span>
                <span className="text-[10px] font-mono text-[var(--text-tertiary)]">{m.id}</span>
                {poolLowest !== null && (
                  <span
                    className={cn(
                      "w-9 text-right text-[10px] font-mono tabular-nums",
                      poolLowest <= 10 ? "text-[var(--danger)]" : poolLowest <= 30 ? "text-[var(--warning)]" : "text-[var(--text-tertiary)]",
                    )}
                  >
                    {poolLowest}%
                  </span>
                )}
                {isSelected && <Check size={13} className="shrink-0 text-[var(--brand)]" />}
              </button>
            );
          })}
        </FloatingMenu>
      )}
    </div>
  );
}

function QuotaSection({
  windows,
  t,
  locale,
  updatedAt,
}: {
  windows: AcpUsageWindow[] | null;
  t: (k: string, o?: Record<string, unknown>) => string;
  locale: string;
  /** Epoch ms of the last successful `agy usage`; shown so the user can judge freshness. */
  updatedAt: number | null;
}) {
  if (!windows || windows.length === 0) {
    return <div className="px-3 py-1.5 text-[11px] text-[var(--text-tertiary)]">{t("chatPage.quotaUnavailable")}</div>;
  }
  const pools = new Map<string, AcpUsageWindow[]>();
  for (const w of windows) pools.set(w.pool, [...(pools.get(w.pool) ?? []), w]);
  const fmt = (iso: string | null) => {
    if (!iso) return t("chatPage.quotaUnknown");
    const d = new Date(iso);
    return t("chatPage.quotaResets", {
      time: d.toLocaleString(locale, { month: "short", day: "numeric", hour: "2-digit", minute: "2-digit" }),
    });
  };
  return (
    <div className="px-3 py-2 space-y-2">
      <div className="flex items-center justify-between gap-2">
        <span className="text-[10px] uppercase tracking-wide text-[var(--text-tertiary)]">
          {t("chatPage.quotaPools")}
        </span>
        {updatedAt && (
          <span className="text-[10px] text-[var(--text-tertiary)]" title={t("chatPage.quotaAutoRefresh")}>
            {t("chatPage.quotaUpdatedAt", {
              time: new Date(updatedAt).toLocaleTimeString(locale, { hour: "2-digit", minute: "2-digit" }),
            })}
          </span>
        )}
      </div>
      {[...pools.entries()].map(([pool, ws]) => (
        <div key={pool}>
          <div className="text-[10px] uppercase tracking-wide text-[var(--text-tertiary)] mb-1">{pool}</div>
          <div className="grid grid-cols-2 gap-2">
            {ws.map((w) => (
              <div key={w.label} title={w.label}>
                <div className="flex items-baseline justify-between text-[11px]">
                  <span className="text-[var(--text-secondary)]">
                    {w.kind === "weekly" ? t("chatPage.quotaWeekly") : w.kind === "five_hour" ? t("chatPage.quotaFiveHour") : w.label}
                  </span>
                  <span
                    className={cn("font-mono", w.remaining_percent <= 10 ? "text-[var(--danger)]" : w.remaining_percent <= 30 ? "text-[var(--warning)]" : "text-[var(--text-primary)]")}
                  >
                    {w.remaining_percent}%
                  </span>
                </div>
                <div className="h-1 mt-0.5 rounded-full bg-[var(--bg-tertiary)] overflow-hidden">
                  <div
                    className={cn("h-full rounded-full", w.remaining_percent <= 10 ? "bg-[var(--danger)]" : w.remaining_percent <= 30 ? "bg-[var(--warning)]" : "bg-[var(--brand)]")}
                    style={{ width: `${w.remaining_percent}%` }}
                  />
                </div>
                <div className="text-[10px] text-[var(--text-tertiary)] mt-0.5 truncate">{fmt(w.resets_at)}</div>
              </div>
            ))}
          </div>
        </div>
      ))}
    </div>
  );
}
