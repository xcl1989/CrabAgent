import { cloneElement, memo, type ReactElement } from "react";
import {
  Area, AreaChart, Bar, BarChart, CartesianGrid, Cell, Legend, Line, LineChart, Pie, PieChart,
  Scatter, ScatterChart, Tooltip, XAxis, YAxis,
} from "recharts";
import { MeasuredChartContainer } from "../charts/MeasuredChartContainer";
import type { CrabChartSpec } from "./chartSchema";

const COLORS = ["var(--brand)", "var(--warning)", "var(--accent)", "var(--danger)", "var(--accent-2)", "var(--success)"];

export default memo(function ChartCanvas({ spec }: { spec: CrabChartSpec }) {
  const chart = chartElement(spec);
  return <div className="chart-block"><MeasuredChartContainer height={280}>{({ width, height }) => cloneChart(chart, width, height)}</MeasuredChartContainer></div>;
});

function cloneChart(chart: ReactElement<{ width?: number; height?: number }>, width: number, height: number) {
  return cloneElement(chart, { width, height });
}

function chartElement(spec: CrabChartSpec): ReactElement<{ width?: number; height?: number }> {
  if (spec.type === "bar") return <BarChart data={spec.data}>{axes(spec)}{spec.series.map((item, index) => <Bar key={item.field} dataKey={item.field} name={item.name || item.field} fill={item.color || COLORS[index % COLORS.length]} radius={[4, 4, 0, 0]} />)}</BarChart>;
  if (spec.type === "line") return <LineChart data={spec.data}>{axes(spec)}{spec.series.map((item, index) => <Line key={item.field} type="monotone" dataKey={item.field} name={item.name || item.field} stroke={item.color || COLORS[index % COLORS.length]} strokeWidth={2} dot={false} />)}</LineChart>;
  if (spec.type === "area") return <AreaChart data={spec.data}>{axes(spec)}{spec.series.map((item, index) => <Area key={item.field} type="monotone" dataKey={item.field} name={item.name || item.field} stroke={item.color || COLORS[index % COLORS.length]} fill={item.color || COLORS[index % COLORS.length]} fillOpacity={0.2} strokeWidth={2} />)}</AreaChart>;
  if (spec.type === "scatter") return <ScatterChart>{axes(spec)}{spec.series.map((item, index) => <Scatter key={item.field} data={spec.data} name={item.name || item.field} dataKey={item.field} fill={item.color || COLORS[index % COLORS.length]} />)}</ScatterChart>;
  return <PieChart><Tooltip /><Legend />{spec.series.map((item, seriesIndex) => <Pie key={item.field} data={spec.data} dataKey={item.field} nameKey={spec.x?.field || "name"} name={item.name || item.field} outerRadius={82} cx={seriesIndex ? "68%" : "32%"}>{spec.data.map((_, index) => <Cell key={index} fill={COLORS[index % COLORS.length]} />)}</Pie>)}</PieChart>;
}

function axes(spec: CrabChartSpec) {
  return <><CartesianGrid stroke="var(--border)" strokeDasharray="3 3" vertical={false} /><XAxis dataKey={spec.x?.field} name={spec.x?.label} tick={{ fill: "var(--text-tertiary)", fontSize: 11 }} axisLine={false} tickLine={false} /><YAxis name={spec.y?.label} tick={{ fill: "var(--text-tertiary)", fontSize: 11 }} axisLine={false} tickLine={false} /><Tooltip contentStyle={{ background: "var(--bg-secondary)", border: "1px solid var(--border)", borderRadius: 8, fontSize: 12 }} labelStyle={{ color: "var(--text-secondary)" }} itemStyle={{ color: "var(--text-primary)" }} /><Legend wrapperStyle={{ fontSize: 12, paddingTop: 8 }} /></>;
}
