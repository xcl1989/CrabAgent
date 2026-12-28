// @vitest-environment jsdom
import { act } from "react";
import { createRoot } from "react-dom/client";
import { expect, it, vi } from "vitest";
import { RichMarkdown } from "./RichMarkdown";
import { OpenWorkspaceFileContext } from "./workspaceLink";

it.each([true, false])("routes local Markdown to the work panel, streaming=%s", streaming => {
  vi.stubGlobal("IS_REACT_ACT_ENVIRONMENT", true);
  const host = document.createElement("div");
  const root = createRoot(host);
  const open = vi.fn();
  const name = "knowledge-compilation-assessment.md";
  try {
    act(() => root.render(<OpenWorkspaceFileContext.Provider value={open}>
      <RichMarkdown workspace="/work/" isStreaming={streaming}>
        {`**[查看《CrabAgent 知识编译架构评估与试点设计》](docs/memory/${name})** [外链](https://example.org/a.md) [越界](%2e%2e/a.md)`}
      </RichMarkdown>
    </OpenWorkspaceFileContext.Provider>));
    expect(host.querySelectorAll("button")).toHaveLength(1);
    expect(host.querySelector("a")?.href).toBe("https://example.org/a.md");
    act(() => host.querySelector("strong button")!.dispatchEvent(new MouseEvent("click", { bubbles: true })));
    expect(open).toHaveBeenCalledWith(`/work/docs/memory/${name}`, name);
  } finally { act(() => root.unmount()); vi.unstubAllGlobals(); }
});

vi.mock("../../api/client", () => ({ api: { getToken: () => "test-token" } }));
vi.mock("react-i18next", () => ({ useTranslation: () => ({ t: (key: string) => key }) }));

it("routes documents, media and downloads without navigating away", () => {
  vi.stubGlobal("IS_REACT_ACT_ENVIRONMENT", true);
  const rootHost = document.body.appendChild(document.createElement("div"));
  const root = createRoot(rootHost);
  const open = vi.fn();
  const download = vi.spyOn(HTMLAnchorElement.prototype, "click").mockImplementation(() => {});
  const panels = ["DOCX", "xlsx", "pptx", "html", "py", "csv", "txt", "json"];
  const formats = [...panels, "png", "mp3", "pdf", "zip"];
  try {
    act(() => root.render(<OpenWorkspaceFileContext.Provider value={open}>
      <RichMarkdown workspace="/work">{formats.map(ext => `[${ext}](资料/a%20b.${ext})`).join(" ") + " [remote](https://example.org/a.docx)"}</RichMarkdown>
    </OpenWorkspaceFileContext.Provider>));
    expect(rootHost.querySelector("a")?.href).toBe("https://example.org/a.docx");
    expect(rootHost.innerHTML).not.toContain("test-token");
    const buttons = rootHost.querySelectorAll("button");
    expect(buttons).toHaveLength(formats.length);
    formats.forEach((ext, i) => {
      act(() => buttons[i].click());
      const path = `/work/资料/a b.${ext}`;
      if (panels.includes(ext)) expect(open).toHaveBeenLastCalledWith(path, `a b.${ext}`);
      else if (ext === "png" || ext === "mp3") {
        const media = document.querySelector<HTMLMediaElement>(ext === "png" ? "[role=dialog] img" : "[role=dialog] audio")!;
        expect(new URL(media.src).searchParams.get("path")).toBe(path);
        act(() => document.querySelector<HTMLButtonElement>("[role=dialog] button")!.click());
      } else {
        const link = download.mock.contexts[download.mock.contexts.length - 1] as HTMLAnchorElement;
        expect(link.download).toBe(`a b.${ext}`);
        expect(new URL(link.href).searchParams.get("path")).toBe(path);
      }
    });
  } finally { act(() => root.unmount()); rootHost.remove(); download.mockRestore(); vi.unstubAllGlobals(); }
});

it("routes local file:/// links with line anchors to the workspace panel and never renders blank anchor tags", () => {
  vi.stubGlobal("IS_REACT_ACT_ENVIRONMENT", true);
  const rootHost = document.body.appendChild(document.createElement("div"));
  const root = createRoot(rootHost);
  const open = vi.fn();
  try {
    act(() => root.render(<OpenWorkspaceFileContext.Provider value={open}>
      <RichMarkdown workspace="/Users/me/repo">
        {"[files.ts](file:///Users/me/repo/frontend/src/api/files.ts#L48-L77) [demo.mp4](file:///Users/me/repo/demo.mp4) [remote-file](file://evil.example/share/a.ts) [unsafe](javascript:alert(1))"}
      </RichMarkdown>
    </OpenWorkspaceFileContext.Provider>));
    expect(rootHost.querySelectorAll("a")).toHaveLength(0);
    const buttons = rootHost.querySelectorAll("button");
    expect(buttons).toHaveLength(2);
    act(() => buttons[0].click());
    expect(open).toHaveBeenCalledWith("/Users/me/repo/frontend/src/api/files.ts", "files.ts");
    act(() => buttons[1].click());
    const video = document.querySelector("video")!;
    expect(video).not.toBeNull();
    expect(new URL(video.src).searchParams.get("path")).toBe("/Users/me/repo/demo.mp4");
    act(() => document.querySelector<HTMLButtonElement>("[role=dialog] button")!.click());
  } finally { act(() => root.unmount()); rootHost.remove(); vi.unstubAllGlobals(); }
});
