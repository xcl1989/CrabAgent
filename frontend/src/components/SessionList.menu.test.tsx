// @vitest-environment jsdom
import { act } from "react";
import { createRoot, type Root } from "react-dom/client";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import SessionList from "./SessionList";
import { listSessions, type Session } from "../api/sessions";

vi.mock("react-i18next", () => ({ useTranslation: () => ({ t: (key: string) => key }) }));
vi.mock("../api/time", () => ({ formatDate: () => "2025-01-01" }));
vi.mock("../api/sessions", () => ({
  searchSessions: vi.fn().mockResolvedValue([]),
  listSessions: vi.fn(),
}));

const sessions: Session[] = [
  { session_id: "s1", title: "First chat", workspace: "w", model: "m", provider: "p", agent: "default", active_branch: "main", prompt_locale: "", history_searchable: true, pinned: false, archived: false, title_source: "", created_at: null, updated_at: "2025-01-01T00:00:00" },
  { session_id: "s2", title: "Pinned chat", workspace: "w", model: "m", provider: "p", agent: "default", active_branch: "main", prompt_locale: "", history_searchable: true, pinned: true, archived: false, title_source: "manual", created_at: null, updated_at: "2025-01-02T00:00:00" },
];

const onUpdateSession = vi.fn().mockResolvedValue(undefined);
const onDuplicateSession = vi.fn().mockResolvedValue(undefined);

const baseProps = {
  sessions,
  activeId: "s1",
  onSelect: vi.fn(),
  onNew: vi.fn(),
  onDelete: vi.fn(),
  onToggleHistorySearchable: vi.fn(),
  onUpdateSession,
  onDuplicateSession,
  onOpenProviders: vi.fn(),
  onOpenMcpServers: vi.fn(),
  onOpenScheduledTasks: vi.fn(),
  onOpenTasks: vi.fn(),
  onOpenEmail: vi.fn(),
  onOpenSkills: vi.fn(),
  workspace: "w",
};

let container: HTMLDivElement;
let root: Root;
async function render(node: React.ReactNode) { await act(async () => { root.render(node); }); }
async function click(el: HTMLElement) { await act(async () => { el.click(); }); }

/** The row "..." button for a session id (title attribute = i18n key). */
function rowMenuButton(id: string): HTMLButtonElement {
  const row = [...container.querySelectorAll<HTMLElement>(".group")].find((el) => el.textContent?.includes(
    sessions.find((s) => s.session_id === id)!.title,
  ));
  if (!row) throw new Error(`row ${id} not found`);
  const btn = row.querySelector<HTMLButtonElement>('button[title="common.more"]');
  if (!btn) throw new Error(`menu button ${id} not found`);
  return btn;
}

/** Menu items render through a portal into document.body. */
function menuItem(label: string): HTMLButtonElement {
  const btn = [...document.body.querySelectorAll<HTMLButtonElement>("button")].find(
    (b) => b.textContent?.trim() === label,
  );
  if (!btn) throw new Error(`menu item ${label} not found`);
  return btn;
}

beforeEach(() => {
  (globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
  container = document.createElement("div");
  document.body.append(container);
  root = createRoot(container);
  onUpdateSession.mockClear();
  onDuplicateSession.mockClear();
  baseProps.onToggleHistorySearchable.mockClear();
  vi.mocked(listSessions).mockReset();
});
afterEach(async () => { await act(async () => root.unmount()); container.remove(); document.body.querySelectorAll("div").forEach((d) => { if (d !== container && !container.contains(d)) d.remove(); }); });

describe("SessionList row menu", () => {
  it("renders a pin icon on pinned sessions and keeps rows to a single '...' button", async () => {
    await render(<SessionList {...baseProps} />);
    const pinnedRow = [...container.querySelectorAll<HTMLElement>(".group")].find((el) => el.textContent?.includes("Pinned chat"));
    expect(pinnedRow?.querySelector(".lucide-pin")).not.toBeNull();
    // Delete and the history-search toggle both moved into the "..." menu.
    expect(container.querySelector('button[title="session.deleteSession"]')).toBeNull();
    expect(container.querySelector('button[title^="允许历史检索"], button[title^="已禁止历史检索"]')).toBeNull();
    // Both rows expose exactly one action button each (the "..." trigger).
    const rows = [...container.querySelectorAll<HTMLElement>(".group")].filter((el) => el.querySelector('button[title="common.more"]'));
    expect(rows).toHaveLength(2);
    for (const row of rows) expect(row.querySelectorAll("button")).toHaveLength(1);
  });

  it("shows an always-on marker when history search is disabled", async () => {
    const restricted: Session = { ...sessions[0], session_id: "s9", title: "Restricted", history_searchable: false };
    await render(<SessionList {...baseProps} sessions={[restricted]} />);
    const row = [...container.querySelectorAll<HTMLElement>(".group")].find((el) => el.textContent?.includes("Restricted"));
    expect(row?.querySelector(".lucide-eye-off")).not.toBeNull();
    // Allowed sessions carry no marker.
    await act(async () => root.unmount());
    container = document.createElement("div"); document.body.append(container); root = createRoot(container);
    await render(<SessionList {...baseProps} />);
    const normal = [...container.querySelectorAll<HTMLElement>(".group")].find((el) => el.textContent?.includes("First chat"));
    expect(normal?.querySelector(".lucide-eye-off")).toBeNull();
  });

  it("toggles history search from the menu", async () => {
    await render(<SessionList {...baseProps} />);
    await click(rowMenuButton("s1"));
    await click(menuItem("session.historySearchOn"));
    expect(baseProps.onToggleHistorySearchable).toHaveBeenCalledWith(sessions[0]);
  });

  it("opens the menu and pins the session through onUpdateSession", async () => {
    await render(<SessionList {...baseProps} />);
    await click(rowMenuButton("s1"));
    await click(menuItem("session.pin"));
    expect(onUpdateSession).toHaveBeenCalledWith(sessions[0], { pinned: true });
  });

  it("offers 'unpin' for an already pinned session", async () => {
    await render(<SessionList {...baseProps} />);
    await click(rowMenuButton("s2"));
    expect(menuItem("session.unpin")).toBeTruthy();
    await click(menuItem("session.unpin"));
    expect(onUpdateSession).toHaveBeenCalledWith(sessions[1], { pinned: false });
  });

  it("archives via the menu", async () => {
    await render(<SessionList {...baseProps} />);
    await click(rowMenuButton("s1"));
    await click(menuItem("session.archive"));
    expect(onUpdateSession).toHaveBeenCalledWith(sessions[0], { archived: true });
  });

  it("duplicates via the menu", async () => {
    await render(<SessionList {...baseProps} />);
    await click(rowMenuButton("s1"));
    await click(menuItem("session.duplicate"));
    expect(onDuplicateSession).toHaveBeenCalledWith(sessions[0]);
  });

  it("closes the menu on Escape", async () => {
    await render(<SessionList {...baseProps} />);
    await click(rowMenuButton("s1"));
    expect(menuItem("session.rename")).toBeTruthy();
    await act(async () => { document.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape" })); });
    expect([...document.body.querySelectorAll("button")].some((b) => b.textContent?.trim() === "session.rename")).toBe(false);
  });
});

describe("SessionList inline rename", () => {
  async function startRename(id: string) {
    await click(rowMenuButton(id));
    await click(menuItem("session.rename"));
    const input = container.querySelector<HTMLInputElement>("input");
    if (!input) throw new Error("rename input not found");
    return input;
  }

  // React's controlled input ignores a plain `input.value =` assignment; go
  // through the native setter so onChange observes the change.
  function setValue(input: HTMLInputElement, value: string) {
    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!.set!.call(input, value);
    input.dispatchEvent(new Event("input", { bubbles: true }));
  }

  it("commits on Enter with a trimmed title", async () => {
    await render(<SessionList {...baseProps} />);
    const input = await startRename("s1");
    await act(async () => { setValue(input, "  New name  "); });
    await act(async () => { input.dispatchEvent(new KeyboardEvent("keydown", { key: "Enter", bubbles: true })); });
    expect(onUpdateSession).toHaveBeenCalledWith(sessions[0], { title: "New name" });
    expect(container.querySelector("input")).toBeNull();
  });

  it("does not submit an empty or unchanged title", async () => {
    await render(<SessionList {...baseProps} />);
    const input = await startRename("s1");
    await act(async () => { setValue(input, "   "); });
    await act(async () => { input.dispatchEvent(new KeyboardEvent("keydown", { key: "Enter", bubbles: true })); });
    expect(onUpdateSession).not.toHaveBeenCalled();
    expect(container.querySelector("input")).toBeNull();
  });

  it("cancels on Escape without calling the API", async () => {
    await render(<SessionList {...baseProps} />);
    const input = await startRename("s1");
    await act(async () => { input.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true })); });
    expect(onUpdateSession).not.toHaveBeenCalled();
    expect(container.querySelector("input")).toBeNull();
  });
});

describe("SessionList archived section", () => {
  it("loads archived sessions on expand and restores one", async () => {
    const archived: Session = { ...sessions[0], session_id: "a1", title: "Old chat", archived: true };
    vi.mocked(listSessions).mockResolvedValue([sessions[0], archived]);
    await render(<SessionList {...baseProps} />);

    const toggle = [...container.querySelectorAll<HTMLButtonElement>("button")].find(
      (b) => b.textContent?.includes("session.archivedSection"),
    );
    if (!toggle) throw new Error("archived toggle not found");
    await click(toggle);

    expect(listSessions).toHaveBeenCalledWith("w", false, undefined, true);
    const archivedRow = [...container.querySelectorAll<HTMLElement>(".group")].find((el) => el.textContent?.includes("Old chat"));
    expect(archivedRow).toBeTruthy();
    const restore = archivedRow!.querySelector<HTMLButtonElement>('button[title="session.unarchive"]');
    await click(restore!);
    expect(onUpdateSession).toHaveBeenCalledWith(archived, { archived: false });
  });

  it("does not fetch archived sessions until expanded", async () => {
    await render(<SessionList {...baseProps} />);
    expect(listSessions).not.toHaveBeenCalled();
  });
});

it('keeps voice tasks collapsed until explicitly opened', async () => {
  const voice = {...sessions[0], source:'voice', voice_app:'com.apple.Safari', session_id:'v', title:'语音摘要'};
  await render(<SessionList {...baseProps} sessions={[...sessions,voice]} />);
  expect(container.textContent).not.toContain('语音摘要');
  await click(menuItem('session.group.voice · 1'));
  expect(container.textContent).toContain('Safari · 语音摘要');
});
