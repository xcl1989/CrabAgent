// @vitest-environment jsdom
import { act, useState } from "react";
import { createRoot } from "react-dom/client";
import { expect, it, vi } from "vitest";
import AcpModelPicker from "./AcpModelPicker";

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
