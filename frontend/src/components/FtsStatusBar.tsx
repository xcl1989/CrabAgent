import { Loader2 } from "lucide-react";
import { useTranslation } from "react-i18next";

/** Inline in the title bar, never over the composer or stop control. */
export function FtsStatusBar({ done, total }: { done: number; total: number }) {
  const { i18n } = useTranslation();
  if (total <= 0 || done >= total) return null;
  const label = i18n.language.startsWith("zh") ? "索引消息" : "Indexing messages";
  return (
    <div role="progressbar" aria-label={label} aria-valuenow={done} aria-valuemax={total}
      title={`${label} ${done} / ${total}`}
      className="flex items-center gap-1.5 text-[11px] text-[var(--text-secondary)] tabular-nums sm:mr-2">
      <Loader2 size={13} className="motion-safe:animate-spin text-[var(--brand)]" />
      <span className="hidden lg:inline">{label} {Math.floor(done * 100 / total)}%</span>
    </div>
  );
}
