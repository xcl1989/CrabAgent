// @vitest-environment jsdom
import { act } from "react";
import { createRoot } from "react-dom/client";
import { expect, it, vi } from "vitest";
import VoiceButton from "./VoiceButton";
vi.mock("./ui", () => ({ toast: { info: vi.fn(), error: vi.fn() } }));
it("stays enabled across destination switches while still dropping in-flight clips on switch or cancel", async () => {
  vi.stubGlobal("IS_REACT_ACT_ENVIRONMENT", true);
  const toggleVoice = vi.fn(async (_enabled: boolean) => {});
  const send = vi.fn();
  let emit: (msg: {event: string; id: string; text: string; target?: import("../api/sessions").VoiceTarget}) => void = () => {};
  vi.stubGlobal("electronAPI", { toggleVoice, onVoiceState: (fn: typeof emit) => { emit = fn; return () => { emit = () => {}; }; } });
  const host = document.createElement("div");
  const root = createRoot(host);
  const render = (destination: string, blocked = false) =>
    act(() => root.render(<VoiceButton destination={destination} blocked={blocked} send={send} />));
  const event = (event: string, id = "1", text = " 中文测试 ") => act(() => emit({ event, id, text }));
  await render("a");
  await act(() => host.querySelector("button")!.click());
  await event("ready"); await event("start"); await event("final"); await event("final");
  const target = { pid: 123, bundleId: "com.google.Chrome", windowId: 9 };
  await event("start", "2");
  await act(() => emit({ event: "final", id: "2", text: "查看收款报表", target }));
  await event("start"); await event("cancel"); await event("final");
  await event("start"); await event("final", "other");
  await event("start"); await render("a", true); await render("a"); await event("final");
  // Switching session mid-clip drops the in-flight clip without turning off voice.
  await event("start", "3"); await render("b"); await event("final", "3", "不该发到b");
  expect(host.querySelector("button")!.getAttribute("aria-pressed")).toBe("true");
  expect(toggleVoice.mock.calls).toEqual([[true]]);
  // Next clip started on the new session delivers immediately without re-enabling.
  await event("start", "4"); await event("final", "4", "新会话指令");
  expect(send.mock.calls).toEqual([
    ["中文测试", "1", undefined],
    ["查看收款报表", "2", target],
    ["新会话指令", "4", undefined],
  ]);
  await act(() => root.unmount());
  expect(toggleVoice.mock.calls).toEqual([[true], [false]]);
  vi.unstubAllGlobals();
});
