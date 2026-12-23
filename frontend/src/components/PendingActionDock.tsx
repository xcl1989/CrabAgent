import { memo, useEffect, useMemo, useRef, useState } from "react";
import { useTranslation } from "react-i18next";
import { ChevronLeft, ChevronRight, Check, GitBranch, MessageSquare, ShieldAlert, X } from "lucide-react";
import type { ChatMessage } from "./MessageItem";
import { parseApproval, shouldCollapse } from "../lib/toolApproval";
import { cn } from "../lib/cn";

/**
 * True for an unresolved tool approval or agent question that should be
 * handled exclusively by PendingActionDock (and hidden inline in ChatPanel
 * until resolved so the user never sees two stacked approval cards).
 */
export function isPendingActionMessage(m: ChatMessage): boolean {
  if (!m.confirm_id || m.confirmed !== undefined) return false;
  if (m.role === "tool_confirm") return true;
  if (m.role === "user_input") return m.input_answer === undefined;
  return false;
}

interface Props {
  messages: ChatMessage[];
  onToolConfirm?: (confirmId: string, approved: boolean) => void;
  onUserInput?: (inputId: string, answer: string) => Promise<boolean> | void;
  shortcutsBlocked?: boolean;
}

/**
 * Sticky floating action dock anchored directly above the Composer whenever
 * there is an unresolved tool approval or agent question. Prevents users from
 * missing pending prompts while reading earlier messages, and supports keyboard
 * shortcuts (⌘↵ / Ctrl+↵ to allow, Esc to deny).
 */
export const PendingActionDock = memo(function PendingActionDock({
  messages,
  onToolConfirm,
  onUserInput,
  shortcutsBlocked,
}: Props) {
  const { t, i18n } = useTranslation();
  const dockRef = useRef<HTMLDivElement>(null);
  const pending = useMemo(
    () => messages.filter(isPendingActionMessage),
    [messages],
  );

  const [selectedId, setSelectedId] = useState<string>();
  const index = Math.max(0, pending.findIndex(m => m.confirm_id === selectedId));
  const active = pending[index];
  const [drafts, setDrafts] = useState<Map<string, { text: string; choices: Set<number> }>>(() => new Map());
  const [busy, setBusy] = useState<string>();
  const [errorId, setErrorId] = useState<string>();
  const zh = i18n.language.startsWith("zh");
  useEffect(() => {
    if (!drafts.size) return;
    const ids = new Set(pending.map(m => m.confirm_id));
    if ([...drafts.keys()].some(id => !ids.has(id))) {
      setDrafts(current => new Map([...current].filter(([id]) => ids.has(id))));
    }
  }, [pending, drafts]);
  const [expanded, setExpanded] = useState(false);
  const [showDetails, setShowDetails] = useState(false);
  const isComposingRef = useRef(false);

  // Keep each question’s answer when paging between requests.
  useEffect(() => {
    if (dockRef.current) dockRef.current.scrollTop = 0;
    setExpanded(false);
    setShowDetails(false);
  }, [active?.confirm_id]);

  // Keyboard shortcuts for pending tool approvals: ⌘↵ / Ctrl+↵ approves, Esc denies
  // (only when focus isn't inside an unrelated dialog/input that handles Escape).
  useEffect(() => {
    if (shortcutsBlocked || !active || active.role !== "tool_confirm" || !active.confirm_id || !onToolConfirm) return;
    const confirmId = active.confirm_id;
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.defaultPrevented || e.repeat || e.isComposing || e.keyCode === 229 || document.hidden) return;
      if (!dockRef.current?.getClientRects().length) return;
      if (document.querySelector('[role="dialog"], [role="alertdialog"], dialog[open], [role="menu"]')) return;
      const target = e.target instanceof Element ? e.target : document.activeElement;
      if (target?.closest('input, textarea, select, [contenteditable], [role="textbox"]')) return;
      if ((e.metaKey || e.ctrlKey) && e.key === "Enter") {
        e.preventDefault();
        onToolConfirm(confirmId, true);
      } else if (e.key === "Escape") {
        e.preventDefault();
        onToolConfirm(confirmId, false);
      }
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [active, onToolConfirm, shortcutsBlocked]);

  if (!active || !active.confirm_id) return null;

  const confirmId = active.confirm_id;
  const totalPending = pending.length;
  const pager = totalPending > 1 && (
    <div className="flex shrink-0 items-center text-xs tabular-nums text-[var(--text-secondary)]">
      <button type="button" className="p-1 disabled:opacity-30" disabled={!index || !!busy}
        aria-label={zh ? "上一项" : "Previous request"} onClick={() => setSelectedId(pending[index - 1].confirm_id)}><ChevronLeft size={16} /></button>
      <span aria-live="polite">{index + 1} / {totalPending}</span>
      <button type="button" className="p-1 disabled:opacity-30" disabled={index === totalPending - 1 || !!busy}
        aria-label={zh ? "下一项" : "Next request"} onClick={() => setSelectedId(pending[index + 1].confirm_id)}><ChevronRight size={16} /></button>
    </div>
  );

  if (active.role === "tool_confirm") {
    if (!onToolConfirm) return null;
    const view = parseApproval(active.tool_name, active.args_summary, i18n.language);
    const agent = active.origin?.display_name || active.tool_name || "Tool";
    const heading = view.action || t("toolResult.tool");
    const isMac = typeof navigator !== "undefined" && /Mac|iPhone|iPad/i.test(navigator.platform || navigator.userAgent);
    const long = shouldCollapse(view.detail);
    const detail = long && !expanded ? `${view.detail.slice(0, 160)}…` : view.detail;

    return (
      <div
        ref={dockRef}
        role="region"
        aria-label={t("chatPanel.approvalRequired", "Pending approval")}
        className="mb-2 max-h-[40dvh] overflow-y-auto overscroll-contain [overflow-wrap:anywhere] rounded-2xl border border-[var(--warning-border)] bg-[var(--bg-elevated)] shadow-[var(--shadow-md)] px-3.5 py-2.5 animate-slide-up"
      >
        <div className="flex items-center gap-2 min-w-0">
          <ShieldAlert size={14} className="text-[var(--warning)] shrink-0" />
          <div className="min-w-0 flex-1 flex items-center gap-1.5 text-xs">
            <span className="font-semibold text-[var(--text-primary)] truncate">{agent}</span>
            <span className="text-[var(--text-secondary)] truncate">· {heading}</span>
            {active.origin?.display_name && (
              <span className="shrink-0 inline-flex items-center gap-1 px-1.5 py-0.5 rounded text-[10px] font-medium bg-[var(--brand-bg)] text-[var(--brand)]">
                <GitBranch size={9} />
                {active.origin.display_name}
              </span>
            )}
          </div>
          {pager}
        </div>

        {detail && (
          <pre
            className={cn(
              "mt-2 px-2.5 py-1.5 rounded-lg bg-[var(--code-bg)] border border-[var(--code-border)] text-[11.5px] font-mono text-[var(--text-primary)] whitespace-pre-wrap break-all overflow-y-auto m-0",
              expanded ? "max-h-56" : "max-h-20",
            )}
          >
            {detail}
          </pre>
        )}

        {(long || view.extra.length > 0) && (
          <div className="flex items-center gap-3 mt-1.5 text-[11px]">
            {long && (
              <button
                type="button"
                onClick={() => setExpanded((v) => !v)}
                className="text-[var(--brand)] hover:underline"
              >
                {expanded ? t("chatPanel.approvalCollapse") : t("chatPanel.approvalExpand")}
              </button>
            )}
            {view.extra.length > 0 && (
              <button
                type="button"
                onClick={() => setShowDetails((v) => !v)}
                className="text-[var(--text-tertiary)] hover:text-[var(--text-secondary)] hover:underline"
              >
                {showDetails ? t("chatPanel.approvalHideDetails") : t("chatPanel.approvalDetails")}
              </button>
            )}
          </div>
        )}

        {showDetails && view.extra.length > 0 && (
          <dl className="mt-1.5 grid grid-cols-[auto_1fr] gap-x-3 gap-y-1 text-[11px]">
            {view.extra.map((item) => (
              <div key={item.label} className="contents">
                <dt className="text-[var(--text-tertiary)]">{item.label}</dt>
                <dd className="font-mono text-[var(--text-secondary)] break-all">{item.value}</dd>
              </div>
            ))}
          </dl>
        )}

        <div className="sticky bottom-0 bg-[var(--bg-elevated)] mt-2.5 flex items-center justify-between gap-2 flex-wrap">
          <div className="flex flex-col gap-0.5">
            <span className="text-[10.5px] text-[var(--text-tertiary)] hidden sm:inline">
              {isMac ? "⌘↵" : "Ctrl+↵"} {t("chatPanel.approvalAllow")} · Esc {t("chatPanel.approvalDeny")}
            </span>
            {active.tool_name === "antigravity_delegate" && (
              <span className="text-[10px] text-[var(--text-tertiary)]">
                {t("chatPanel.approvalRememberHint")}
              </span>
            )}
          </div>
          <div className="flex items-center gap-1.5 ml-auto">
            <button
              type="button"
              onClick={() => onToolConfirm(confirmId, false)}
              className="inline-flex items-center gap-1 h-7 px-2.5 rounded-lg text-xs font-medium text-[var(--text-secondary)] hover:text-[var(--danger)] hover:bg-[var(--danger-bg)] border border-transparent transition-colors"
            >
              <X size={12} />
              {t("chatPanel.approvalDeny")}
            </button>
            <button
              type="button"
              onClick={() => onToolConfirm(confirmId, true)}
              className="inline-flex items-center gap-1 h-7 px-3 rounded-lg text-xs font-medium bg-[var(--brand)] text-[var(--text-on-brand)] hover:bg-[var(--brand-hover)] shadow-[var(--shadow-sm)] transition-colors"
            >
              <Check size={12} />
              {t("chatPanel.approvalAllow")}
            </button>
          </div>
        </div>
      </div>
    );
  }

  // Pending user_input question
  if (!onUserInput) return null;
  const options = active.options ?? [];
  const multiple = active.input_multiple === true;
  const recommended = active.input_recommended;
  const ordered =
    recommended && options.includes(recommended) && options[0] !== recommended
      ? [recommended, ...options.filter((o) => o !== recommended)]
      : options;

  const draft = drafts.get(confirmId) ?? { text: "", choices: new Set<number>() };
  const { text: customText, choices: selected } = draft;
  const save = (changes: Partial<typeof draft>) => {
    setDrafts(prev => new Map(prev).set(confirmId, { ...draft, ...changes }));
    setErrorId(undefined);
  };
  const submit = async (answer: string) => {
    if (busy) return;
    setBusy(confirmId);
    setErrorId(undefined);
    try {
      if (await onUserInput(confirmId, answer) === false) setErrorId(confirmId);
    } catch {
      setErrorId(confirmId);
    } finally {
      setBusy(undefined);
    }
  };
  const toggleOption = (idx: number) => {
    const choices = new Set(selected);
    if (choices.has(idx)) choices.delete(idx);
    else choices.add(idx);
    save({ choices });
  };

  const submitCustom = () => {
    const trimmed = customText.trim();
    if (!trimmed) return;
    void submit(trimmed);
  };

  const submitMulti = () => {
    if (selected.size === 0) return;
    const chosen = Array.from(selected)
      .sort((a, b) => a - b)
      .map((i) => ordered[i])
      .join(", ");
    void submit(chosen);
  };

  return (
    <div
      ref={dockRef}
      role="region"
      aria-busy={busy === confirmId}
      aria-label={t("chatPanel.questionRequired", "Pending question")}
      className="mb-2 max-h-[40dvh] overflow-y-auto overscroll-contain [overflow-wrap:anywhere] rounded-2xl border border-[var(--accent-border)] bg-[var(--bg-elevated)] shadow-[var(--shadow-md)] px-3.5 py-2.5 animate-slide-up"
    >
      <div className="flex items-start gap-2">
        <MessageSquare size={14} className="text-[var(--accent)] mt-0.5 shrink-0" />
        <div className="min-w-0 flex-1">
          {active.input_header && (
            <div className="text-[10px] font-semibold uppercase tracking-wide text-[var(--text-tertiary)] mb-0.5">
              {active.input_header}
            </div>
          )}
          <div className="text-xs font-medium text-[var(--text-primary)] leading-5">
            {active.content}
          </div>
        </div>
        {pager}
      </div>

      <fieldset disabled={!!busy} className="min-w-0">
      {ordered.length > 0 && (
        <div className="mt-2 flex flex-wrap gap-1.5">
          {ordered.map((opt, idx) => {
            const isChecked = selected.has(idx);
            const isRec = opt === recommended;
            return (
              <button
                key={idx}
                type="button"
                aria-pressed={multiple ? isChecked : undefined}
                onClick={() => (multiple ? toggleOption(idx) : void submit(opt))}
                className={cn(
                  "inline-flex min-w-0 max-w-full items-center gap-1.5 px-2.5 py-1 rounded-lg text-xs border transition-colors text-left",
                  isChecked || isRec
                    ? "bg-[var(--brand-bg)] border-[var(--brand-border)] text-[var(--text-primary)] hover:border-[var(--brand)]"
                    : "bg-[var(--bg-secondary)] border-[var(--border)] text-[var(--text-secondary)] hover:text-[var(--text-primary)] hover:border-[var(--border-strong)]",
                )}
              >
                {multiple && (
                  <span
                    className={cn(
                      "w-3 h-3 rounded-sm border flex items-center justify-center shrink-0",
                      isChecked
                        ? "border-[var(--brand)] bg-[var(--brand)] text-white"
                        : "border-[var(--border-strong)]",
                    )}
                  >
                    {isChecked && <Check size={9} strokeWidth={3} />}
                  </span>
                )}
                <span className="min-w-0 [overflow-wrap:anywhere]">{opt}</span>
                {isRec && (
                  <span className="text-[10px] font-medium text-[var(--brand)]">
                    {t("chatPanel.recommendedTag")}
                  </span>
                )}
              </button>
            );
          })}
          {multiple && (
            <button
              type="button"
              disabled={selected.size === 0}
              onClick={submitMulti}
              className="px-2.5 py-1 rounded-lg text-xs font-medium bg-[var(--brand)] text-[var(--text-on-brand)] disabled:opacity-40 hover:bg-[var(--brand-hover)] transition-colors"
            >
              {t("chatPanel.confirmMulti")} ({selected.size})
            </button>
          )}
        </div>
      )}

      <div className="sticky bottom-0 bg-[var(--bg-elevated)] pt-2">
        {errorId === confirmId && <p role="alert" className="mb-1 text-xs text-[var(--danger)]">
          {zh ? "提交失败，已保留答案，请重试。" : "Submission failed. Your answer is saved. Try again."}
        </p>}
        <div className="flex items-center gap-1.5">
        <input
          aria-label={t("chatPanel.typeAnswer")}
          type="text"
          value={customText}
          onChange={(e) => save({ text: e.target.value })}
          onCompositionStart={() => { isComposingRef.current = true; }}
          onCompositionEnd={() => { isComposingRef.current = false; }}
          onKeyDown={(e) => {
            if (e.key !== "Enter" || e.shiftKey) return;
            if (e.nativeEvent.isComposing || isComposingRef.current || e.nativeEvent.keyCode === 229) return;
            e.preventDefault();
            submitCustom();
          }}
          placeholder={t("chatPanel.typeAnswer")}
          className="min-w-0 flex-1 h-8 px-2.5 text-xs rounded-lg bg-[var(--bg-primary)] border border-[var(--border)] text-[var(--text-primary)] placeholder:text-[var(--text-tertiary)] focus:outline-none focus:border-[var(--brand)]"
        />
        <button
          type="button"
          onClick={submitCustom}
          disabled={!customText.trim()}
          className="h-7 px-2.5 rounded-lg text-xs font-medium bg-[var(--brand)] text-[var(--text-on-brand)] disabled:opacity-40 hover:bg-[var(--brand-hover)] transition-colors"
        >
          {busy === confirmId ? (zh ? "提交中…" : "Sending…") : t("common.send")}
        </button>
        </div>
      </div>
      </fieldset>
    </div>
  );
});
