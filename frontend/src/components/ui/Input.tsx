import {
  forwardRef,
  useEffect,
  useId,
  useRef,
  useState,
  type InputHTMLAttributes,
  type ReactNode,
  type TextareaHTMLAttributes,
} from "react";
import { Eye, EyeOff } from "lucide-react";
import { cn } from "../../lib/cn";

const baseField =
  "w-full rounded-lg bg-[var(--bg-tertiary)] border border-[var(--border)] " +
  "text-[var(--text-primary)] placeholder:text-[var(--text-tertiary)] " +
  "transition-colors duration-150 " +
  "focus:outline-none focus:border-[var(--brand)] focus:bg-[var(--bg-secondary)] focus:ring-2 focus:ring-[var(--brand)]/30 " +
  "disabled:opacity-50 disabled:cursor-not-allowed " +
  "font-sans";

export interface InputProps extends InputHTMLAttributes<HTMLInputElement> {
  label?: string;
  error?: string;
  hint?: string;
  leftIcon?: ReactNode;
  rightSlot?: ReactNode;
}

export const Input = forwardRef<HTMLInputElement, InputProps>(function Input(
  { label, error, hint, leftIcon, rightSlot, className, id, ...rest },
  ref,
) {
  const autoId = useId();
  const inputId = id || rest.name || (label ? autoId : undefined);
  return (
    <div className="flex flex-col gap-1.5 w-full">
      {label && (
        <label
          htmlFor={inputId}
          className="text-xs font-medium text-[var(--text-secondary)]"
        >
          {label}
        </label>
      )}
      <div className="relative flex items-center">
        {leftIcon && (
          <span className="absolute left-3 text-[var(--text-tertiary)] pointer-events-none">
            {leftIcon}
          </span>
        )}
        <input
          ref={ref}
          id={inputId}
          className={cn(
            baseField,
            "h-9 px-3 text-sm",
            !!leftIcon && "pl-9",
            !!rightSlot && "pr-10",
            !!error &&
              "border-[var(--danger)] focus:border-[var(--danger)] focus:ring-[var(--danger)]/30",
            className,
          )}
          {...rest}
        />
        {rightSlot && (
          <span className="absolute right-2 text-[var(--text-tertiary)]">
            {rightSlot}
          </span>
        )}
      </div>
      {error && (
        <p className="text-xs text-[var(--danger)]" role="alert">
          {error}
        </p>
      )}
      {hint && !error && (
        <p className="text-xs text-[var(--text-tertiary)]">{hint}</p>
      )}
    </div>
  );
});

export interface PasswordInputProps extends InputProps {
  /** Override the show/hide toggle visibility */
  showToggle?: boolean;
}

export function PasswordInput({
  showToggle = true,
  ...rest
}: PasswordInputProps) {
  const [shown, setShown] = useState(false);
  return (
    <Input
      {...rest}
      type={shown ? "text" : "password"}
      rightSlot={
        showToggle ? (
          <button
            type="button"
            tabIndex={-1}
            onClick={() => setShown((v) => !v)}
            className="p-1 rounded hover:bg-[var(--bg-elevated)] transition-colors text-[var(--text-tertiary)] hover:text-[var(--text-primary)]"
            aria-label={shown ? "Hide password" : "Show password"}
          >
            {shown ? <EyeOff size={14} /> : <Eye size={14} />}
          </button>
        ) : undefined
      }
    />
  );
}

export interface TextareaProps extends TextareaHTMLAttributes<HTMLTextAreaElement> {
  label?: string;
  error?: string;
  hint?: string;
  /** Auto-grow the height up to maxRows as user types */
  autoGrow?: boolean;
  minRows?: number;
  maxRows?: number;
  wrapperClassName?: string;
}

export const Textarea = forwardRef<HTMLTextAreaElement, TextareaProps>(
  function Textarea(
    { label, error, hint, className, wrapperClassName, id, autoGrow, minRows = 1, maxRows = 8, onInput, style, ...rest },
    ref,
  ) {
    const autoId = useId();
    const inputId = id || rest.name || (label ? autoId : undefined);
    const internalRef = useRef<HTMLTextAreaElement | null>(null);
    const resizeRafRef = useRef<number | null>(null);
    const lastLenRef = useRef<number>(typeof rest.value === "string" ? rest.value.length : 0);
    const pendingShrinkRef = useRef(false);

    const setMergedRef = (el: HTMLTextAreaElement | null) => {
      internalRef.current = el;
      if (typeof ref === "function") ref(el);
      else if (ref) (ref as React.MutableRefObject<HTMLTextAreaElement | null>).current = el;
    };

    useEffect(() => {
      if (!autoGrow || !internalRef.current) return;
      const val = typeof rest.value === "string" ? rest.value : "";
      if (val === "") {
        internalRef.current.style.height = "";
        lastLenRef.current = 0;
      }
    }, [autoGrow, rest.value]);

    useEffect(() => {
      return () => {
        if (resizeRafRef.current !== null) {
          cancelAnimationFrame(resizeRafRef.current);
          resizeRafRef.current = null;
        }
      };
    }, []);

    return (
      <div className={cn("flex flex-col gap-1.5 w-full min-w-0", wrapperClassName)}>
        {label && (
          <label
            htmlFor={inputId}
            className="text-xs font-medium text-[var(--text-secondary)]"
          >
            {label}
          </label>
        )}
        <textarea
          ref={setMergedRef}
          id={inputId}
          style={{
            ...(minRows > 1 ? { minHeight: `${minRows * 24}px` } : {}),
            ...style,
          }}
          onInput={(e) => {
            if (autoGrow) {
              const el = e.currentTarget;
              const nextLen = el.value.length;
              if (nextLen < lastLenRef.current) pendingShrinkRef.current = true;
              lastLenRef.current = nextLen;
              if (resizeRafRef.current === null) {
                resizeRafRef.current = requestAnimationFrame(() => {
                  resizeRafRef.current = null;
                  const shrunk = pendingShrinkRef.current;
                  pendingShrinkRef.current = false;
                  const maxH = 20 * maxRows;
                  if (shrunk) {
                    el.style.height = "auto";
                    el.style.height = Math.min(el.scrollHeight, maxH) + "px";
                  } else if (el.scrollHeight > el.clientHeight) {
                    el.style.height = Math.min(el.scrollHeight, maxH) + "px";
                  }
                });
              }
            }
            onInput?.(e);
          }}
          className={cn(
            baseField,
            "px-3 py-2 text-sm resize-none",
            error &&
              "border-[var(--danger)] focus:border-[var(--danger)] focus:ring-[var(--danger)]/30",
            className,
          )}
          {...rest}
        />
        {error && (
          <p className="text-xs text-[var(--danger)]" role="alert">
            {error}
          </p>
        )}
        {hint && !error && (
          <p className="text-xs text-[var(--text-tertiary)]">{hint}</p>
        )}
      </div>
    );
  },
);
