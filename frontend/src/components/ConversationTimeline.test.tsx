// @vitest-environment jsdom
import { act } from "react";
import { createRoot } from "react-dom/client";
import { expect, it, vi } from "vitest";
import ConversationTimeline from "./ConversationTimeline";
import { getMessagePage, getQuestionOutline, type MessagePage } from "../api/sessions";
vi.mock("../api/sessions", () => ({
  getMessagePage: vi.fn(),
  getQuestionOutline: vi.fn(),
  getMessageImages: vi.fn(),
}));
vi.mock("react-i18next", () => ({
  useTranslation: () => ({ t: (key: string) => key, i18n: { language: "zh-CN" } }),
}));
vi.mock("./MessageItem", () => ({
  MessageItem: ({ item }: { item: { id: string; content: string } }) => (
    <div data-question={item.id}>{item.content}</div>
  ),
}));
vi.mock("./ExecutionTreePanel", () => ({ default: () => null }));

it("jumps with one inclusive cursor, isolates the live tail and discards late branch responses", async () => {
  vi.stubGlobal("IS_REACT_ACT_ENVIRONMENT", true);
  vi.stubGlobal(
    "ResizeObserver",
    class {
      observe() {}
      disconnect() {}
    },
  );
  const old = HTMLElement.prototype.scrollTo;
  HTMLElement.prototype.scrollTo = () => {};
  const host = document.createElement("div");
  document.body.append(host);
  const root = createRoot(host);
  const outline = Array.from({ length: 200 }, (_, i) => ({
    id: i + 1,
    sequence: i * 3,
    preview: `Q${i}`,
    created_at: null,
  }));
  vi.mocked(getQuestionOutline).mockResolvedValue(outline);
  const page: MessagePage = {
    messages: [{ id: 1, sequence: 0, role: "user", content: "old question", created_at: null }],
    has_more: true,
    branch: "main",
  };
  vi.mocked(getMessagePage).mockResolvedValueOnce(page);
  const render = async (branch = "main", text = "live") =>
    act(async () =>
      root.render(
        <ConversationTimeline
          sessionId="abc"
          branch={branch}
          connected
          messages={[{ id: "db-200", role: "user", content: text }]}
        />,
      ),
    );
  const click = async (selector: string) =>
    act(async () => {
      host.querySelector<HTMLButtonElement>(selector)!.click();
    });
  try {
    await render();
    expect(host.querySelectorAll(".rail-node").length).toBeLessThanOrEqual(Math.ceil(560 / 16) + 5);
    host.querySelector<HTMLElement>(".chat-scroll")!.scrollTop = 225;
    await click(".rail-edge");
    expect(getMessagePage).toHaveBeenCalledWith(
      "abc",
      { branch: "main", after: "0:0", limit: "80" },
      expect.any(AbortSignal),
    );
    await render("main", "changed");
    expect(host.textContent).toContain("old question");
    expect(host.textContent).not.toContain("changed");
    expect(getMessagePage).toHaveBeenCalledTimes(1);
    vi.mocked(getMessagePage).mockResolvedValueOnce({
      ...page,
      messages: [{ ...page.messages[0], id: 2, content: "later" }],
      has_more: false,
    });
    await click(".rail-more");
    expect(host.textContent).toContain("later");
    await click(".rail-actions button");
    expect(host.textContent).toContain("changed");
    expect(host.querySelector(".chat-scroll")!.scrollTop).toBe(225);
    let finish!: (p: MessagePage) => void;
    vi.mocked(getMessagePage).mockReturnValueOnce(
      new Promise((resolve) => {
        finish = resolve;
      }),
    );
    await click(".rail-edge");
    await render("other", "new branch");
    await act(async () => finish(page));
    expect(host.textContent).toContain("new branch");
    expect(host.textContent).not.toContain("old question");
    expect(getMessagePage).toHaveBeenLastCalledWith(
      "abc",
      expect.anything(),
      expect.objectContaining({ aborted: true }),
    );
  } finally {
    act(() => root.unmount());
    host.remove();
    HTMLElement.prototype.scrollTo = old;
    vi.unstubAllGlobals();
  }
});
