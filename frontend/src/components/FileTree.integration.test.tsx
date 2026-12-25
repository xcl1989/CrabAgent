// @vitest-environment jsdom
import { act } from "react";
import { createRoot } from "react-dom/client";
import { expect, it, vi } from "vitest";
import FileTree from "./FileTree";
import type { FileEntry } from "../api/files";
vi.mock("react-i18next", () => ({ useTranslation: () => ({ i18n: { language: "en" } }) }));
vi.mock("../api/files", async (importOriginal) => {
  const actual = await importOriginal<typeof import("../api/files")>();
  return { ...actual, getTree: vi.fn().mockResolvedValue([]) };
});
vi.mock("./ui", () => ({ ConfirmDialog: () => null, toast: { error: vi.fn() } }));
it("keeps folders open after refresh, supports visible range references and collapses on demand", async () => {
  vi.stubGlobal("IS_REACT_ACT_ENVIRONMENT", true);
  vi.stubGlobal("localStorage", { getItem: () => null, setItem: vi.fn() });
  const host = document.createElement("div");
  document.body.appendChild(host);
  const root = createRoot(host);
  const onReference = vi.fn();
  const onSelect = vi.fn();
  const render = (names: string[], collapseKey = 0) =>
    act(() =>
      root.render(
        <FileTree
          entries={[
            {
              name: "src",
              path: "/w/src",
              type: "directory",
              children: names.map((name) => ({ name, path: "/w/src/" + name, type: "file" }) as FileEntry),
            },
            { name: "node_modules", path: "/w/node_modules", type: "directory" },
          ]}
          rootPath="/w"
          absolute
          onReference={onReference}
          onSelect={onSelect}
          selectedPath={null}
          collapseKey={collapseKey}
        />,
      ),
    );
  const row = (name: string) => host.querySelector<HTMLElement>(`[data-tree-path="/w/${name}"]`)!;
  try {
    render(["a.ts"]);
    expect(row("node_modules")).toBeNull();
    act(() => row("src").click());
    expect(host.querySelector("[data-selection-bar]")).toBeNull();
    render(["a.ts", "b.ts", "c.ts"]);
    act(() => row("src/a.ts").click());
    expect(host.querySelector("[data-selection-bar]")).toBeNull();
    act(() => row("src/a.ts").querySelector<HTMLButtonElement>('button[aria-label="Add to chat"]')!.click());
    expect(onReference).toHaveBeenCalledTimes(1);
    expect(onReference.mock.calls[0][0].map((e: FileEntry) => e.name)).toEqual(["a.ts"]);
    act(() => {
      row("src/c.ts").dispatchEvent(new MouseEvent("click", { bubbles: true, shiftKey: true }));
    });
    expect(onSelect).toHaveBeenCalledTimes(1);
    const bar = host.querySelector<HTMLElement>("[data-selection-bar]");
    expect(bar).not.toBeNull();
    // Bottom bar renders after the tree rows so it never shifts rows downward.
    expect(Boolean(row("src/c.ts").compareDocumentPosition(bar!) & Node.DOCUMENT_POSITION_FOLLOWING)).toBe(true);
    act(() =>
      Array.from(bar!.querySelectorAll("button"))
        .find((b) => b.textContent === "Add to chat")!
        .click(),
    );
    expect(onReference.mock.calls[1][0].map((e: FileEntry) => e.name)).toEqual(["a.ts", "b.ts", "c.ts"]);
    render(["a.ts"], 1);
    expect(row("src/a.ts")).toBeNull();
  } finally {
    act(() => root.unmount());
    host.remove();
    vi.unstubAllGlobals();
  }
});
