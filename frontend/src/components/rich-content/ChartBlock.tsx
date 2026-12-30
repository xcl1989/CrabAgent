import { lazy, Suspense, memo, useCallback } from "react";
import { AlertTriangle, Loader2, TrendingDown, TrendingUp } from "lucide-react";
import { parseChartSpec, parseKpiSpec, type CrabKpiSpec } from "./chartSchema";
import { VisualizationFrame } from "./VisualizationFrame";
import { useStableVisualization } from "./stableVisualization";

const ChartCanvas = lazy(() => import("./ChartCanvas"));

function InvalidVisualization({ label, error, source }: { label: string; error: string; source: string }) {
  return <VisualizationFrame title={label} source={source}><div className="visualization-error"><AlertTriangle size={17} /><span>{error}，已保留源内容。</span></div></VisualizationFrame>;
}

function VisualizationLoading() {
  return <div className="visualization-loading"><Loader2 size={16} className="animate-spin" />正在生成图表…</div>;
}

function stableChartSpec(source: string) {
  return parseChartSpec(source);
}

function stableKpiSpec(source: string) {
  return parseKpiSpec(source);
}

export const ChartBlock = memo(function ChartBlock({ source, isStreaming = false }: { source: string; isStreaming?: boolean }) {
  const parse = useCallback(stableChartSpec, []);
  const { candidate, stable } = useStableVisualization(source, parse);
  const spec = stable?.value;

  if (!candidate && !isStreaming) {
    return <InvalidVisualization label="数据图表" error="图表配置无效" source={source} />;
  }
  if (!spec) {
    return <VisualizationFrame title="数据图表" source={source}><VisualizationLoading /></VisualizationFrame>;
  }

  // The frame may update with prose deltas, but this memoized chart only sees a
  // new spec reference when the parsed visualization payload actually changes.
  return <VisualizationFrame title={spec.title || "数据图表"} source={source}>
    {spec.description && <p className="visualization-description">{spec.description}</p>}
    <Suspense fallback={<VisualizationLoading />}><ChartCanvas spec={spec} /></Suspense>
    {!candidate && isStreaming && <span className="sr-only">图表数据已保持为最后一个有效版本</span>}
  </VisualizationFrame>;
});

export const KpiBlock = memo(function KpiBlock({ source, isStreaming = false }: { source: string; isStreaming?: boolean }) {
  const parse = useCallback(stableKpiSpec, []);
  const { candidate, stable } = useStableVisualization(source, parse);
  const spec = stable?.value;

  if (!candidate && !isStreaming) {
    return <InvalidVisualization label="数据摘要" error="指标卡配置无效" source={source} />;
  }
  if (!spec) {
    return <VisualizationFrame title="数据摘要" source={source}><VisualizationLoading /></VisualizationFrame>;
  }

  return <VisualizationFrame title="数据摘要" source={source}><KpiContent spec={spec} /></VisualizationFrame>;
});

const KpiContent = memo(function KpiContent({ spec }: { spec: CrabKpiSpec }) {
  const Trend = spec.trend === "up" ? TrendingUp : spec.trend === "down" ? TrendingDown : null;
  return <div className="kpi-block"><span className="kpi-block__title">{spec.title}</span><strong>{spec.value}</strong>{spec.change && <span className={`kpi-block__change kpi-block__change--${spec.trend || "neutral"}`}>{Trend && <Trend size={14} />}{spec.change}</span>}{spec.description && <small>{spec.description}</small>}</div>;
});
