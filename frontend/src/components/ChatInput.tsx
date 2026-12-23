import { memo, useState, useRef, useCallback, type ReactNode } from "react";
import { ArrowUp, Square, Paperclip, Bot, Target } from "lucide-react";
import { useTranslation } from "react-i18next";
import { cn } from "../lib/cn";
import { Button, Textarea } from "./ui";

interface Props {
  sending: boolean;
  replaying: boolean;
  onSend: (text: string) => void | boolean | Promise<void | boolean>;
  onAbort: () => void;
  onFileUpload: () => void;
  onFilePaste: (e: React.ClipboardEvent) => void;
  onDelegateOpen: () => void;
  showDelegate?: boolean;
  onGoalOpen?: () => void;
  hasGoal?: boolean;
  hasAttachments?: boolean;
  /** Optional controlled draft value (e.g. per-session draft persistence) */
  value?: string;
  onValueChange?: (value: string) => void;
  /** Optional slots embedded inside the unified composer card */
  topSlot?: ReactNode;
  toolbarLeft?: ReactNode;
  toolbarRight?: ReactNode;
}

function ChatInputBase({
  sending,
  replaying,
  onSend,
  onAbort,
  onFileUpload,
  onFilePaste,
  onDelegateOpen,
  showDelegate,
  onGoalOpen,
  hasGoal,
  hasAttachments = false,
  value,
  onValueChange,
  topSlot,
  toolbarLeft,
  toolbarRight,
}: Props) {
  const { t } = useTranslation();
  const [internalInput, setInternalInput] = useState("");
  const isControlled = value !== undefined;
  const input = isControlled ? value : internalInput;
  const setInput = useCallback(
    (next: string) => {
      if (isControlled) onValueChange?.(next);
      else setInternalInput(next);
    },
    [isControlled, onValueChange],
  );
  const inputRef = useRef<HTMLTextAreaElement>(null);
  const isComposingRef = useRef(false);

  const canSend = !replaying && (input.trim().length > 0 || hasAttachments);

  const handleSend = useCallback(() => {
    const text = input.trim();
    if (!text && !hasAttachments) return;
    const res = onSend(text);
    // Controlled callers manage clearing on success/cancel; uncontrolled clears immediately
    if (!isControlled && res !== false) {
      setInternalInput("");
    }
  }, [input, hasAttachments, onSend, isControlled]);

  const handleKeyDown = useCallback(
    (e: React.KeyboardEvent) => {
      if (e.key !== "Enter" || e.shiftKey) return;
      if (e.nativeEvent.isComposing || isComposingRef.current || e.nativeEvent.keyCode === 229) return;
      e.preventDefault();
      handleSend();
    },
    [handleSend],
  );

  const iconBtnClass =
    "h-7 w-7 rounded-lg text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)]/80 border-transparent shadow-none";

  return (
    <div className="chat-composer-card w-full min-w-0 flex flex-col">
      {topSlot && <div className="px-3.5 pt-3 pb-0.5">{topSlot}</div>}

      <Textarea
        value={input}
        onChange={(e) => setInput(e.target.value)}
        onCompositionStart={() => {
          isComposingRef.current = true;
        }}
        onCompositionEnd={() => {
          isComposingRef.current = false;
        }}
        onKeyDown={handleKeyDown}
        onPaste={onFilePaste}
        placeholder={t("chat.placeholder")}
        disabled={replaying}
        ref={inputRef}
        data-chat-input="true"
        autoGrow
        minRows={1}
        maxRows={6}
        wrapperClassName="w-full min-w-0"
        className="min-h-[42px] px-4 pt-3 pb-1.5 border-0! bg-transparent! focus:bg-transparent! focus:ring-0! text-[14px] leading-relaxed"
      />

      <div className="flex flex-wrap items-center justify-between gap-1.5 px-2.5 pb-2.5 pt-1">
        <div className="flex items-center gap-0.5 flex-wrap min-w-0">
          <Button
            size="icon"
            variant="ghost"
            onClick={onFileUpload}
            disabled={sending || replaying}
            title={t("chat.attachFile")}
            aria-label={t("chat.attachFile")}
            className={iconBtnClass}
          >
            <Paperclip size={15} />
          </Button>
          {onGoalOpen && (
            <Button
              size="icon"
              variant="ghost"
              onClick={onGoalOpen}
              disabled={sending || replaying}
              title={hasGoal ? "管理目标" : "创建目标"}
              aria-label={hasGoal ? "管理目标" : "创建目标"}
              className={cn(iconBtnClass, hasGoal && "text-[var(--brand)] bg-[var(--brand-bg)]")}
            >
              <Target size={15} />
            </Button>
          )}
          {showDelegate && (
            <Button
              size="icon"
              variant="ghost"
              onClick={onDelegateOpen}
              disabled={sending || replaying}
              title={t("chat.delegate")}
              aria-label={t("chat.delegate")}
              className={cn(iconBtnClass, "hover:text-[var(--accent-2)] hover:bg-[var(--accent-2-bg)]")}
            >
              <Bot size={15} />
            </Button>
          )}
          {toolbarLeft && (
            <>
              <span className="h-3.5 w-px bg-[var(--border)] mx-1 hidden sm:inline-block shrink-0" />
              <div className="flex items-center gap-0.5 flex-wrap min-w-0">
                {toolbarLeft}
              </div>
            </>
          )}
        </div>

        <div className="flex items-center gap-1.5 ml-auto shrink-0">
          {toolbarRight}
          {sending ? (
            <Button
              variant="danger"
              onClick={onAbort}
              className="h-8 w-8 rounded-full!"
              size="icon"
              title={t("common.stop")}
              aria-label={t("common.stop")}
            >
              <Square size={11} fill="currentColor" />
            </Button>
          ) : null}
          {(!sending || canSend) && (
            <Button
              variant="brand"
              onClick={handleSend}
              disabled={!canSend}
              className="h-8 w-8 rounded-full! shrink-0"
              size="icon"
              title={t("common.send")}
              aria-label={t("common.send")}
            >
              <ArrowUp size={15} strokeWidth={2.25} />
            </Button>
          )}
        </div>
      </div>
    </div>
  );
}

export default memo(ChatInputBase);
