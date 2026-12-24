import { useState, type ReactNode } from "react";
import { useTranslation } from "react-i18next";
import { getDownloadUrl } from "../../api/files";
import { Modal } from "../ui";

export function workspaceVideoPath(href: string, workspace?: string): string | null {
  if (!/\.(mp4|webm|mov|m4v|ogv)$/i.test(href) || /[?#]/.test(href)) return null;
  let path: string;
  try { path = decodeURIComponent(href); } catch { return null; }
  if (/[:\\\x00-\x1f\x7f]/.test(path) || path.startsWith("//") || path.startsWith("/api/")) return null;
  const parts = path.split("/").filter(part => part && part !== ".");
  if (parts.includes("..")) return null;
  if (path.startsWith("/")) return "/" + parts.join("/");
  const base = workspace?.startsWith("/") ? workspace.replace(/\/+$/, "") + "/" : "";
  return base + parts.join("/");
}

export function WorkspaceVideo({ path, children }: { path: string; children: ReactNode }) {
  const { t } = useTranslation();
  const [src, setSrc] = useState("");
  const [failed, setFailed] = useState(false);
  const name = path.split("/").pop();
  return <>
    <button type="button" aria-haspopup="dialog" title={name}
      className="cursor-pointer text-left text-[var(--accent)] underline underline-offset-2"
      onClick={() => {
        setFailed(false);
        setSrc(getDownloadUrl(path, path.startsWith("/")));
      }}>{children}</button>
    {src && <Modal open onOpenChange={open => { if (!open) setSrc(""); }} title={name} description={t("chatPanel.videoPreview")} size="full"
      footer={<a href={src} download={name}>{t("document.download")}</a>}>
      {failed ? <p role="alert">{t("chatPanel.videoFailed")}</p> :
        <video className="w-full max-h-[65vh] rounded-lg bg-black" src={src} controls autoPlay playsInline
          onError={() => setFailed(true)} />}
    </Modal>}
  </>;
}
