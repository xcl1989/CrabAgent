// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("./client", () => ({
  api: { get: vi.fn() },
}));

import { connectGlobalSSE, type GlobalSSEEvent } from "./monitor";

class FakeEventSource {
  static readonly CONNECTING = 0;
  static readonly OPEN = 1;
  static readonly CLOSED = 2;
  static instances: FakeEventSource[] = [];

  url: string;
  readyState = FakeEventSource.OPEN;
  onmessage: ((ev: MessageEvent) => void) | null = null;
  closed = false;

  constructor(url: string) {
    this.url = url;
    FakeEventSource.instances.push(this);
  }

  emit(payload: unknown) {
    this.onmessage?.({ data: JSON.stringify(payload) } as MessageEvent);
  }

  close() {
    this.closed = true;
    this.readyState = FakeEventSource.CLOSED;
  }
}

describe("connectGlobalSSE shared connection", () => {
  const originalES = globalThis.EventSource;
  let store: Record<string, string> = {};

  beforeEach(() => {
    FakeEventSource.instances = [];
    store = { crab_token: "test-token" };
    vi.stubGlobal("EventSource", FakeEventSource);
    vi.stubGlobal("localStorage", {
      getItem: (key: string) => (key in store ? store[key] : null),
      setItem: (key: string, val: string) => {
        store[key] = val;
      },
      removeItem: (key: string) => {
        delete store[key];
      },
    });
  });

  afterEach(() => {
    vi.unstubAllGlobals();
    vi.stubGlobal("EventSource", originalES);
  });

  it("shares a single EventSource across subscribers and closes only when the last unsubscribes", () => {
    const receivedA: GlobalSSEEvent[] = [];
    const receivedB: GlobalSSEEvent[] = [];

    const subA = connectGlobalSSE((e) => receivedA.push(e));
    const subB = connectGlobalSSE((e) => receivedB.push(e));

    expect(subA).not.toBeNull();
    expect(subB).not.toBeNull();
    expect(FakeEventSource.instances).toHaveLength(1);

    const es = FakeEventSource.instances[0];
    es.emit({ type: "task_updated", data: { task_id: 1 }, timestamp: 1 });

    expect(receivedA).toHaveLength(1);
    expect(receivedB).toHaveLength(1);

    // Closing one subscriber keeps the shared EventSource open for the other
    subA?.close();
    subA?.close(); // idempotent
    expect(es.closed).toBe(false);

    es.emit({ type: "notification", data: { text: "hi" }, timestamp: 2 });
    expect(receivedA).toHaveLength(1);
    expect(receivedB).toHaveLength(2);

    // Closing the last subscriber closes the underlying EventSource
    subB?.close();
    expect(es.closed).toBe(true);
  });

  it("returns null when unauthenticated", () => {
    delete store.crab_token;
    expect(connectGlobalSSE(() => {})).toBeNull();
    expect(FakeEventSource.instances).toHaveLength(0);
  });
});
