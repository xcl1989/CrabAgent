import { memo, type ReactElement } from "react";
import {
  Area,
  AreaChart,
  Bar,
  BarChart,
  CartesianGrid,
  Cell,
  ComposedChart,
  Funnel,
  FunnelChart,
  LabelList,
  Legend,
  Line,
  LineChart,
  Pie,
  PieChart,
  PolarAngleAxis,
  PolarGrid,
  PolarRadiusAxis,
  Radar,
  RadarChart,
  ReferenceLine,
  Scatter,
  ScatterChart,
  Tooltip,
  Treemap,
  XAxis,
  YAxis,
} from "recharts";
import { MeasuredChartContainer } from "../charts/MeasuredChartContainer";
import type { ChartSeries, CrabChartSpec } from "./chartSchema";
import { formatNumericValue } from "./csvExport";
import { useVisualizationExpanded } from "./VisualizationFrame";

const COLORS = [
  "var(--brand)",
  "var(--accent)",
  "var(--warning)",
  "var(--accent-2)",
  "var(--success)",
  "var(--danger)",
  "#0ea5e9",
  "#ec4899",
  "#14b8a6",
  "#f97316",
  "#6366f1",
  "#84cc16",
];

function seriesColor(item: ChartSeries, index: number): string {
  return item.color || COLORS[index % COLORS.length];
}

function tooltipConfig(spec: CrabChartSpec) {
  const seriesByName = new Map<string, ChartSeries>();
  for (const s of spec.series) {
    seriesByName.set(s.field, s);
    if (s.name) seriesByName.set(s.name, s);
  }
  return {
    contentStyle: {
      background: "var(--bg-secondary)",
      border: "1px solid var(--border)",
      borderRadius: 8,
      fontSize: 12,
      boxShadow: "0 8px 24px color-mix(in srgb, var(--text-primary) 12%, transparent)",
    },
    labelStyle: { color: "var(--text-secondary)", fontWeight: 600, marginBottom: 4 },
    itemStyle: { color: "var(--text-primary)", padding: "1px 0" },
    formatter: (value: unknown, name: unknown) => {
      const series = seriesByName.get(String(name ?? ""));
      const unit = series?.unit ?? (series?.yAxis === "right" ? spec.y?.rightUnit : spec.y?.unit);
      const decimals = series?.decimals ?? spec.y?.decimals;
      if (typeof value === "number") {
        return [formatNumericValue(value, { unit, decimals }), String(name ?? "")];
      }
      return [value == null ? "—" : String(value), String(name ?? "")];
    },
  };
}

function tickFormatterFor(unit?: string, decimals?: number) {
  return (value: unknown) => {
    if (typeof value === "number") {
      return formatNumericValue(value, { unit, decimals, compact: true });
    }
    const text = String(value ?? "");
    return text.length > 16 ? `${text.slice(0, 15)}…` : text;
  };
}

function hasRightAxis(spec: CrabChartSpec): boolean {
  return spec.series.some((s) => s.yAxis === "right");
}

function referenceLineNodes(spec: CrabChartSpec, dualAxis: boolean) {
  if (!spec.referenceLines?.length) return null;
  return spec.referenceLines.map((line, idx) => (
    <ReferenceLine
      key={`ref-${idx}`}
      y={line.value}
      yAxisId={dualAxis ? line.yAxis || "left" : undefined}
      stroke={line.color || "var(--danger)"}
      strokeDasharray="4 4"
      label={
        line.label
          ? {
              value: line.label,
              position: "insideTopRight",
              fill: line.color || "var(--danger)",
              fontSize: 11,
            }
          : undefined
      }
    />
  ));
}

function cartesianAxes(spec: CrabChartSpec) {
  const dual = hasRightAxis(spec);
  const leftUnit = spec.y?.unit ?? spec.series.find((s) => s.yAxis !== "right")?.unit;
  const rightUnit = spec.y?.rightUnit ?? spec.series.find((s) => s.yAxis === "right")?.unit;
  const leftDecimals = spec.y?.decimals ?? spec.series.find((s) => s.yAxis !== "right")?.decimals;
  const rightDecimals = spec.series.find((s) => s.yAxis === "right")?.decimals ?? spec.y?.decimals;

  return (
    <>
      <CartesianGrid stroke="var(--border)" strokeDasharray="3 3" vertical={false} />
      <XAxis
        dataKey={spec.x?.field}
        type={spec.x?.type || "category"}
        name={spec.x?.label}
        tick={{ fill: "var(--text-tertiary)", fontSize: 11 }}
        axisLine={false}
        tickLine={false}
        label={
          spec.x?.label
            ? { value: spec.x.label, position: "insideBottom", offset: -4, fill: "var(--text-secondary)", fontSize: 11 }
            : undefined
        }
      />
      <YAxis
        yAxisId={dual ? "left" : undefined}
        name={spec.y?.label}
        tick={{ fill: "var(--text-tertiary)", fontSize: 11 }}
        tickFormatter={tickFormatterFor(leftUnit, leftDecimals)}
        axisLine={false}
        tickLine={false}
        width={56}
        label={
          spec.y?.label
            ? {
                value: spec.y.label,
                angle: -90,
                position: "insideLeft",
                offset: 10,
                fill: "var(--text-secondary)",
                fontSize: 11,
                style: { textAnchor: "middle" },
              }
            : undefined
        }
      />
      {dual && (
        <YAxis
          yAxisId="right"
          orientation="right"
          name={spec.y?.rightLabel}
          tick={{ fill: "var(--text-tertiary)", fontSize: 11 }}
          tickFormatter={tickFormatterFor(rightUnit, rightDecimals)}
          axisLine={false}
          tickLine={false}
          width={56}
          label={
            spec.y?.rightLabel
              ? {
                  value: spec.y.rightLabel,
                  angle: 90,
                  position: "insideRight",
                  offset: 10,
                  fill: "var(--text-secondary)",
                  fontSize: 11,
                  style: { textAnchor: "middle" },
                }
              : undefined
          }
        />
      )}
      <Tooltip {...tooltipConfig(spec)} />
      {spec.series.length > 1 && <Legend wrapperStyle={{ fontSize: 12, paddingTop: 8 }} />}
      {referenceLineNodes(spec, dual)}
    </>
  );
}

function horizontalBarAxes(spec: CrabChartSpec) {
  const xField = spec.x?.field || "";
  const longest = spec.data.reduce((max, row) => Math.max(max, String(row[xField] ?? "").length), 4);
  const categoryWidth = Math.min(148, Math.max(64, longest * 8 + 16));
  const unit = spec.y?.unit ?? spec.series[0]?.unit;
  const decimals = spec.y?.decimals ?? spec.series[0]?.decimals;

  return (
    <>
      <CartesianGrid stroke="var(--border)" strokeDasharray="3 3" horizontal={false} />
      <XAxis
        type="number"
        tick={{ fill: "var(--text-tertiary)", fontSize: 11 }}
        tickFormatter={tickFormatterFor(unit, decimals)}
        axisLine={false}
        tickLine={false}
        label={
          spec.y?.label
            ? { value: spec.y.label, position: "insideBottom", offset: -4, fill: "var(--text-secondary)", fontSize: 11 }
            : undefined
        }
      />
      <YAxis
        type="category"
        dataKey={xField}
        width={categoryWidth}
        tick={{ fill: "var(--text-secondary)", fontSize: 11 }}
        tickFormatter={(v) => {
          const text = String(v ?? "");
          return text.length > 16 ? `${text.slice(0, 15)}…` : text;
        }}
        axisLine={false}
        tickLine={false}
      />
      <Tooltip {...tooltipConfig(spec)} />
      {spec.series.length > 1 && <Legend wrapperStyle={{ fontSize: 12, paddingTop: 8 }} />}
      {spec.referenceLines?.map((line, idx) => (
        <ReferenceLine
          key={`ref-${idx}`}
          x={line.value}
          stroke={line.color || "var(--danger)"}
          strokeDasharray="4 4"
          label={line.label ? { value: line.label, position: "top", fill: line.color || "var(--danger)", fontSize: 11 } : undefined}
        />
      ))}
    </>
  );
}

function TreemapCell(props: any) {
  const { x, y, width, height, index, name, size, unit, decimals } = props;
  if (width < 4 || height < 4) return null;
  const fill = COLORS[index % COLORS.length];
  const showName = width > 46 && height > 24;
  const showValue = width > 54 && height > 40 && typeof size === "number";
  return (
    <g>
      <rect
        x={x}
        y={y}
        width={width}
        height={height}
        rx={4}
        style={{ fill, stroke: "var(--bg-secondary)", strokeWidth: 2, fillOpacity: 0.88 }}
      />
      {showName && (
        <text
          x={x + 8}
          y={y + 18}
          fill="#ffffff"
          fontSize={11}
          fontWeight={600}
          style={{ pointerEvents: "none" }}
        >
          {String(name ?? "").slice(0, Math.max(3, Math.floor((width - 14) / 8)))}
        </text>
      )}
      {showValue && (
        <text
          x={x + 8}
          y={y + 34}
          fill="rgba(255,255,255,0.88)"
          fontSize={10}
          style={{ pointerEvents: "none" }}
        >
          {formatNumericValue(size, { unit, decimals, compact: true })}
        </text>
      )}
    </g>
  );
}

function renderSingleChart(spec: CrabChartSpec, width: number, height: number): ReactElement {
  const dual = hasRightAxis(spec);
  const margin = {
    top: 12,
    right: dual ? 16 : 18,
    bottom: spec.x?.label || (spec.type === "bar" && spec.layout === "horizontal" && spec.y?.label) ? 22 : 8,
    left: spec.y?.label && !(spec.type === "bar" && spec.layout === "horizontal") ? 12 : 4,
  };

  if (spec.type === "bar") {
    const isHorizontal = spec.layout === "horizontal";
    return (
      <BarChart
        width={width}
        height={height}
        data={spec.data}
        layout={isHorizontal ? "vertical" : "horizontal"}
        margin={margin}
      >
        {isHorizontal ? horizontalBarAxes(spec) : cartesianAxes(spec)}
        {spec.series.map((item, index) => (
          <Bar
            key={item.field}
            dataKey={item.field}
            name={item.name || item.field}
            fill={seriesColor(item, index)}
            yAxisId={!isHorizontal && dual ? item.yAxis || "left" : undefined}
            stackId={item.stackId || (spec.stacked ? "stack" : undefined)}
            radius={isHorizontal ? [0, 4, 4, 0] : [4, 4, 0, 0]}
            maxBarSize={44}
          />
        ))}
      </BarChart>
    );
  }

  if (spec.type === "line") {
    return (
      <LineChart width={width} height={height} data={spec.data} margin={margin}>
        {cartesianAxes(spec)}
        {spec.series.map((item, index) => (
          <Line
            key={item.field}
            type="monotone"
            dataKey={item.field}
            name={item.name || item.field}
            stroke={seriesColor(item, index)}
            yAxisId={dual ? item.yAxis || "left" : undefined}
            strokeWidth={2}
            dot={spec.data.length <= 24 ? { r: 3 } : false}
            activeDot={{ r: 5 }}
            connectNulls={false}
          />
        ))}
      </LineChart>
    );
  }

  if (spec.type === "area") {
    return (
      <AreaChart width={width} height={height} data={spec.data} margin={margin}>
        {cartesianAxes(spec)}
        {spec.series.map((item, index) => {
          const color = seriesColor(item, index);
          return (
            <Area
              key={item.field}
              type="monotone"
              dataKey={item.field}
              name={item.name || item.field}
              stroke={color}
              fill={color}
              fillOpacity={0.2}
              strokeWidth={2}
              yAxisId={dual ? item.yAxis || "left" : undefined}
              stackId={item.stackId || (spec.stacked ? "stack" : undefined)}
              connectNulls={false}
            />
          );
        })}
      </AreaChart>
    );
  }

  if (spec.type === "composed") {
    return (
      <ComposedChart width={width} height={height} data={spec.data} margin={margin}>
        {cartesianAxes(spec)}
        {spec.series.map((item, index) => {
          const kind = item.type || (index === 0 ? "bar" : "line");
          const color = seriesColor(item, index);
          const yAxisId = dual ? item.yAxis || "left" : undefined;
          const stackId = item.stackId || (spec.stacked ? "stack" : undefined);
          if (kind === "bar") {
            return (
              <Bar
                key={item.field}
                dataKey={item.field}
                name={item.name || item.field}
                fill={color}
                yAxisId={yAxisId}
                stackId={stackId}
                radius={[4, 4, 0, 0]}
                maxBarSize={44}
              />
            );
          }
          if (kind === "area") {
            return (
              <Area
                key={item.field}
                type="monotone"
                dataKey={item.field}
                name={item.name || item.field}
                stroke={color}
                fill={color}
                fillOpacity={0.2}
                strokeWidth={2}
                yAxisId={yAxisId}
                stackId={stackId}
              />
            );
          }
          return (
            <Line
              key={item.field}
              type="monotone"
              dataKey={item.field}
              name={item.name || item.field}
              stroke={color}
              strokeWidth={2}
              dot={spec.data.length <= 24 ? { r: 3 } : false}
              yAxisId={yAxisId}
            />
          );
        })}
      </ComposedChart>
    );
  }

  if (spec.type === "scatter") {
    const xField = spec.x?.field || "";
    const yUnit = spec.y?.unit ?? spec.series[0]?.unit;
    const yDecimals = spec.y?.decimals ?? spec.series[0]?.decimals;
    return (
      <ScatterChart width={width} height={height} margin={margin}>
        <CartesianGrid stroke="var(--border)" strokeDasharray="3 3" />
        <XAxis
          type="number"
          dataKey="__x"
          name={spec.x?.label || xField}
          tick={{ fill: "var(--text-tertiary)", fontSize: 11 }}
          axisLine={false}
          tickLine={false}
          label={
            spec.x?.label
              ? { value: spec.x.label, position: "insideBottom", offset: -4, fill: "var(--text-secondary)", fontSize: 11 }
              : undefined
          }
        />
        <YAxis
          type="number"
          dataKey="__y"
          name={spec.y?.label || spec.series[0]?.name || spec.series[0]?.field}
          tick={{ fill: "var(--text-tertiary)", fontSize: 11 }}
          tickFormatter={tickFormatterFor(yUnit, yDecimals)}
          axisLine={false}
          tickLine={false}
          width={56}
          label={
            spec.y?.label
              ? {
                  value: spec.y.label,
                  angle: -90,
                  position: "insideLeft",
                  offset: 10,
                  fill: "var(--text-secondary)",
                  fontSize: 11,
                  style: { textAnchor: "middle" },
                }
              : undefined
          }
        />
        <Tooltip
          cursor={{ strokeDasharray: "3 3" }}
          contentStyle={{
            background: "var(--bg-secondary)",
            border: "1px solid var(--border)",
            borderRadius: 8,
            fontSize: 12,
          }}
          labelStyle={{ color: "var(--text-secondary)" }}
          itemStyle={{ color: "var(--text-primary)" }}
        />
        {spec.series.length > 1 && <Legend wrapperStyle={{ fontSize: 12, paddingTop: 8 }} />}
        {spec.series.map((item, index) => {
          const points = spec.data
            .map((row) => {
              const xv = row[xField];
              const yv = row[item.field];
              if (typeof xv !== "number" || typeof yv !== "number") return null;
              return { ...row, __x: xv, __y: yv };
            })
            .filter((p): p is Record<string, string | number | null> & { __x: number; __y: number } => p !== null);
          return (
            <Scatter
              key={item.field}
              name={item.name || item.field}
              data={points}
              fill={seriesColor(item, index)}
            />
          );
        })}
      </ScatterChart>
    );
  }

  if (spec.type === "radar") {
    const xField = spec.x?.field || "";
    return (
      <RadarChart width={width} height={height} data={spec.data} cx="50%" cy="50%" outerRadius="72%">
        <PolarGrid stroke="var(--border)" />
        <PolarAngleAxis dataKey={xField} tick={{ fill: "var(--text-secondary)", fontSize: 11 }} />
        <PolarRadiusAxis tick={{ fill: "var(--text-tertiary)", fontSize: 10 }} />
        <Tooltip {...tooltipConfig(spec)} />
        {spec.series.length > 1 && <Legend wrapperStyle={{ fontSize: 12 }} />}
        {spec.series.map((item, index) => {
          const color = seriesColor(item, index);
          return (
            <Radar
              key={item.field}
              name={item.name || item.field}
              dataKey={item.field}
              stroke={color}
              fill={color}
              fillOpacity={0.22}
              strokeWidth={2}
            />
          );
        })}
      </RadarChart>
    );
  }

  if (spec.type === "funnel") {
    const primary = spec.series[0];
    const nameField = spec.x?.field || "name";
    const funnelData = spec.data.map((row, idx) => ({
      name: String(row[nameField] ?? `#${idx + 1}`),
      value: typeof row[primary.field] === "number" ? (row[primary.field] as number) : 0,
      fill: COLORS[idx % COLORS.length],
    }));
    return (
      <FunnelChart width={width} height={height}>
        <Tooltip {...tooltipConfig(spec)} />
        <Funnel dataKey="value" nameKey="name" data={funnelData} isAnimationActive={false}>
          {funnelData.map((entry, idx) => (
            <Cell key={idx} fill={entry.fill} />
          ))}
          <LabelList
            position="right"
            fill="var(--text-secondary)"
            stroke="none"
            dataKey="name"
            style={{ fontSize: 11 }}
          />
        </Funnel>
      </FunnelChart>
    );
  }

  if (spec.type === "treemap") {
    const primary = spec.series[0];
    const nameField = spec.x?.field || "name";
    const treeData = spec.data
      .map((row, idx) => ({
        name: String(row[nameField] ?? `#${idx + 1}`),
        size: typeof row[primary.field] === "number" && (row[primary.field] as number) > 0 ? (row[primary.field] as number) : 0,
      }))
      .filter((d) => d.size > 0);
    return (
      <Treemap
        width={width}
        height={height}
        data={treeData}
        dataKey="size"
        nameKey="name"
        isAnimationActive={false}
        content={<TreemapCell unit={primary.unit ?? spec.y?.unit} decimals={primary.decimals ?? spec.y?.decimals} />}
      >
        <Tooltip {...tooltipConfig(spec)} />
      </Treemap>
    );
  }

  // Single-series pie / donut (centered!)
  const primary = spec.series[0];
  const nameKey = spec.x?.field || "name";
  const radius = Math.max(56, Math.min(width, height) * 0.34);
  const total = spec.data.reduce(
    (sum, row) => sum + (typeof row[primary.field] === "number" ? (row[primary.field] as number) : 0),
    0,
  );
  return (
    <PieChart width={width} height={height}>
      <Tooltip {...tooltipConfig(spec)} />
      <Legend wrapperStyle={{ fontSize: 12 }} />
      <Pie
        data={spec.data}
        dataKey={primary.field}
        nameKey={nameKey}
        name={primary.name || primary.field}
        cx="50%"
        cy="47%"
        innerRadius={spec.donut ? Math.round(radius * 0.56) : 0}
        outerRadius={Math.round(radius)}
        paddingAngle={spec.donut ? 2 : 0}
        label={({ percent }) => (typeof percent === "number" && percent >= 0.04 ? `${(percent * 100).toFixed(0)}%` : "")}
        labelLine={false}
      >
        {spec.data.map((_, index) => (
          <Cell key={index} fill={COLORS[index % COLORS.length]} />
        ))}
      </Pie>
      {spec.donut && total > 0 && (
        <text
          x="50%"
          y="47%"
          textAnchor="middle"
          dominantBaseline="central"
          fill="var(--text-primary)"
          fontSize={14}
          fontWeight={700}
        >
          {formatNumericValue(total, {
            unit: primary.unit ?? spec.y?.unit,
            decimals: primary.decimals ?? spec.y?.decimals,
            compact: true,
          })}
        </text>
      )}
    </PieChart>
  );
}

export default memo(function ChartCanvas({ spec }: { spec: CrabChartSpec }) {
  const expanded = useVisualizationExpanded();

  if (spec.data.length === 0) {
    return <div className="visualization-empty">{spec.emptyMessage || "暂无可展示的数据"}</div>;
  }

  // Multi-series pie fallback: render a clean responsive grid of small pies so they never overlap.
  if (spec.type === "pie" && spec.series.length > 1) {
    const nameKey = spec.x?.field || "name";
    return (
      <div className="chart-pie-grid">
        {spec.series.map((item) => (
          <div key={item.field} className="chart-pie-grid__cell">
            <div className="chart-pie-grid__label">{item.name || item.field}</div>
            <MeasuredChartContainer height={220}>
              {({ width, height }) => {
                const radius = Math.max(46, Math.min(width, height) * 0.34);
                return (
                  <PieChart width={width} height={height}>
                    <Tooltip {...tooltipConfig(spec)} />
                    <Legend wrapperStyle={{ fontSize: 11 }} />
                    <Pie
                      data={spec.data}
                      dataKey={item.field}
                      nameKey={nameKey}
                      name={item.name || item.field}
                      cx="50%"
                      cy="45%"
                      innerRadius={spec.donut ? Math.round(radius * 0.55) : 0}
                      outerRadius={Math.round(radius)}
                    >
                      {spec.data.map((_, idx) => (
                        <Cell key={idx} fill={COLORS[idx % COLORS.length]} />
                      ))}
                    </Pie>
                  </PieChart>
                );
              }}
            </MeasuredChartContainer>
          </div>
        ))}
      </div>
    );
  }

  const baseHeight =
    spec.type === "bar" && spec.layout === "horizontal"
      ? Math.min(460, Math.max(240, spec.data.length * 34 + 60))
      : 280;

  return (
    <div className="chart-block">
      <MeasuredChartContainer height={baseHeight} fillHeight={expanded} minHeight={260}>
        {({ width, height }) => renderSingleChart(spec, width, height)}
      </MeasuredChartContainer>
    </div>
  );
});
