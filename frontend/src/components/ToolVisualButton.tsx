import { useEffect, useState } from "react";
import { Image as ImageIcon, Loader2 } from "lucide-react";
import { useTranslation } from "react-i18next";
import { getMessageImages } from "../api/sessions";
import { Modal } from "./ui/Modal";

interface Props {
  visual: { messageId?: number; urls?: string[] };
  sessionId?: string | null;
}

export function ToolVisualButton({ visual, sessionId }: Props) {
  const { t } = useTranslation();
  const [open, setOpen] = useState(false);
  const [retry, setRetry] = useState(0);
  const [loaded, setLoaded] = useState<string[] | null>(null);
  const { urls, messageId } = visual;
  useEffect(() => {
    if (!open || urls || !sessionId || !messageId) return;
    const controller = new AbortController();
    setLoaded(null);
    getMessageImages(sessionId, messageId, controller.signal).then(
      ({ images }) => { if (!controller.signal.aborted) setLoaded(images); },
      () => { if (!controller.signal.aborted) setLoaded([]); },
    );
    return () => controller.abort();
  }, [open, sessionId, messageId, urls, retry]);
  if (!urls?.length && (!sessionId || !messageId)) return null;
  const images = urls ?? loaded;
  const label = t("chatPanel.viewScreenshot");
  return (
    <>
      <button type="button" aria-haspopup="dialog"
        className="inline-flex items-center gap-1 rounded-md px-1.5 py-1 text-[11px] font-medium text-[var(--text-secondary)] bg-[var(--bg-tertiary)] hover:text-[var(--brand)] whitespace-nowrap"
        onClick={(event) => { event.preventDefault(); event.stopPropagation(); setOpen(true); }}>
        <ImageIcon size={13} aria-hidden />{label}
      </button>
      {open && <Modal open onOpenChange={(next) => { setOpen(next); if (!next) setLoaded(null); }} size="full" title={label}>
        {!images ? (
          <div role="status" className="flex justify-center items-center gap-2 py-10 text-sm">
            <Loader2 className="animate-spin" size={16} />{t("chatPanel.loadingScreenshot")}
          </div>
        ) : images.length ? images.map((src, i) => (
          <img key={i} src={src} alt={`${label} ${i + 1}`} className="mx-auto max-h-[min(75vh,calc(90vh-104px))] max-w-full rounded-lg object-contain mb-2" />
        )) : (
          <div role="alert" className="text-center py-8 text-sm">
            {t("chatPanel.missingScreenshot")}
            <button type="button" className="ml-3 underline" onClick={() => setRetry(n => n + 1)}>{t("chatPanel.retryScreenshot")}</button>
          </div>
        )}
      </Modal>}
    </>
  );
}
