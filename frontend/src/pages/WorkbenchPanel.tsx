import { useEffect, useRef, type ReactNode } from "react";
import { X } from "lucide-react";

export default function WorkbenchPanel({
  title,
  close,
  children,
  compact = false,
  locked = false,
}: {
  title: string;
  close: () => void;
  children: ReactNode;
  compact?: boolean;
  locked?: boolean;
}) {
  const ref = useRef<HTMLDialogElement>(null);
  useEffect(() => {
    const el = ref.current!;
    el.showModal();
    return () => el.close();
  }, []);
  return (
    <dialog
      ref={ref}
      className={"wb-panel" + (compact ? " compact" : "")}
      aria-label={title}
      onCancel={(e) => {
        e.preventDefault();
        if (!locked) close();
      }}
      onClick={(e) => {
        if (e.target === e.currentTarget && !locked) close();
      }}
    >
      <div className="wb-panel-inner">
        <header>
          <h2>{title}</h2>
          <button
            className="wb-icon-button"
            disabled={locked}
            aria-label="关闭"
            onClick={close}
          >
            <X size={17} />
          </button>
        </header>
        <div className="wb-panel-body">{children}</div>
      </div>
    </dialog>
  );
}
