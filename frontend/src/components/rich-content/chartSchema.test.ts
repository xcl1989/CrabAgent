import { describe, expect, it } from "vitest";
import { parseChartSpec, parseKpiSpec } from "./chartSchema";

describe("parseChartSpec", () => {
  it("accepts the current object series format", () => {
    const chart = parseChartSpec(
      JSON.stringify({
        version: 1,
        type: "bar",
        x: { field: "month" },
        series: [{ field: "revenue", name: "收入" }],
        data: [{ month: "1月", revenue: 120 }],
      }),
    );
    expect(chart.x?.field).toBe("month");
    expect(chart.series[0]).toMatchObject({ field: "revenue", name: "收入", color: undefined });
  });

  it("renders historical xField and string-series messages", () => {
    const chart = parseChartSpec(
      JSON.stringify({
        version: 1,
        type: "bar",
        xField: "month",
        series: ["收入"],
        data: [{ month: "1月", 收入: 120 }],
      }),
    );
    expect(chart.x?.field).toBe("month");
    expect(chart.series[0].field).toBe("收入");
  });

  it("infers a text category field when x is omitted", () => {
    const chart = parseChartSpec(
      JSON.stringify({
        version: 1,
        type: "line",
        series: ["revenue"],
        data: [{ month: "1月", revenue: 120 }],
      }),
    );
    expect(chart.x?.field).toBe("month");
  });

  it("supports new chart types, dual Y-axis, horizontal/stacked layout, donut, and referenceLines", () => {
    const composed = parseChartSpec(
      JSON.stringify({
        version: 1,
        type: "composed",
        title: "营收与增速",
        layout: "vertical",
        stacked: true,
        x: { field: "q", label: "季度" },
        y: { label: "营收", unit: "万", rightLabel: "增速", rightUnit: "%" },
        series: [
          { field: "rev", name: "营收", type: "bar", yAxis: "left" },
          { field: "growth", name: "增速", type: "line", yAxis: "right", unit: "%", decimals: 1 },
        ],
        referenceLines: [{ value: 100, label: "目标线", color: "#ef4444" }],
        data: [{ q: "Q1", rev: 120, growth: 12.5 }],
      }),
    );
    expect(composed.type).toBe("composed");
    expect(composed.series[1].yAxis).toBe("right");
    expect(composed.referenceLines?.[0].label).toBe("目标线");

    for (const type of ["radar", "funnel", "treemap"] as const) {
      const parsed = parseChartSpec(
        JSON.stringify({
          version: 1,
          type,
          x: type === "radar" ? { field: "metric" } : undefined,
          series: [{ field: "score", name: "得分" }],
          data: [{ metric: "性能", name: "阶段一", score: 85 }],
        }),
      );
      expect(parsed.type).toBe(type);
    }
  });

  it("infers numeric x field for scatter plots", () => {
    const scatter = parseChartSpec(
      JSON.stringify({
        version: 1,
        type: "scatter",
        series: [{ field: "latency", name: "延迟" }],
        data: [{ qps: 100, latency: 12.4 }],
      }),
    );
    expect(scatter.x?.field).toBe("qps");
  });

  it("rejects executable, non-finite, or oversized data", () => {
    expect(() =>
      parseChartSpec(
        JSON.stringify({
          version: 1,
          type: "bar",
          series: ["revenue"],
          data: [{ month: "1月", revenue: { value: 120 } }],
        }),
      ),
    ).toThrow("无效字段");

    expect(() =>
      parseChartSpec(
        JSON.stringify({
          version: 1,
          type: "bar",
          x: { field: "m" },
          series: [{ field: "v" }],
          data: [],
        }),
      ),
    ).toThrow("1-200");
  });
});

describe("parseKpiSpec", () => {
  it("accepts a legacy single KPI and normalizes items", () => {
    const kpi = parseKpiSpec(JSON.stringify({ version: 1, title: "转化率", value: "18.6%", trend: "up" }));
    expect(kpi).toMatchObject({ title: "转化率", trend: "up" });
    expect(kpi.items).toHaveLength(1);
  });

  it("accepts a multi-metric KPI strip with sentiment and sparkline", () => {
    const kpi = parseKpiSpec(
      JSON.stringify({
        version: 1,
        title: "核心指标",
        items: [
          {
            title: "P99 延迟",
            value: 42,
            unit: "ms",
            change: "-18%",
            trend: "down",
            sentiment: "positive",
            period: "近7天",
            baseline: "较上周",
            sparkline: [55, 51, 49, 46, 42],
          },
          { title: "可用性", value: "99.98%", trend: "up" },
        ],
      }),
    );
    expect(kpi.items).toHaveLength(2);
    expect(kpi.items[0].sentiment).toBe("positive");
    expect(kpi.items[0].sparkline).toEqual([55, 51, 49, 46, 42]);
  });
});
