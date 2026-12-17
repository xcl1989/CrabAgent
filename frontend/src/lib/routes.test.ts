import { describe, expect, it } from "vitest";
import { isMobileHash, pageFromHash } from "./routes";

describe("routes", () => {
  it("matches mobile console hashes", () => {
    expect(isMobileHash("#/m")).toBe(true);
    expect(isMobileHash("#/m/")).toBe(true);
    expect(isMobileHash("#/m/chat")).toBe(true);
    expect(isMobileHash("#/m/approve/req-123")).toBe(true);
    expect(isMobileHash("#/m?tab=tasks")).toBe(true);
  });

  it("does not match desktop hashes that share the #/m prefix", () => {
    expect(isMobileHash("#/memory")).toBe(false);
    expect(isMobileHash("#/memory/review")).toBe(false);
    expect(isMobileHash("#/chat")).toBe(false);
    expect(isMobileHash("#/settings")).toBe(false);
    expect(isMobileHash("")).toBe(false);
  });

  it("parses desktop page ids from hashes", () => {
    expect(pageFromHash("#/memory")).toBe("memory");
    expect(pageFromHash("#/memory?tab=review")).toBe("memory");
    expect(pageFromHash("#/settings/push")).toBe("settings");
    expect(pageFromHash("#/m")).toBeNull();
    expect(pageFromHash("")).toBeNull();
  });
});
