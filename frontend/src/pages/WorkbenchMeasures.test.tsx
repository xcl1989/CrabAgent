// @vitest-environment jsdom
import { act } from "react";
import { createRoot } from "react-dom/client";
import { describe, it, expect, vi } from "vitest";
import { MeasureTile, formatMeasure } from "./WorkbenchMeasures";
import type { Binding } from "./WorkbenchLive";

(
  globalThis as typeof globalThis & { IS_REACT_ACT_ENVIRONMENT: boolean }
).IS_REACT_ACT_ENVIRONMENT = true;

const b: Binding = {
  source: "secret-id",
  kind: "rank",
  caption: "项目排名（万元）",
  field: "amount",
  group: "label",
};
const r = {
  value: null,
  points: [
    ["甲", "1234.50"],
    ["乙", "-9"],
  ] as [string, string | null][],
  matched: 2,
  skipped: 0,
};
describe("指标卡片体验", () => {
  it("格式化数值、百分比和缺失值", () => {
    expect(formatMeasure("12345")).toBe("12,345");
    expect(formatMeasure("-12.345", true)).toBe("-12.35%");
    expect(formatMeasure(null)).toBe("—");
  });
  it("折叠技术口径并保留标题、排名与原始选择值", async () => {
    const select = vi.fn(),
      container = document.createElement("div"),
      root = createRoot(container);
    await act(async () =>
      root.render(
        <MeasureTile b={b} r={r} source="来源名称" onSelect={select} />,
      ),
    );
    expect(container.querySelector("header")?.textContent).toBe(
      "项目排名（万元）",
    );
    expect(container.textContent).toContain("1,234.5");
    expect(container.querySelector("details")?.open).toBe(false);
    await act(async () => container.querySelector("button")?.click());
    expect(select).toHaveBeenCalledWith("甲");
    expect(container.querySelector("details")?.textContent).toContain(
      "按label排名",
    );
    await act(async () => root.unmount());
  });
  it("同比按百分比展示并保持负号", async () => {
    const container = document.createElement("div"),
      root = createRoot(container);
    await act(async () =>
      root.render(
        <MeasureTile
          b={{ source: "x", kind: "metric", caption: "同比" }}
          r={{ ...r, value: "-3.456" }}
          source="来源"
        />,
      ),
    );
    expect(container.textContent).toContain("-3.46%");
    await act(async () => root.unmount());
  });
});
