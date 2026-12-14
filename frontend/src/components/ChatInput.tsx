import { memo, useState, useRef, useCallback } from "react";
import { ArrowUp, Square, Paperclip, Bot, Target } from "lucide-react";
import { useTranslation } from "react-i18next";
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

  return (
    <>
      <Button
        size="icon"
        variant="outline"
        onClick={onFileUpload}
        disabled={sending || replaying}
        title={t("chat.attachFile")}
        aria-label={t("chat.attachFile")}
        className="h-9 w-9 sm:h-10 sm:w-10"
      >
        <Paperclip size={15} />
      </Button>
      {onGoalOpen && (
        <Button
          size="icon"
          variant="outline"
          onClick={onGoalOpen}
          disabled={sending || replaying}
          title={hasGoal ? "管理目标" : "创建目标"}
          aria-label={hasGoal ? "管理目标" : "创建目标"}
          className={`h-9 w-9 sm:h-10 sm:w-10 ${hasGoal ? "text-[var(--brand)] border-[var(--brand)]/40" : ""}`}
        >
          <Target size={15} />
        </Button>
      )}
      {showDelegate && (
        <Button
          size="icon"
          variant="outline"
          onClick={onDelegateOpen}
          disabled={sending || replaying}
          title={t("chat.delegate")}
          aria-label={t("chat.delegate")}
          className="flex h-9 w-9 sm:h-10 sm:w-10 text-[var(--accent-2)] hover:text-[var(--accent-2)] hover:bg-[var(--accent-2-bg)] border-[var(--border)]"
        >
          <Bot size={15} />
        </Button>
      )}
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
        wrapperClassName="order-first basis-full sm:order-none sm:basis-auto sm:flex-1"
        className="min-h-[36px] sm:min-h-[40px]"
      />
      {sending ? (
        <Button
          variant="danger"
          onClick={onAbort}
          className="h-9 w-9 sm:h-10 sm:w-10"
          size="icon"
          title={t("common.stop")}
          aria-label={t("common.stop")}
        >
          <Square size={14} fill="currentColor" />
        </Button>
      ) : null}
      <Button
        variant="brand"
        onClick={handleSend}
        disabled={!canSend}
        className="h-9 w-9 sm:h-10 sm:w-10 shrink-0 ml-auto sm:ml-0"
        size="icon"
        title={t("common.send")}
        aria-label={t("common.send")}
      >
        <ArrowUp size={16} />
      </Button>
    </>
  );
}

export default memo(ChatInputBase);
