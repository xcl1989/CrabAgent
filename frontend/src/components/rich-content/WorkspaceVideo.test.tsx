// @vitest-environment jsdom
import { act } from "react";
import { createRoot } from "react-dom/client";
import { expect, it, vi } from "vitest";
import { RichMarkdown } from "./RichMarkdown";
import { workspaceVideoPath } from "./WorkspaceVideo";

vi.mock("../../api/client", () => ({ api: { getToken: () => "test-token" } }));
vi.mock("react-i18next", () => ({ useTranslation: () => ({ t: (key: string) => key }) }));

it.each([true, false])("opens workspace videos only on click, streaming=%s", streaming => {
  vi.stubGlobal("IS_REACT_ACT_ENVIRONMENT", true);
  const host = document.body.appendChild(document.createElement("div"));
  const root = createRoot(host);
  try {
    act(() => root.render(<RichMarkdown workspace="/work/资料" isStreaming={streaming}>
      {"[点击查看新版视频 MP4](<案例集成品/项目怎么样了（精剪版）.mp4>) [remote](https://example.org/a.mp4)"}
    </RichMarkdown>));
    expect(host.querySelector("a")?.href).toBe("https://example.org/a.mp4");
    expect(host.innerHTML).not.toContain("test-token");
    expect(document.querySelector("video")).toBeNull();
    act(() => host.querySelector("button")!.click());
    const url = new URL(document.querySelector("video")!.src);
    expect(url.pathname).toBe("/api/files/download");
    expect(url.searchParams.get("path")).toBe("/work/资料/案例集成品/项目怎么样了（精剪版）.mp4");
    expect(url.searchParams.get("absolute")).toBe("true");
    expect(url.searchParams.get("token")).toBe("test-token");
    act(() => document.querySelector<HTMLButtonElement>('[role="dialog"] button')!.click());
    expect(document.querySelector("video")).toBeNull();
  } finally { act(() => root.unmount()); host.remove(); vi.unstubAllGlobals(); }
});

it("handles encoded filenames and local file URIs but excludes external URLs and traversal", () => {
  expect(workspaceVideoPath("./demo%201.MP4", "/work/")).toBe("/work/demo 1.MP4");
  expect(workspaceVideoPath("/home/a.mov", "/work")).toBe("/home/a.mov");
  expect(workspaceVideoPath("file:///home/a.mp4", "/work")).toBe("/home/a.mp4");
  for (const path of ["//host/a.mp4", "https://host/a.mp4", "../a.mp4", "%2e%2e/a.mp4", "file://host/a.mp4", "file:///../a.mp4", "/api/a.mp4", "a.pdf"]) {
    expect(workspaceVideoPath(path)).toBeNull();
  }
});
