// @vitest-environment jsdom
import { act } from "react";
import { createRoot, type Root } from "react-dom/client";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { listSessions, searchSessions } from "../api/sessions";
import { CommandPalette } from "./CommandPalette";

vi.mock("react-i18next", () => ({
  useTranslation: () => ({
    t: (key: string, fallback?: string) => (typeof fallback === "string" ? fallback : key),
    i18n: { language: "en" },
  }),
}));

const toggleThemeMock = vi.fn();
vi.mock("../lib/theme", () => ({
  useTheme: () => ({ theme: "dark", toggleTheme: toggleThemeMock }),
}));

vi.mock("../api/sessions", () => ({
  searchSessions: vi.fn().mockResolvedValue([]),
  listWorkspaces: vi.fn().mockResolvedValue([
    { workspace: "/Users/dev/CrabAgent", session_count: 5, last_active: null, hidden: false, pinned: true, sort_order: 0 },
    { workspace: "/Users/dev/MyBlog", session_count: 2, last_active: null, hidden: false, pinned: false, sort_order: 1 },
  ]),
  listSessions: vi.fn().mockResolvedValue([
    {
      session_id: "s-42",
      title: "Frontend Polish",
      workspace: "/Users/dev/CrabAgent",
      model: "",
      provider: "",
      agent: "default",
      active_branch: "main",
      prompt_locale: "",
      history_searchable: true,
      pinned: false,
      archived: false,
      title_source: "",
      created_at: null,
      updated_at: null,
    },
  ]),
}));

describe("CommandPalette", () => {
  let container: HTMLDivElement;
  let root: Root;

  beforeEach(() => {
    (globalThis as Record<string, unknown>).IS_REACT_ACT_ENVIRONMENT = true;
    toggleThemeMock.mockClear();
    container = document.createElement("div");
    document.body.appendChild(container);
    root = createRoot(container);
  });

  afterEach(() => {
    act(() => root.unmount());
    container.remove();
  });

  it("renders nothing when closed", () => {
    act(() => root.render(<CommandPalette open={false} onClose={vi.fn()} onNavigate={vi.fn()} onAction={vi.fn()} />));
    expect(document.querySelector('[role="dialog"]')).toBeNull();
  });

  it("filters workspaces and sessions and executes selected action via keyboard", async () => {
    const onClose = vi.fn();
    const onNavigate = vi.fn();
    const onAction = vi.fn();

    await act(async () => {
      root.render(<CommandPalette open onClose={onClose} onNavigate={onNavigate} onAction={onAction} />);
    });

    const input = document.querySelector<HTMLInputElement>("input")!;
    expect(document.body.textContent).toContain("MyBlog");
    expect(document.body.textContent).toContain("Frontend Polish");

    // Filter to MyBlog workspace and press Enter
    await act(async () => {
      const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!.set!;
      setter.call(input, "MyBlog");
      input.dispatchEvent(new Event("input", { bubbles: true }));
    });

    await act(async () => {
      input.dispatchEvent(new KeyboardEvent("keydown", { key: "Enter", bubbles: true }));
    });

    expect(onClose).toHaveBeenCalledOnce();
    expect(onNavigate).toHaveBeenCalledWith("chat");
    expect(onAction).toHaveBeenCalledWith({ type: "switch_workspace", workspace: "/Users/dev/MyBlog" });
  });

  it("uses the focused button instead of running the first command", async () => {
    const onAction = vi.fn();
    await act(async () => root.render(<CommandPalette open onClose={vi.fn()} onNavigate={vi.fn()} onAction={onAction} />));
    const theme = document.querySelector<HTMLButtonElement>('[data-palette-idx="1"]')!;
    act(() => theme.focus());
    const enter = new KeyboardEvent("keydown", { key: "Enter", bubbles: true, cancelable: true });
    act(() => { if (theme.dispatchEvent(enter)) theme.click(); });
    expect(toggleThemeMock).toHaveBeenCalledOnce();
    expect(onAction).not.toHaveBeenCalled();
  });

  it("finds older chats by message body and merges recent matches once", async () => {
    const onAction = vi.fn();
    vi.mocked(searchSessions).mockResolvedValueOnce(["s-42", "old"].map((session_id) => ({
      session_id, title: "Earlier discussion", snippet: "Frontend detail", role: "user", updated_at: null,
    })));
    await act(async () => root.render(<CommandPalette open onClose={vi.fn()} onNavigate={vi.fn()} onAction={onAction} />));
    const input = document.querySelector("input")!;
    vi.useFakeTimers();
    try {
      act(() => {
        Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!.set!.call(input, "Frontend");
        input.dispatchEvent(new Event("input", { bubbles: true }));
      });
      await act(async () => vi.advanceTimersByTimeAsync(201));
      expect(searchSessions).toHaveBeenCalledWith("Frontend", undefined);
      const results = Array.from(document.querySelectorAll("button")).filter((b) => b.textContent?.includes("Frontend detail"));
      expect(results).toHaveLength(2);
      act(() => results[1].click());
      expect(onAction).toHaveBeenCalledWith({ type: "open_session", sessionId: "old" });
    } finally {
      vi.useRealTimers();
    }
  });

  it("scopes sessions and ignores stale responses after scope changes", async () => {
    let resolveOld!: (hits: any[]) => void;
    vi.mocked(searchSessions).mockReset()
      .mockImplementationOnce(() => new Promise((resolve) => { resolveOld = resolve; }))
      .mockResolvedValueOnce([{ session_id: "other", title: "Other workspace", snippet: "new result", role: "user", updated_at: null }]);
    await act(async () => root.render(<CommandPalette open workspace="/elsewhere" onClose={vi.fn()} onNavigate={vi.fn()} onAction={vi.fn()} />));
    expect(listSessions).toHaveBeenLastCalledWith("/elsewhere");
    expect(document.body.textContent).not.toContain("Frontend Polish");
    expect(document.body.textContent).toContain("MyBlog");
    const input = document.querySelector("input")!;
    vi.useFakeTimers();
    try {
      act(() => {
        Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!.set!.call(input, "Frontend");
        input.dispatchEvent(new Event("input", { bubbles: true }));
      });
      await act(async () => vi.advanceTimersByTimeAsync(201));
      expect(searchSessions).toHaveBeenLastCalledWith("Frontend", "/elsewhere");
      const all = Array.from(document.querySelectorAll("button")).find((b) => b.textContent === "All")!;
      await act(async () => all.click());
      expect(listSessions).toHaveBeenLastCalledWith(undefined);
      expect(document.body.textContent).toContain("Frontend Polish");
      await act(async () => vi.advanceTimersByTimeAsync(201));
      expect(searchSessions).toHaveBeenLastCalledWith("Frontend", undefined);
      await act(async () => resolveOld([{ session_id: "stale", title: "Stale result", snippet: "old result", role: "user", updated_at: null }]));
      expect(document.body.textContent).toContain("new result");
      expect(document.body.textContent).not.toContain("Stale result");
    } finally { vi.useRealTimers(); }
  });

  it("disables current scope without a workspace and resets on workspace change", async () => {
    const props = { open: true, onClose: vi.fn(), onNavigate: vi.fn(), onAction: vi.fn() };
    await act(async () => root.render(<CommandPalette {...props} />));
    const current = Array.from(document.querySelectorAll("button")).find((b) => b.textContent === "Current workspace")!;
    expect(current.disabled).toBe(true);
    await act(async () => root.render(<CommandPalette {...props} workspace="/elsewhere" />));
    expect(current.disabled).toBe(false);
    expect(current.getAttribute("aria-pressed")).toBe("true");
    expect(document.body.textContent).not.toContain("Frontend Polish");
  });

  it("closes on Escape", async () => {
    const onClose = vi.fn();
    await act(async () => {
      root.render(<CommandPalette open onClose={onClose} onNavigate={vi.fn()} onAction={vi.fn()} />);
    });
    const input = document.querySelector<HTMLInputElement>("input")!;
    await act(async () => {
      input.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true }));
    });
    expect(onClose).toHaveBeenCalledOnce();
  });
});
