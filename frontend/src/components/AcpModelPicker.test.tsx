// @vitest-environment jsdom
import { act, useState } from "react";
import { createRoot } from "react-dom/client";
import { expect, it, vi } from "vitest";
import AcpModelPicker from "./AcpModelPicker";
import type { AcpModelCatalogue } from "../api/agents";

vi.mock("react-i18next", () => ({ useTranslation: () => ({ t: (key: string) => key, i18n: { language: "en" } }) }));

it("renders only the controlled menu and never labels it with a stale model", () => {
  function Toolbar() {
    const [open, setOpen] = useState<"agent" | "model" | null>(null);
    return <>
      <button aria-expanded={open === "agent"} onClick={() => setOpen("agent")}>Agents</button>
      {open === "agent" && <div>agent choices</div>}
      <AcpModelPicker open={open === "model"} onOpenChange={(v) => setOpen(v ? "model" : null)}
        label="Model" value="gpt-6.2-sol" onChange={() => {}}
        catalogue={{ available: true, models: [{ id: "gemini-4-carbon", name: "Gemini Carbon" }],
          thinking_levels: [], default_model: "", default_thinking_level: "", usage: null }} />
    </>;
  }
  vi.stubGlobal("IS_REACT_ACT_ENVIRONMENT", true);
  const host = document.body.appendChild(document.createElement("div"));
  const root = createRoot(host);
  try {
    act(() => root.render(<Toolbar />));
    const [agent, model] = host.querySelectorAll("button");
    expect(model.textContent).not.toContain("gpt-6.2-sol");
    act(() => model.click());
    expect(document.body.textContent).toContain("Gemini Carbon");
    act(() => agent.click());
    expect(document.body.textContent).not.toContain("Gemini Carbon");
    act(() => model.click());
    expect(document.body.textContent).not.toContain("agent choices");
    act(() => document.body.dispatchEvent(new Event("pointerdown", { bubbles: true })));
    expect(document.body.textContent).not.toContain("Gemini Carbon");
  } finally {
    act(() => root.unmount());
    host.remove();
    vi.unstubAllGlobals();
  }
});

it("shows the selected model's own quota pool, not the global minimum", () => {
  // Gemini is under pressure (82%) while Claude+GPT is untouched (100%): selecting a
  // Claude model must not inherit Gemini's number, and vice versa.
  const usage: AcpModelCatalogue["usage"] = {
    fetched_at: 0,
    windows: [
      { pool: "Gemini Models", label: "Weekly Limit Remaining", kind: "weekly", remaining_percent: 82, resets_at: "2026-12-11T02:38:30Z" },
      { pool: "Gemini Models", label: "Five Hour Limit Remaining", kind: "five_hour", remaining_percent: 84, resets_at: "2026-12-05T11:13:00Z" },
      { pool: "Claude and GPT models", label: "Weekly Limit Remaining", kind: "weekly", remaining_percent: 100, resets_at: null },
      { pool: "Claude and GPT models", label: "Five Hour Limit Remaining", kind: "five_hour", remaining_percent: 100, resets_at: null },
    ],
  };
  const models = [
    { id: "claude-opus-5-5", name: "Claude Opus 5.5" },
    { id: "gemini-4-carbon", name: "Gemini 4 Carbon" },
    { id: "unknown-model", name: "Mystery" },
  ];
  vi.stubGlobal("IS_REACT_ACT_ENVIRONMENT", true);
  const host = document.body.appendChild(document.createElement("div"));
  const root = createRoot(host);
  const render = (value: string) =>
    act(() => root.render(<AcpModelPicker open={false} onOpenChange={() => {}} label="Model" value={value} onChange={() => {}}
      catalogue={{ available: true, models, thinking_levels: [], default_model: "", default_thinking_level: "", usage }} />));
  try {
    render("claude-opus-5-5");
    const badge = host.querySelector("button span.text-\\[10px\\]")!;
    expect(badge.textContent).toBe("100%");
    expect(badge.getAttribute("title")).toContain("Claude and GPT models");

    render("gemini-4-carbon");
    const geminiBadge = host.querySelector("button span.text-\\[10px\\]")!;
    expect(geminiBadge.textContent).toBe("82%");
    expect(geminiBadge.getAttribute("title")).toContain("Gemini Models");
    // The lowest Gemini window is the weekly one, so the tooltip names that window.
    expect(geminiBadge.getAttribute("title")).toContain("chatPage.quotaWeekly");

    // Unknown family: fall back to every window (the global minimum).
    render("unknown-model");
    expect(host.querySelector("button span.text-\\[10px\\]")!.textContent).toBe("82%");
  } finally {
    act(() => root.unmount());
    host.remove();
    vi.unstubAllGlobals();
  }
});

it("offers account verification instead of model selection when Google requires it", () => {
  const verify = vi.fn();
  vi.stubGlobal("IS_REACT_ACT_ENVIRONMENT", true);
  const host = document.body.appendChild(document.createElement("div"));
  const root = createRoot(host);
  try {
    act(() => root.render(<AcpModelPicker label="Model" value="" open={false}
      onChange={() => {}} onOpenChange={() => {}} onVerifyAccount={verify}
      catalogue={{ available: false, models: [], thinking_levels: [], default_model: "",
        default_thinking_level: "", usage: null, verification_required: true }} />));
    const button = host.querySelector("button")!;
    expect(button.textContent).toBe("agentsPage.verifyGoogleAccount");
    act(() => button.click());
    expect(verify).toHaveBeenCalledOnce();
  } finally {
    act(() => root.unmount());
    host.remove();
    vi.unstubAllGlobals();
  }
});
