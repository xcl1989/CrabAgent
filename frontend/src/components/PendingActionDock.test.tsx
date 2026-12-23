// @vitest-environment jsdom
import { act } from "react";
import { createRoot, type Root } from "react-dom/client";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { isPendingActionMessage, PendingActionDock } from "./PendingActionDock";
import type { ChatMessage } from "./MessageItem";

vi.mock("react-i18next", () => ({
  useTranslation: () => ({
    t: (key: string, fallback?: string) => (typeof fallback === "string" ? fallback : key),
    i18n: { language: "zh-CN" },
  }),
}));

describe("PendingActionDock", () => {
  let container: HTMLDivElement;
  let root: Root;

  beforeEach(() => {
    (globalThis as Record<string, unknown>).IS_REACT_ACT_ENVIRONMENT = true;
    container = document.createElement("div");
    document.body.appendChild(container);
    root = createRoot(container);
  });

  afterEach(() => {
    act(() => root.unmount());
    container.remove();
  });

  it("renders nothing when all confirmations are resolved", () => {
    const msgs: ChatMessage[] = [
      { id: "c1", role: "tool_confirm", content: "", confirm_id: "cf-1", confirmed: true },
    ];
    act(() => root.render(<PendingActionDock messages={msgs} onToolConfirm={vi.fn()} />));
    expect(container.textContent).toBe("");
  });

  it("renders pending tool approval and handles allow/deny clicks and shortcuts", () => {
    const onConfirm = vi.fn();
    const msgs: ChatMessage[] = [
      {
        id: "c1",
        role: "tool_confirm",
        content: "",
        confirm_id: "cf-1",
        tool_name: "bash",
        args_summary: JSON.stringify({ kind: "execute", command: "npm run build" }),
      },
      {
        id: "c2",
        role: "tool_confirm",
        content: "",
        confirm_id: "cf-2",
        tool_name: "bash",
        args_summary: JSON.stringify({ kind: "execute", command: "echo hi" }),
      },
    ];

    act(() => root.render(<PendingActionDock messages={msgs} onToolConfirm={onConfirm} />));
    expect(container.textContent).toContain("npm run build");
    expect(container.textContent).toContain("1 / 2");
    const approve = () => new KeyboardEvent("keydown", { key: "Enter", metaKey: true, bubbles: true });
    window.dispatchEvent(approve()); // no layout boxes when hidden
    vi.spyOn(container.querySelector('[role="region"]')!, "getClientRects").mockReturnValue([new DOMRect()] as unknown as DOMRectList);
    const input = document.createElement("input");
    container.append(input);
    input.dispatchEvent(approve());
    input.setAttribute("role", "dialog");
    window.dispatchEvent(approve());
    input.remove();
    window.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", repeat: true }));
    expect(onConfirm).not.toHaveBeenCalled();

    act(() => {
      window.dispatchEvent(new KeyboardEvent("keydown", { key: "Enter", metaKey: true, bubbles: true }));
    });
    expect(onConfirm).toHaveBeenCalledWith("cf-1", true);

    act(() => {
      window.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true }));
    });
    expect(onConfirm).toHaveBeenCalledWith("cf-1", false);
  });

  it("renders pending user_input options and submits chosen option", () => {
    const onInput = vi.fn();
    const msgs: ChatMessage[] = [
      {
        id: "q1",
        role: "user_input",
        content: "Choose palette",
        confirm_id: "in-1",
        options: ["Warm Neutral", "Cool Slate"],
        input_recommended: "Warm Neutral",
      },
    ];

    act(() => root.render(<PendingActionDock messages={msgs} onUserInput={onInput} />));
    expect(container.textContent).toContain("Choose palette");
    const optBtn = [...container.querySelectorAll("button")].find((b) =>
      b.textContent?.includes("Warm Neutral"),
    )!;
    act(() => optBtn.click());
    expect(onInput).toHaveBeenCalledWith("in-1", "Warm Neutral");
  });

  it("partitions pending vs resolved approvals so ChatPanel and dock never duplicate cards", () => {
    const pendingConfirm: ChatMessage = { id: "cf-1", role: "tool_confirm", content: "", confirm_id: "cf-1", tool_name: "antigravity_delegate" };
    const resolvedConfirm: ChatMessage = { id: "cf-2", role: "tool_confirm", content: "", confirm_id: "cf-2", confirmed: true };
    const answeredInput: ChatMessage = { id: "in-1", role: "user_input", content: "Q", confirm_id: "in-1", input_answer: "A" };
    const pendingInput: ChatMessage = { id: "in-2", role: "user_input", content: "Q2", confirm_id: "in-2" };

    expect(isPendingActionMessage(pendingConfirm)).toBe(true);
    expect(isPendingActionMessage(resolvedConfirm)).toBe(false);
    expect(isPendingActionMessage(answeredInput)).toBe(false);
    expect(isPendingActionMessage(pendingInput)).toBe(true);
  });
  it("keeps choices through paging and a failed submission", async () => {
    const messages: ChatMessage[] = ["one", "two"].map(id => ({
      id, confirm_id: id, role: "user_input", content: id, options: ["Alpha", "Beta"], input_multiple: true,
    }));
    const submit = vi.fn().mockResolvedValue(false);
    act(() => root.render(<PendingActionDock messages={messages} onUserInput={submit} />));
    const button = (label: string) => container.querySelector<HTMLButtonElement>(`[aria-label="${label}"]`)!;
    act(() => container.querySelector<HTMLButtonElement>("[aria-pressed]")!.click());
    act(() => button("下一项").click());
    expect(container.querySelector('[aria-pressed=true]')).toBeNull();
    act(() => button("上一项").click());
    await act(async () => container.querySelector<HTMLButtonElement>('fieldset button:not([aria-pressed])')!.click());
    expect(submit).toHaveBeenCalledWith("one", "Alpha");
    expect(container.querySelector('[aria-pressed=true]')?.textContent).toContain("Alpha");
    expect(container.querySelector('[role=alert]')).not.toBeNull();
  });

  it("does not accept or deny a tool when the composer has an open menu", () => {
    const onToolConfirm = vi.fn();
    act(() => root.render(<PendingActionDock shortcutsBlocked onToolConfirm={onToolConfirm}
      messages={[{id:"1", confirm_id:"1", role:"tool_confirm", tool_name:"bash", content:""}]} />));
    vi.spyOn(container.querySelector('[role=region]')!, 'getClientRects').mockReturnValue([new DOMRect()] as unknown as DOMRectList);
    window.dispatchEvent(new KeyboardEvent("keydown", {key:"Escape"}));
    window.dispatchEvent(new KeyboardEvent("keydown", {key:"Enter", metaKey:true}));
    expect(onToolConfirm).not.toHaveBeenCalled();
  });
});
