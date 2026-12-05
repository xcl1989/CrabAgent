import { describe, expect, it } from "vitest";
import type { AcpModelCatalogue } from "../api/agents";
import { resolveAcpModel } from "./acpModel";

const catalogue: AcpModelCatalogue = {
  available: true,
  models: [{ id: "gemini-4-carbon", name: "Gemini 4 Carbon" }],
  thinking_levels: [], default_model: "", default_thinking_level: "", usage: null,
};

describe("ACP model selection", () => {
  it("never uses a stale provider model while loading or after loading", () => {
    expect(resolveAcpModel(null, "gpt-6.2-sol")).toBe("");
    expect(resolveAcpModel(catalogue, "gpt-6.2-sol")).toBe("");
    expect(resolveAcpModel({ ...catalogue, available: false }, "gemini-4-carbon")).toBe("");
  });

  it("accepts a choice or configured default only when listed by the runtime", () => {
    expect(resolveAcpModel(catalogue, "gemini-4-carbon")).toBe("gemini-4-carbon");
    expect(resolveAcpModel({ ...catalogue, default_model: "gemini-4-carbon" }, "stale")).toBe("gemini-4-carbon");
    expect(resolveAcpModel({ ...catalogue, default_model: "stale" })).toBe("");
  });
});
