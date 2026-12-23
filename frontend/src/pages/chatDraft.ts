import { mergeReferences, type WorkspaceReference } from "./workspaceReferences";
export type ChatDraftFile = { name: string; path: string; size: number };
export type ChatDraft = { text: string; images: string[]; files: ChatDraftFile[]; references?: WorkspaceReference[] };

export function restoreFailedDraft(current: ChatDraft, failed: ChatDraft): ChatDraft {
  return {
    text: current.text && failed.text ? `${failed.text}\n${current.text}` : current.text || failed.text,
    images: [...failed.images, ...current.images], files: [...failed.files, ...current.files],
    ...((current.references || failed.references) ? { references: mergeReferences(failed.references ?? [], current.references ?? []) } : {}),
  };
}
export function consumeDraftSnapshot(current: ChatDraft, sent: ChatDraft): ChatDraft {
  return {
    text: current.text.trim() === sent.text.trim() ? "" : current.text,
    images: current.images.filter(image => !sent.images.includes(image)),
    files: current.files.filter(file => !sent.files.includes(file)),
    ...(current.references ? { references: current.references.filter(ref => !(sent.references ?? []).includes(ref)) } : {}),
  };
}
