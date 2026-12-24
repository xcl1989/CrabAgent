// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { api } from "./client";

describe("ApiClient token hygiene and cross-window 401 handling", () => {
  let store: Record<string, string> = {};

  beforeEach(() => {
    store = {};
    vi.stubGlobal("localStorage", {
      getItem: (key: string) => (key in store ? store[key] : null),
      setItem: (key: string, val: string) => {
        store[key] = val;
      },
      removeItem: (key: string) => {
        delete store[key];
      },
    });
    window.history.replaceState({}, "", "/");
  });

  afterEach(() => {
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
  });

  it("ignores and clears literal 'undefined' / 'null' tokens", () => {
    store.crab_token = "undefined";
    expect(api.getToken()).toBeNull();
    expect(store.crab_token).toBeUndefined();

    api.setToken("null");
    expect(api.getToken()).toBeNull();
    expect(store.crab_token).toBeUndefined();
  });

  it("syncs token updates written by another window and never clobbers a newer token on 401", async () => {
    store.crab_token = "old-token";
    expect(api.getToken()).toBe("old-token");

    vi.stubGlobal(
      "fetch",
      vi.fn().mockImplementation(async () => {
        // Simulate main window rotating the token while this request was in flight.
        store.crab_token = "rotated-token";
        return new Response(JSON.stringify({ detail: "Session expired" }), {
          status: 401,
          headers: { "content-type": "application/json" },
        });
      }),
    );

    await expect(api.get("/settings")).rejects.toThrow("Unauthorized");
    expect(store.crab_token).toBe("rotated-token");
    expect(api.getToken()).toBe("rotated-token");
  });

  it("does not reload or clear shared token on 401 inside the pet surface", async () => {
    window.history.replaceState({}, "", "/?surface=pet");
    store.crab_token = "stale-token";

    vi.stubGlobal(
      "fetch",
      vi.fn().mockResolvedValue(
        new Response(JSON.stringify({ detail: "Unauthorized" }), {
          status: 401,
          headers: { "content-type": "application/json" },
        }),
      ),
    );

    await expect(api.get("/settings")).rejects.toThrow("Unauthorized");
    expect(store.crab_token).toBe("stale-token");
  });
});
