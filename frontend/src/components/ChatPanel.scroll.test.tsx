// @vitest-environment jsdom
import { act } from "react";
import { createRoot, type Root } from "react-dom/client";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import ChatPanel from "./ChatPanel";

vi.mock("react-i18next", () => ({
  useTranslation: () => ({
    t: (key: string, fallback?: string) =>
      typeof fallback === "string" ? fallback : key,
    i18n: { language: "zh-CN" },
  }),
}));

vi.mock("./MessageItem", () => ({
  MessageItem: ({ item }: { item: { id?: string; content?: string } | Array<{ id?: string }> }) => {
    const id = Array.isArray(item) ? item[0]?.id : item.id;
    return (
      <div data-testid={`msg-${id}`}>
        <div
          data-testid={`inner-scroller-${id}`}
          style={{ overflowY: "auto" }}
        >
          {Array.isArray(item) ? "tool-pair" : item.content}
        </div>
      </div>
    );
  },
}));

vi.mock("./ExecutionTreePanel", () => ({
  default: () => null,
}));

class MockResizeObserver {
  observe() {}
  unobserve() {}
  disconnect() {}
}

type Msg = { id: string; role: string; content: string; isStreaming?: boolean };

interface ScrollMetrics {
  scrollHeight: number;
  clientHeight: number;
  scrollTop: number;
  scrollToMock: ReturnType<typeof vi.fn>;
}

function attachScrollMetrics(el: HTMLElement, initial: { scrollHeight: number; clientHeight: number; scrollTop: number }): ScrollMetrics {
  const state: ScrollMetrics = {
    scrollHeight: initial.scrollHeight,
    clientHeight: initial.clientHeight,
    scrollTop: initial.scrollTop,
    scrollToMock: vi.fn((opts: ScrollToOptions | number, y?: number) => {
      const targetTop = typeof opts === "number" ? (y ?? 0) : (opts.top ?? 0);
      const maxTop = Math.max(0, state.scrollHeight - state.clientHeight);
      state.scrollTop = Math.max(0, Math.min(targetTop, maxTop));
    }),
  };

  Object.defineProperty(el, "scrollHeight", {
    configurable: true,
    get: () => state.scrollHeight,
  });
  Object.defineProperty(el, "clientHeight", {
    configurable: true,
    get: () => state.clientHeight,
  });
  Object.defineProperty(el, "scrollTop", {
    configurable: true,
    get: () => state.scrollTop,
    set: (v: number) => {
      state.scrollTop = v;
    },
  });
  el.scrollTo = state.scrollToMock as unknown as typeof el.scrollTo;
  return state;
}

describe("ChatPanel smart auto-scroll", () => {
  let container: HTMLDivElement;
  let root: Root;
  let origResizeObserver: typeof globalThis.ResizeObserver;
  let origRAF: typeof globalThis.requestAnimationFrame;
  let origCAF: typeof globalThis.cancelAnimationFrame;
  let origScrollTo: typeof HTMLElement.prototype.scrollTo;

  beforeEach(() => {
    vi.useFakeTimers();
    (globalThis as Record<string, unknown>).IS_REACT_ACT_ENVIRONMENT = true;
    origResizeObserver = globalThis.ResizeObserver;
    origRAF = globalThis.requestAnimationFrame;
    origCAF = globalThis.cancelAnimationFrame;
    origScrollTo = HTMLElement.prototype.scrollTo;

    HTMLElement.prototype.scrollTo = function scrollToPolyfill() {};
    globalThis.ResizeObserver = MockResizeObserver as unknown as typeof ResizeObserver;
    globalThis.requestAnimationFrame = ((cb: FrameRequestCallback) => {
      return window.setTimeout(() => cb(performance.now()), 16);
    }) as typeof requestAnimationFrame;
    globalThis.cancelAnimationFrame = ((id: number) => {
      window.clearTimeout(id);
    }) as typeof cancelAnimationFrame;

    container = document.createElement("div");
    document.body.appendChild(container);
    root = createRoot(container);
  });

  afterEach(() => {
    act(() => root.unmount());
    container.remove();
    globalThis.ResizeObserver = origResizeObserver;
    globalThis.requestAnimationFrame = origRAF;
    globalThis.cancelAnimationFrame = origCAF;
    HTMLElement.prototype.scrollTo = origScrollTo;
    vi.useRealTimers();
    vi.clearAllMocks();
  });

  function renderPanel(messages: Msg[], sending = true, sessionId = "sess-1") {
    act(() => {
      root.render(
        <ChatPanel
          sessionId={sessionId}
          messages={messages}
          connected
          sending={sending}
        />,
      );
    });
  }

  it("shows a delayed idle indicator between chunks and clears it on output or stop", () => {
    const msg = { id: "a", role: "assistant", content: "one", isStreaming: true };
    const wait = () => container.querySelector("[data-model-wait]");
    renderPanel([msg]);
    act(() => vi.advanceTimersByTime(1000));
    expect(wait()).toBeNull();
    act(() => vi.advanceTimersByTime(1000));
    expect(wait()).not.toBeNull();
    renderPanel([{ ...msg, content: "one two" }]);
    expect(wait()).toBeNull();
    renderPanel([{ ...msg, isStreaming: false }]);
    act(() => vi.advanceTimersByTime(400));
    expect(wait()).not.toBeNull();
    renderPanel([msg], false);
    expect(wait()).toBeNull();
  });

  it("does not duplicate tool progress and resumes after a completed group", () => {
    const msgs = [{ id: "t", role: "thinking", content: "plan" },
      { id: "c", role: "tool_call", content: "{}", tool_call_id: "x" }];
    renderPanel(msgs);
    act(() => vi.advanceTimersByTime(2000));
    expect(container.querySelector("[data-model-wait]")).toBeNull();
    const done = { id: "r", role: "tool_result", content: "ok", tool_call_id: "x" };
    renderPanel([...msgs, done]);
    act(() => vi.advanceTimersByTime(400));
    expect(container.querySelector("[data-model-wait]")).not.toBeNull();
  });

  function getScrollEl(): HTMLDivElement {
    const el = container.querySelector(".chat-scroll") as HTMLDivElement | null;
    if (!el) throw new Error("Missing .chat-scroll container");
    return el;
  }

  function hasJumpButton(): boolean {
    return container.querySelector("button") !== null;
  }

  it("recovers a stalled downward wheel on the first stream without doubling native scrolling", () => {
    renderPanel([], false, "fresh");
    const el = getScrollEl();
    const metrics = attachScrollMetrics(el, { scrollHeight: 400, clientHeight: 400, scrollTop: 0 });
    const msgs: Msg[] = [
      { id: "u", role: "user", content: "hi" },
      { id: "a", role: "assistant", content: "stream", isStreaming: true },
    ];
    metrics.scrollHeight = 1600;
    renderPanel(msgs, true, "fresh");
    act(() => { vi.advanceTimersByTime(150); });
    const wheel = (deltaY: number, target: HTMLElement = el) => act(() => {
      target.dispatchEvent(new WheelEvent("wheel", { bubbles: true, deltaY }));
    });
    wheel(-600);
    metrics.scrollTop = 600;
    act(() => { el.dispatchEvent(new Event("scroll")); });
    wheel(80);
    metrics.scrollTop += 80;
    act(() => { vi.advanceTimersByTime(160); });
    expect(metrics.scrollTop).toBe(680);
    const inner = container.querySelector<HTMLElement>('[data-testid="inner-scroller-a"]')!;
    attachScrollMetrics(inner, { scrollHeight: 500, clientHeight: 100, scrollTop: 0 });
    wheel(80, inner);
    act(() => { vi.advanceTimersByTime(160); });
    expect(metrics.scrollTop).toBe(680);
    wheel(80);
    wheel(20);
    act(() => { vi.advanceTimersByTime(160); });
    expect(metrics.scrollTop).toBe(780);
  });

  it("stays pinned when content shrinks and browser clamps scrollTop during streaming", () => {
    const msgs: Msg[] = [
      { id: "u-1", role: "user", content: "run build" },
      { id: "a-1", role: "assistant", content: "working...", isStreaming: true },
    ];
    renderPanel(msgs, true);
    const el = getScrollEl();
    const metrics = attachScrollMetrics(el, {
      scrollHeight: 1000,
      clientHeight: 400,
      scrollTop: 600,
    });

    // Run initial rAF + let programmatic scroll guard expire
    act(() => {
      vi.advanceTimersByTime(150);
    });
    expect(metrics.scrollTop).toBe(600);
    metrics.scrollToMock.mockClear();

    // Content shrinks (e.g. bash panel collapses or approval card resolves):
    // browser clamps scrollTop from 600 -> 400 while dist stays 0.
    metrics.scrollHeight = 800;
    metrics.scrollTop = 400;
    act(() => {
      el.dispatchEvent(new Event("scroll"));
    });

    expect(hasJumpButton()).toBe(false);

    // Subsequent streaming chunk should still auto-scroll to the new bottom
    metrics.scrollHeight = 950;
    renderPanel(
      [
        msgs[0],
        { id: "a-1", role: "assistant", content: "working... done!", isStreaming: true },
      ],
      true,
    );
    act(() => {
      vi.advanceTimersByTime(32);
    });

    expect(metrics.scrollToMock).toHaveBeenCalled();
    expect(metrics.scrollTop).toBe(550);
    expect(hasJumpButton()).toBe(false);
  });

  it("unpins when user genuinely scrolls up away from bottom during streaming", () => {
    const msgs: Msg[] = [
      { id: "u-1", role: "user", content: "hi" },
      { id: "a-1", role: "assistant", content: "line 1", isStreaming: true },
    ];
    renderPanel(msgs, true);
    const el = getScrollEl();
    const metrics = attachScrollMetrics(el, {
      scrollHeight: 1200,
      clientHeight: 400,
      scrollTop: 800,
    });

    act(() => {
      vi.advanceTimersByTime(150);
    });
    metrics.scrollToMock.mockClear();

    // User drags scrollbar up by 120px (dist = 120 > 24)
    metrics.scrollTop = 680;
    act(() => {
      el.dispatchEvent(new Event("scroll"));
    });

    expect(hasJumpButton()).toBe(true);

    // Streaming updates should not pull user back to bottom
    metrics.scrollHeight = 1350;
    renderPanel(
      [
        msgs[0],
        { id: "a-1", role: "assistant", content: "line 1\nline 2", isStreaming: true },
        { id: "a-2", role: "assistant", content: "line 3", isStreaming: true },
      ],
      true,
    );
    act(() => {
      vi.advanceTimersByTime(50);
    });

    expect(metrics.scrollToMock).not.toHaveBeenCalled();
    expect(hasJumpButton()).toBe(true);

    // Scrolling back down to bottom re-pins
    metrics.scrollTop = 940; // dist = 10 <= 24
    act(() => {
      el.dispatchEvent(new Event("scroll"));
    });
    expect(hasJumpButton()).toBe(false);
  });

  it("ignores sub-threshold wheel jitter, horizontal swipes, and nested scroller wheels", () => {
    const msgs: Msg[] = [
      { id: "u-1", role: "user", content: "hi" },
      { id: "a-1", role: "assistant", content: "content", isStreaming: true },
    ];
    renderPanel(msgs, true);
    const el = getScrollEl();
    attachScrollMetrics(el, {
      scrollHeight: 1000,
      clientHeight: 400,
      scrollTop: 600,
    });

    act(() => {
      vi.advanceTimersByTime(150);
    });

    // Sub-threshold trackpad release jitter (-2px)
    act(() => {
      el.dispatchEvent(new WheelEvent("wheel", { bubbles: true, deltaY: -2, deltaX: 0 }));
    });
    expect(hasJumpButton()).toBe(false);

    // Horizontal-dominant swipe over wide code/table
    act(() => {
      el.dispatchEvent(new WheelEvent("wheel", { bubbles: true, deltaY: -8, deltaX: -40 }));
    });
    expect(hasJumpButton()).toBe(false);

    // Wheel inside a nested scrollable descendant that still has upward room
    const inner = container.querySelector('[data-testid="inner-scroller-a-1"]') as HTMLElement;
    Object.defineProperty(inner, "scrollHeight", { configurable: true, get: () => 500 });
    Object.defineProperty(inner, "clientHeight", { configurable: true, get: () => 200 });
    Object.defineProperty(inner, "scrollTop", { configurable: true, get: () => 80 });
    act(() => {
      inner.dispatchEvent(new WheelEvent("wheel", { bubbles: true, deltaY: -30 }));
    });
    expect(hasJumpButton()).toBe(false);

    // Real upward wheel on main container unpins immediately
    act(() => {
      el.dispatchEvent(new WheelEvent("wheel", { bubbles: true, deltaY: -30 }));
    });
    expect(hasJumpButton()).toBe(true);
  });

  it("keeps smooth jumpToBottom guarded past 300ms and uses instant jump while streaming", () => {
    const msgs: Msg[] = [
      { id: "u-1", role: "user", content: "hi" },
      { id: "a-1", role: "assistant", content: "done", isStreaming: false },
    ];
    renderPanel(msgs, false);
    const el = getScrollEl();
    const metrics = attachScrollMetrics(el, {
      scrollHeight: 3000,
      clientHeight: 500,
      scrollTop: 2500,
    });

    act(() => {
      vi.advanceTimersByTime(150);
    });

    // User scrolls far up
    metrics.scrollTop = 200;
    act(() => {
      el.dispatchEvent(new Event("scroll"));
    });
    expect(hasJumpButton()).toBe(true);

    // Mock smooth scroll as incremental (does not jump synchronously to bottom)
    metrics.scrollToMock.mockImplementation((opts: ScrollToOptions | number) => {
      if (typeof opts === "object" && opts.behavior === "smooth") {
        // Stay midway during animation
        metrics.scrollTop = 1000;
      } else {
        metrics.scrollTop = metrics.scrollHeight - metrics.clientHeight;
      }
    });

    const btn = container.querySelector("button")!;
    act(() => {
      btn.click();
    });
    expect(metrics.scrollToMock).toHaveBeenCalledWith({ top: 3000, behavior: "smooth" });
    expect(hasJumpButton()).toBe(false);

    // At 450ms (past the old 300ms timeout), smooth scroll is still midway: must NOT re-unpin
    act(() => {
      vi.advanceTimersByTime(450);
      metrics.scrollTop = 1800;
      el.dispatchEvent(new Event("scroll"));
    });
    expect(hasJumpButton()).toBe(false);

    // Smooth scroll reaches bottom and emits scrollend
    act(() => {
      metrics.scrollTop = 2500;
      el.dispatchEvent(new Event("scroll"));
      el.dispatchEvent(new Event("scrollend"));
    });
    expect(hasJumpButton()).toBe(false);

    // During streaming, jumpToBottom uses instant "auto" scroll
    renderPanel(msgs, true);
    metrics.scrollTop = 200;
    act(() => {
      el.dispatchEvent(new Event("scroll"));
    });
    expect(hasJumpButton()).toBe(true);

    metrics.scrollToMock.mockClear();
    const streamingBtn = container.querySelector("button")!;
    act(() => {
      streamingBtn.click();
    });
    expect(metrics.scrollToMock).toHaveBeenCalledWith({ top: 3000, behavior: "auto" });
    expect(hasJumpButton()).toBe(false);
  });

  it("re-pins automatically when the user sends a new message while reading history", () => {
    const msgs: Msg[] = [
      { id: "u-1", role: "user", content: "first" },
      { id: "a-1", role: "assistant", content: "reply" },
    ];
    renderPanel(msgs, false);
    const el = getScrollEl();
    const metrics = attachScrollMetrics(el, {
      scrollHeight: 1500,
      clientHeight: 400,
      scrollTop: 1100,
    });

    act(() => {
      vi.advanceTimersByTime(150);
    });

    // User scrolls up to read history
    metrics.scrollTop = 300;
    act(() => {
      el.dispatchEvent(new Event("scroll"));
    });
    expect(hasJumpButton()).toBe(true);
    metrics.scrollToMock.mockClear();

    // User sends a new message
    metrics.scrollHeight = 1600;
    renderPanel(
      [...msgs, { id: "u-2", role: "user", content: "follow up" }],
      true,
    );
    act(() => {
      vi.advanceTimersByTime(32);
    });

    expect(hasJumpButton()).toBe(false);
    expect(metrics.scrollToMock).toHaveBeenCalled();
    expect(metrics.scrollTop).toBe(1200);
  });
});
