// @vitest-environment jsdom
import { act } from "react";
import { createRoot } from "react-dom/client";
import { it, expect, vi, beforeEach } from "vitest";
import FileBrowser from "./FileBrowser";
import { getTree, readFile, type FileContent } from "../api/files";
vi.mock("../i18n", () => ({ default: { language: "en", t: (k: string) => k } }));
vi.mock("react-i18next", () => ({
  useTranslation: () => ({ i18n: { language: "en" }, t: (k: string) => k }),
}));
vi.mock("../api/client", () => ({ api: { getToken: () => "test-token" } }));
vi.mock("../api/files", async (importOriginal) => {
  const actual = await importOriginal<typeof import("../api/files")>();
  return {
    ...actual,
    getTree: vi.fn(async () => ["a", "b"].map((name) => ({ name, type: "file" as const, path: "/w/" + name }))),
    readFile: vi.fn(),
  };
});
vi.mock("./MoltTimeline", () => ({ default: () => null }));
vi.mock("./ui", async (importOriginal) => {
  const actual = await importOriginal<typeof import("./ui")>();
  return { ...actual, ConfirmDialog: () => null, toast: { error: vi.fn() } };
});

beforeEach(() => {
  vi.clearAllMocks();
});

it("mounts the toolbar and ignores late preview responses", async () => {
  vi.stubGlobal("IS_REACT_ACT_ENVIRONMENT", true);
  const host = document.createElement("div");
  const root = createRoot(host);
  let finish!: (result: FileContent) => void;
  const file = (content: string) => ({ path: content, content, version: "1", truncated: false });
  vi.mocked(getTree).mockResolvedValueOnce(
    ["a", "b"].map((name) => ({ name, type: "file" as const, path: "/w/" + name })),
  );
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

it("opens video, image, and audio files in the shared media modal and reopens on repeat clicks", async () => {
  vi.stubGlobal("IS_REACT_ACT_ENVIRONMENT", true);
  const host = document.body.appendChild(document.createElement("div"));
  const root = createRoot(host);
  vi.mocked(getTree).mockResolvedValueOnce(
    ["demo.mp4", "shot.png", "clip.mp3"].map((name) => ({ name, type: "file" as const, path: "/w/" + name })),
  );
  try {
    await act(async () =>
      root.render(<FileBrowser sessionId={null} workspace="/w" collapsed={false} onToggle={() => {}} />),
    );

    // Click video -> opens modal with <video>, does not call readFile, no bottom preview
    await act(async () => host.querySelector<HTMLElement>('[data-tree-path="/w/demo.mp4"]')!.click());
    expect(readFile).not.toHaveBeenCalled();
    const video = document.querySelector("video")!;
    expect(video).not.toBeNull();
    const videoUrl = new URL(video.src);
    expect(videoUrl.pathname).toBe("/api/files/download");
    expect(videoUrl.searchParams.get("path")).toBe("/w/demo.mp4");
    expect(videoUrl.searchParams.get("absolute")).toBe("true");
    expect(videoUrl.searchParams.get("token")).toBe("test-token");

    // Close modal -> clicking the same video row again reopens modal immediately
    await act(async () => document.querySelector<HTMLButtonElement>('[role="dialog"] button')!.click());
    expect(document.querySelector("video")).toBeNull();
    await act(async () => host.querySelector<HTMLElement>('[data-tree-path="/w/demo.mp4"]')!.click());
    expect(document.querySelector("video")).not.toBeNull();
    await act(async () => document.querySelector<HTMLButtonElement>('[role="dialog"] button')!.click());

    // Click image -> opens modal with <img>, no inline image rendered inside sidebar
    await act(async () => host.querySelector<HTMLElement>('[data-tree-path="/w/shot.png"]')!.click());
    expect(host.querySelector("img")).toBeNull();
    const img = document.querySelector<HTMLImageElement>('[role="dialog"] img')!;
    expect(img).not.toBeNull();
    expect(new URL(img.src).searchParams.get("path")).toBe("/w/shot.png");
    await act(async () => document.querySelector<HTMLButtonElement>('[role="dialog"] button')!.click());

    // Click audio -> opens modal with <audio>
    await act(async () => host.querySelector<HTMLElement>('[data-tree-path="/w/clip.mp3"]')!.click());
    const audio = document.querySelector<HTMLAudioElement>('[role="dialog"] audio')!;
    expect(audio).not.toBeNull();
    expect(new URL(audio.src).searchParams.get("path")).toBe("/w/clip.mp3");
    expect(readFile).not.toHaveBeenCalled();
  } finally {
    act(() => root.unmount());
    host.remove();
    vi.unstubAllGlobals();
  }
});
