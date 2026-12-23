// @vitest-environment jsdom
import { act } from "react";
import { createRoot } from "react-dom/client";
import { it, expect, vi } from "vitest";
import FileBrowser from "./FileBrowser";
import { readFile, type FileContent } from "../api/files";
vi.mock("../i18n", () => ({ default: { language: "en", t: (k: string) => k } }));
vi.mock("react-i18next", () => ({
  useTranslation: () => ({ i18n: { language: "en" }, t: (k: string) => k }),
}));
vi.mock("../api/files", () => ({
  getTree: vi.fn(async () => ["a", "b"].map((name) => ({ name, type: "file", path: "/w/" + name }))),
  readFile: vi.fn(),
  isImageFile: () => false,
}));
vi.mock("./MoltTimeline", () => ({ default: () => null }));
vi.mock("./ui", () => ({ Modal: () => null, ConfirmDialog: () => null, toast: { error: vi.fn() } }));
it("mounts the toolbar and ignores late preview responses", async () => {
  vi.stubGlobal("IS_REACT_ACT_ENVIRONMENT", true);
  const host = document.createElement("div");
  const root = createRoot(host);
  let finish!: (result: FileContent) => void;
  const file = (content: string) => ({ path: content, content, version: "1", truncated: false });
  vi.mocked(readFile)
    .mockImplementationOnce(
      () =>
        new Promise((resolve) => {
          finish = resolve;
        }),
    )
    .mockResolvedValueOnce(file("second preview"));
  try {
    await act(async () =>
      root.render(<FileBrowser sessionId={null} workspace="/w" collapsed={false} onToggle={() => {}} />),
    );
    expect(host.querySelector('[title="New file"]')).not.toBeNull();
    for (const name of ["a", "b"])
      await act(async () => host.querySelector<HTMLElement>(`[data-tree-path="/w/${name}"]`)!.click());
    await act(async () => finish(file("first preview")));
    expect(host.textContent).toContain("second preview");
    expect(host.textContent).not.toContain("first preview");
  } finally {
    act(() => root.unmount());
    vi.unstubAllGlobals();
  }
});
