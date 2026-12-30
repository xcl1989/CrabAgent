import { lazy, Suspense, memo, useCallback, useMemo, useState } from "react";
import { AlertTriangle, BarChart3, Download, Loader2, Table2, TrendingDown, TrendingUp } from "lucide-react";
import {
  parseChartSpec,
  parseKpiSpec,
  type CrabChartSpec,
  type CrabKpiItem,
  type CrabKpiSpec,
} from "./chartSchema";
import { buildCsv, formatNumericValue } from "./csvExport";
import { safeExportName, saveBlob, VisualizationFrame } from "./VisualizationFrame";
import { useStableVisualization } from "./stableVisualization";

const ChartCanvas = lazy(() => import("./ChartCanvas"));

function InvalidVisualization({ label, error, source }: { label: string; error: string; source: string }) {
  return (
    <VisualizationFrame title={label} source={source} hideImageExport>
      <div className="visualization-error">
        <AlertTriangle size={17} />
        <span>{error}，已保留源内容。</span>
      </div>
    </VisualizationFrame>
  );
}

function VisualizationLoading() {
  return (
    <div className="visualization-loading">
      <Loader2 size={16} className="animate-spin" />
      正在生成图表…
    </div>
  );
}

function stableChartSpec(source: string) {
  return parseChartSpec(source);
}

function stableKpiSpec(source: string) {
  return parseKpiSpec(source);
}

function ChartDataTable({ spec }: { spec: CrabChartSpec }) {
  const columns = useMemo(() => {
    const cols: Array<{ key: string; label: string; unit?: string; decimals?: number; numeric?: boolean }> = [];
    if (spec.x?.field) {
      cols.push({ key: spec.x.field, label: spec.x.label || spec.x.field });
    } else if (spec.data[0] && "name" in spec.data[0]) {
      cols.push({ key: "name", label: "名称" });
    }
    for (const s of spec.series) {
      cols.push({
        key: s.field,
        label: s.name || s.field,
        unit: s.unit ?? (s.yAxis === "right" ? spec.y?.rightUnit : spec.y?.unit),
        decimals: s.decimals ?? spec.y?.decimals,
        numeric: true,
      });
    }
    return cols;
  }, [spec]);

  return (
    <div className="chart-data-view">
      <table>
        <thead>
          <tr>
            {columns.map((col) => (
              <th key={col.key} className={col.numeric ? "is-numeric" : undefined}>
                {col.label}
              </th>
            ))}
          </tr>
        </thead>
        <tbody>
          {spec.data.map((row, rowIdx) => (
            <tr key={rowIdx}>
              {columns.map((col) => {
                const raw = row[col.key];
                const formatted =
                  typeof raw === "number"
                    ? formatNumericValue(raw, { unit: col.unit, decimals: col.decimals })
                    : raw == null
                      ? "—"
                      : String(raw);
                return (
                  <td key={col.key} className={col.numeric ? "is-numeric" : undefined}>
                    {formatted}
                  </td>
                );
              })}
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

export const ChartBlock = memo(function ChartBlock({
  source,
  isStreaming = false,
}: {
  source: string;
  isStreaming?: boolean;
}) {
  const parse = useCallback(stableChartSpec, []);
  const { candidate, stable } = useStableVisualization(source, parse);
  const spec = stable?.value;
  const [viewMode, setViewMode] = useState<"chart" | "table">("chart");

  if (!candidate && !isStreaming) {
    return <InvalidVisualization label="数据图表" error="图表配置无效" source={source} />;
  }
  if (!spec) {
    return (
      <VisualizationFrame title="数据图表" source={source}>
        <VisualizationLoading />
      </VisualizationFrame>
    );
  }

  const downloadCsv = () => {
    const keys: string[] = [];
    const headers: string[] = [];
    if (spec.x?.field) {
      keys.push(spec.x.field);
      headers.push(spec.x.label || spec.x.field);
    } else if (spec.data[0] && "name" in spec.data[0]) {
      keys.push("name");
      headers.push("name");
    }
    for (const s of spec.series) {
      if (!keys.includes(s.field)) {
        keys.push(s.field);
        headers.push(s.name || s.field);
      }
    }
    const rows = spec.data.map((row) => keys.map((k) => row[k]));
    const csv = buildCsv(headers, rows);
    saveBlob(
      new Blob([csv], { type: "text/csv;charset=utf-8" }),
      `${safeExportName(spec.title || "chart")}.csv`,
    );
  };

  const extraActions = (
    <>
      <button
        type="button"
        onClick={() => setViewMode((m) => (m === "chart" ? "table" : "chart"))}
        title={viewMode === "chart" ? "切换数据表视图" : "切换图表视图"}
        aria-label={viewMode === "chart" ? "切换数据表视图" : "切换图表视图"}
      >
        {viewMode === "chart" ? <Table2 size={14} /> : <BarChart3 size={14} />}
      </button>
      {spec.data.length > 0 && (
        <button type="button" onClick={downloadCsv} title="下载 CSV 数据" aria-label="下载 CSV 数据">
          <Download size={13} />
        </button>
      )}
    </>
  );

  // The frame may update with prose deltas, but this memoized chart only sees a
  // new spec reference when the parsed visualization payload actually changes.
  return (
    <VisualizationFrame
      title={spec.title || "数据图表"}
      subtitle={spec.data.length > 0 ? `${spec.data.length} 条记录` : undefined}
      source={source}
      extraActions={extraActions}
    >
      {spec.description && <p className="visualization-description">{spec.description}</p>}
      {viewMode === "table" ? (
        <ChartDataTable spec={spec} />
      ) : (
        <Suspense fallback={<VisualizationLoading />}>
          <ChartCanvas spec={spec} />
        </Suspense>
      )}
      {!candidate && isStreaming && <span className="sr-only">图表数据已保持为最后一个有效版本</span>}
    </VisualizationFrame>
  );
});

function KpiSparkline({ values, tone }: { values: number[]; tone: string }) {
  const width = 92;
  const height = 26;
  const pad = 2;
  const min = Math.min(...values);
  const max = Math.max(...values);
  const range = max - min || 1;
  const points = values
    .map((v, i) => {
      const x = pad + (i / (values.length - 1)) * (width - pad * 2);
      const y = height - pad - ((v - min) / range) * (height - pad * 2);
      return `${x.toFixed(1)},${y.toFixed(1)}`;
    })
    .join(" ");
  return (
    <svg className="kpi-sparkline" width={width} height={height} viewBox={`0 0 ${width} ${height}`} aria-hidden="true">
      <polyline fill="none" stroke={tone} strokeWidth={1.75} strokeLinecap="round" strokeLinejoin="round" points={points} />
    </svg>
  );
}

function resolveSentiment(item: CrabKpiItem): "positive" | "negative" | "neutral" {
  if (item.sentiment) return item.sentiment;
  if (item.trend === "up") return "positive";
  if (item.trend === "down") return "negative";
  return "neutral";
}

const KpiCard = memo(function KpiCard({ item }: { item: CrabKpiItem }) {
  const Trend = item.trend === "up" ? TrendingUp : item.trend === "down" ? TrendingDown : null;
  const sentiment = resolveSentiment(item);
  const toneClass =
    sentiment === "positive"
      ? "kpi-block__change--up"
      : sentiment === "negative"
        ? "kpi-block__change--down"
        : "kpi-block__change--neutral";
  const sparkStroke =
    sentiment === "positive"
      ? "var(--success)"
      : sentiment === "negative"
        ? "var(--danger)"
        : "var(--brand)";

  const displayValue =
    typeof item.value === "number" ? formatNumericValue(item.value, { unit: item.unit }) : item.unit ? `${item.value} ${item.unit}` : item.value;

  return (
    <div className="kpi-block">
      <div className="kpi-block__head">
        <span className="kpi-block__title">{item.title}</span>
        {item.period && <span className="kpi-block__period">{item.period}</span>}
      </div>
      <div className="kpi-block__body">
        <strong>{displayValue}</strong>
        {item.sparkline && <KpiSparkline values={item.sparkline} tone={sparkStroke} />}
      </div>
      {(item.change || item.baseline) && (
        <div className="kpi-block__delta">
          {item.change && (
            <span className={`kpi-block__change ${toneClass}`}>
              {Trend && <Trend size={14} />}
              {item.change}
            </span>
          )}
          {item.baseline && <span className="kpi-block__baseline">{item.baseline}</span>}
        </div>
      )}
      {item.description && <small>{item.description}</small>}
    </div>
  );
});

export const KpiBlock = memo(function KpiBlock({
  source,
  isStreaming = false,
}: {
  source: string;
  isStreaming?: boolean;
}) {
  const parse = useCallback(stableKpiSpec, []);
  const { candidate, stable } = useStableVisualization(source, parse);
  const spec = stable?.value;

  if (!candidate && !isStreaming) {
    return <InvalidVisualization label="数据摘要" error="指标卡配置无效" source={source} />;
  }
  if (!spec) {
    return (
      <VisualizationFrame title="数据摘要" source={source}>
        <VisualizationLoading />
      </VisualizationFrame>
    );
  }

  return (
    <VisualizationFrame
      title={spec.items.length > 1 ? spec.title : "数据摘要"}
      subtitle={spec.items.length > 1 ? `${spec.items.length} 项指标` : undefined}
      source={source}
    >
      <KpiContent spec={spec} />
    </VisualizationFrame>
  );
});

const KpiContent = memo(function KpiContent({ spec }: { spec: CrabKpiSpec }) {
  if (spec.items.length === 1) {
    return <KpiCard item={spec.items[0]} />;
  }
  return (
    <div>
      {spec.description && <p className="visualization-description">{spec.description}</p>}
      <div className="kpi-grid">
        {spec.items.map((item, idx) => (
          <KpiCard key={`${item.title}-${idx}`} item={item} />
        ))}
      </div>
    </div>
  );
});
