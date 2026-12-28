import { workspaceLinkPath } from "./workspaceLink";
import { useEffect, useState, type ReactNode } from "react";
import { useTranslation } from "react-i18next";
import { getDownloadUrl, isVideoFile, type MediaKind } from "../../api/files";
import { Modal } from "../ui";

export function workspaceVideoPath(href: string, workspace?: string): string | null {
  const path = workspaceLinkPath(href, workspace);
  return path && isVideoFile(path) ? path : null;
}

export function WorkspaceMediaModal({
  path,
  kind,
  absolute = path.startsWith("/"),
  onClose,
}: {
  path: string;
  kind: MediaKind;
  absolute?: boolean;
  onClose: () => void;
}) {
  const { t } = useTranslation();
  const [failed, setFailed] = useState(false);
  const name = path.split("/").pop() || path;
  const src = getDownloadUrl(path, absolute);

  useEffect(() => {
    setFailed(false);
  }, [path, kind, absolute]);

  return (
    <Modal
      open
      onOpenChange={(open) => {
        if (!open) onClose();
      }}
      title={name}
      description={t("chatPanel.mediaPreview")}
      size="full"
      footer={
        <a href={src} download={name} className="text-sm text-[var(--accent)] hover:underline">
          {t("document.download")}
        </a>
      }
    >
      {failed ? (
        <p role="alert" className="text-sm text-[var(--danger)]">
          {t("chatPanel.mediaFailed")}
        </p>
      ) : kind === "image" ? (
        <img
          className="mx-auto max-w-full max-h-[70vh] object-contain rounded-lg"
          src={src}
          alt={name}
          onError={() => setFailed(true)}
        />
      ) : kind === "audio" ? (
        <audio className="w-full" src={src} controls autoPlay onError={() => setFailed(true)} />
      ) : (
        <video
          className="w-full max-h-[65vh] rounded-lg bg-black"
          src={src}
          controls
          autoPlay
          playsInline
          onError={() => setFailed(true)}
        />
      )}
    </Modal>
  );
}

export function WorkspaceMedia({ path, kind, children }: { path: string; kind: MediaKind; children: ReactNode }) {
  const [open, setOpen] = useState(false);
  const name = path.split("/").pop();
  return (
    <>
      <button
        type="button"
        aria-haspopup="dialog"
        title={name}
        className="cursor-pointer text-left text-[var(--accent)] underline underline-offset-2"
        onClick={() => setOpen(true)}
      >
        {children}
      </button>
      {open && <WorkspaceMediaModal path={path} kind={kind} onClose={() => setOpen(false)} />}
    </>
  );
}
