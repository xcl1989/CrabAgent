// @vitest-environment jsdom
import { act } from "react";
import { createRoot } from "react-dom/client";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { buildCsv, buildTsv, sanitizeSpreadsheetText } from "./csvExport";
import { parseTableSpec } from "./DataTableBlock";
import { detectMermaidTitle } from "./MermaidDiagram";
import { splitMathText } from "./remarkMathInline";
import { RichMarkdown } from "./RichMarkdown";
import { parseTimelineSpec } from "./TimelineBlock";

describe("detectMermaidTitle", () => {
  it("extracts frontmatter title or detects diagram type", () => {
    expect(detectMermaidTitle("---\ntitle: 登录流程\n---\nflowchart LR\n  A --> B")).toBe("登录流程");
    expect(detectMermaidTitle("sequenceDiagram\n  A->>B: Hi")).toBe("时序图");
    expect(detectMermaidTitle("erDiagram\n  USER ||--o{ ORDER : places")).toBe("ER 关系图");
    expect(detectMermaidTitle("stateDiagram-v2\n  [*] --> Active")).toBe("状态图");
    expect(detectMermaidTitle("gantt\n  title Plan")).toBe("甘特图");
    expect(detectMermaidTitle("mindmap\n  root((Ideas))")).toBe("思维导图");
  });
});

describe("csvExport safety", () => {
  it("guards against formula injection while preserving negative numbers", () => {
    expect(sanitizeSpreadsheetText("=SUM(A1:A2)")).toBe("'=SUM(A1:A2)");
    expect(sanitizeSpreadsheetText("+cmd|' /C calc'!A0")).toBe("'+cmd|' /C calc'!A0");
    expect(sanitizeSpreadsheetText("@import")).toBe("'@import");
    expect(sanitizeSpreadsheetText("-cmd")).toBe("'-cmd");
    expect(sanitizeSpreadsheetText("-42.5")).toBe("-42.5");
    const csv = buildCsv(["name", "val"], [["=1+1", -12.5]]);
    expect(csv.startsWith("\uFEFF")).toBe(true);
    expect(csv).toContain("'=1+1,-12.5");
    expect(buildTsv(["a", "b"], [["hello\tworld", 1]])).toBe("a\tb\nhello world\t1");
  });
});

describe("splitMathText", () => {
  it("parses inline and display math while ignoring currency", () => {
    expect(splitMathText("价格从 $5 到 $10，总计 $100")).toEqual([
      { kind: "text", value: "价格从 $5 到 $10，总计 $100" },
    ]);
    expect(splitMathText("范围 $5-$10 美元")).toEqual([{ kind: "text", value: "范围 $5-$10 美元" }]);

    expect(splitMathText("当 $x > 0$ 时")).toEqual([
      { kind: "text", value: "当 " },
      { kind: "math", value: "x > 0", display: false },
      { kind: "text", value: " 时" },
    ]);

    expect(splitMathText("公式 $$E = mc^2$$ 完成")).toEqual([
      { kind: "text", value: "公式 " },
      { kind: "math", value: "E = mc^2", display: true },
      { kind: "text", value: " 完成" },
    ]);

    expect(splitMathText("行内 \\(\\alpha + \\beta\\) 与块 \\[\\sum_{i=1}^n i\\]")).toEqual([
      { kind: "text", value: "行内 " },
      { kind: "math", value: "\\alpha + \\beta", display: false },
      { kind: "text", value: " 与块 " },
      { kind: "math", value: "\\sum_{i=1}^n i", display: true },
    ]);
  });
});

describe("parseTableSpec & parseTimelineSpec", () => {
  it("validates structured tables and timelines", () => {
    const table = parseTableSpec(
      JSON.stringify({
        version: 1,
        title: "服务健康度",
        columns: [
          { field: "service", label: "服务" },
          { field: "latency", label: "延迟", type: "number", unit: "ms" },
          { field: "status", label: "状态", type: "badge" },
          { field: "sla", label: "达标率", type: "progress" },
        ],
        data: [
          { service: "API", latency: 32, status: "正常", sla: 99 },
          { service: "Worker", latency: 110, status: "告警", sla: 84 },
        ],
        scope: { kind: "subset", returnedRows: 2, totalRows: 50 },
      }),
    );
    expect(table.columns).toHaveLength(4);
    expect(table.scope?.totalRows).toBe(50);

    const timeline = parseTimelineSpec(
      JSON.stringify({
        version: 1,
        title: "发布里程碑",
        items: [
          { time: "10:00", title: "构建产物", status: "done", tag: "CI" },
          { time: "10:15", title: "灰度验证", status: "active", description: "观察错误率" },
        ],
      }),
    );
    expect(timeline.items).toHaveLength(2);
    expect(timeline.items[0].status).toBe("done");
  });
});

describe("RichMarkdown new blocks integration", () => {
  beforeEach(() => {
    vi.stubGlobal("IS_REACT_ACT_ENVIRONMENT", true);
  });

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it("renders crab-table with interactive sort, crab-timeline, multi-KPI strip, and diff blocks", async () => {
    const host = document.createElement("div");
    const root = createRoot(host);

    const md = [
      "```crab-table",
      JSON.stringify({
        version: 1,
        title: "接口列表",
        columns: [
          { field: "name", label: "名称" },
          { field: "ms", label: "耗时", type: "number", unit: "ms" },
          { field: "state", label: "状态", type: "badge" },
        ],
        data: [
          { name: "Beta", ms: 200, state: "告警" },
          { name: "Alpha", ms: 50, state: "正常" },
        ],
      }),
      "```",
      "",
      "```crab-timeline",
      JSON.stringify({
        version: 1,
        title: "排查过程",
        items: [{ time: "14:00", title: "定位根因", status: "done" }],
      }),
      "```",
      "",
      "```crab-kpi",
      JSON.stringify({
        version: 1,
        title: "概览",
        items: [
          { title: "QPS", value: 1200, trend: "up" },
          { title: "错误率", value: "0.02%", trend: "down", sentiment: "positive" },
        ],
      }),
      "```",
      "",
      "```diff",
      "@@ -1,2 +1,2 @@",
      "-const a = 1;",
      "+const a = 2;",
      "```",
    ].join("\n");

    try {
      await act(async () => {
        root.render(<RichMarkdown>{md}</RichMarkdown>);
      });

      expect(host.querySelector(".crab-table")).not.toBeNull();
      expect(host.querySelectorAll(".crab-table tbody tr")).toHaveLength(2);
      expect(host.querySelector(".crab-table__badge--positive")?.textContent).toBe("正常");
      expect(host.querySelector(".crab-table__badge--warning")?.textContent).toBe("告警");

      // Click sort button on first column ("名称") -> Alpha should become first row
      const sortBtn = host.querySelector(".crab-table__sort") as HTMLButtonElement;
      await act(async () => {
        sortBtn.click();
      });
      const firstCell = host.querySelector(".crab-table tbody tr td")?.textContent;
      expect(firstCell).toBe("Alpha");

      // Timeline rendered
      expect(host.querySelector(".crab-timeline__title")?.textContent).toBe("定位根因");

      // Multi-KPI strip rendered with decoupled sentiment
      expect(host.querySelectorAll(".kpi-grid .kpi-block")).toHaveLength(2);

      // Diff block rendered with +1 / -1 stats
      expect(host.querySelector(".crab-diff__stat--add")?.textContent).toBe("+1");
      expect(host.querySelector(".crab-diff__stat--del")?.textContent).toBe("-1");
      expect(host.querySelector(".crab-diff__line--add")).not.toBeNull();
      expect(host.querySelector(".crab-diff__line--del")).not.toBeNull();
    } finally {
      act(() => root.unmount());
    }
  });

  it("renders LaTeX math via KaTeX without triggering on currency", async () => {
    const host = document.createElement("div");
    const root = createRoot(host);
    const md = "预算 $5 到 $10，公式 $a^2 + b^2 = c^2$ 以及：\n\n$$E = mc^2$$";
    try {
      await act(async () => {
        root.render(<RichMarkdown>{md}</RichMarkdown>);
      });
      // Wait for lazy KaTeX dynamic import to settle under jsdom
      for (let i = 0; i < 20 && !host.querySelector(".katex"); i += 1) {
        await act(async () => {
          await new Promise((r) => setTimeout(r, 25));
        });
      }
      expect(host.textContent).toContain("预算 $5 到 $10");
      expect(host.querySelector(".crab-math-inline")).not.toBeNull();
      expect(host.querySelector(".crab-math-block")).not.toBeNull();
      expect(host.querySelector(".katex")).not.toBeNull();
    } finally {
      act(() => root.unmount());
    }
  });
});
