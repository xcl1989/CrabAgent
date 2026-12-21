import { Search, X } from "lucide-react";
import { useRef } from "react";
import { useTranslation } from "react-i18next";

export function ListSearch({ value, onChange, label, placeholder = label }: {
  value: string; onChange: (value: string) => void; label: string; placeholder?: string;
}) {
  const { t } = useTranslation();
  const field = useRef<HTMLInputElement>(null);
  const clear = () => { onChange(""); field.current?.focus(); };
  return <div className="relative flex min-w-0 flex-1 items-center text-[var(--text-tertiary)]">
    <Search size={14} className="absolute left-2.5 pointer-events-none" />
    <input ref={field} aria-label={label} value={value} placeholder={placeholder}
      onChange={event => onChange(event.target.value)}
      onKeyDown={event => {
        if (event.key === "Escape" && value && !event.nativeEvent.isComposing) {
          event.stopPropagation(); clear();
        }
      }}
      className="w-full min-w-0 rounded-lg border border-[var(--border)] bg-[var(--bg-primary)] py-2 pl-8 pr-9 text-xs text-[var(--text-primary)] outline-none focus:border-[var(--brand)] focus:ring-2 focus:ring-[var(--brand-bg)]" />
    {value && <button type="button" aria-label={t("common.clearQuery")} onClick={clear}
      className="absolute right-0 grid size-8 place-items-center rounded-lg hover:text-[var(--text-primary)]"><X size={14} /></button>}
  </div>;
}
