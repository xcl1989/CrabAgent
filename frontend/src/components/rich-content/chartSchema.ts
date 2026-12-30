export type ChartType =
  | "bar"
  | "line"
  | "area"
  | "pie"
  | "scatter"
  | "composed"
  | "radar"
  | "funnel"
  | "treemap";

export interface ChartSeries {
  field: string;
  name?: string;
  color?: string;
  unit?: string;
  decimals?: number;
  type?: "bar" | "line" | "area";
  yAxis?: "left" | "right";
  stackId?: string;
}

export interface ChartReferenceLine {
  value: number;
  label?: string;
  color?: string;
  yAxis?: "left" | "right";
}

export interface CrabChartSpec {
  version: 1;
  type: ChartType;
  title?: string;
  description?: string;
  layout?: "vertical" | "horizontal";
  stacked?: boolean;
  donut?: boolean;
  x?: { field: string; label?: string; type?: "category" | "number" };
  y?: { label?: string; rightLabel?: string; unit?: string; rightUnit?: string; decimals?: number };
  series: ChartSeries[];
  referenceLines?: ChartReferenceLine[];
  data: Array<Record<string, string | number | null>>;
  emptyMessage?: string;
}

export type KpiTrend = "up" | "down" | "neutral";
export type KpiSentiment = "positive" | "negative" | "neutral";

export interface CrabKpiItem {
  title: string;
  value: string | number;
  unit?: string;
  change?: string;
  trend?: KpiTrend;
  sentiment?: KpiSentiment;
  period?: string;
  baseline?: string;
  description?: string;
  sparkline?: number[];
}

export interface CrabKpiSpec {
  version: 1;
  title: string;
  value?: string | number;
  unit?: string;
  change?: string;
  trend?: KpiTrend;
  sentiment?: KpiSentiment;
  period?: string;
  baseline?: string;
  description?: string;
  sparkline?: number[];
  items: CrabKpiItem[];
}

const VALID_CHART_TYPES: ReadonlySet<string> = new Set<ChartType>([
  "bar",
  "line",
  "area",
  "pie",
  "scatter",
  "composed",
  "radar",
  "funnel",
  "treemap",
]);

const OPTIONAL_X_TYPES: ReadonlySet<string> = new Set<ChartType>(["pie", "funnel", "treemap"]);
const MAX_DATA_ROWS = 200;
const MAX_SERIES = 20;
const MAX_KPI_ITEMS = 12;
const MAX_SPARKLINE_POINTS = 60;
const MAX_REF_LINES = 8;
const SAFE_COLOR = /^(#[0-9a-f]{3,8}|rgb\([\d\s,.%]+\)|hsl\([\d\s,.%]+\))$/i;

function isRecord(value: unknown): value is Record<string, unknown> {
  return !!value && typeof value === "object" && !Array.isArray(value);
}

function parseJson(source: string): unknown {
  try {
    return JSON.parse(source);
  } catch {
    throw new Error("JSON 格式无效");
  }
}

function text(value: unknown, field: string, required = false, maxLen = 160): string | undefined {
  if (value == null && !required) return undefined;
  if (typeof value !== "string" || !value.trim() || value.length > maxLen) {
    throw new Error(`${field} 必须是长度不超过 ${maxLen} 的文本`);
  }
  return value.trim();
}

function optionalDecimals(value: unknown, field: string): number | undefined {
  if (value == null) return undefined;
  if (typeof value !== "number" || !Number.isInteger(value) || value < 0 || value > 6) {
    throw new Error(`${field} 必须是 0-6 的整数`);
  }
  return value;
}

function optionalColor(value: unknown, field: string): string | undefined {
  const color = text(value, field);
  if (color && !SAFE_COLOR.test(color)) throw new Error("颜色仅支持 #hex、rgb() 或 hsl()");
  return color;
}

export function parseChartSpec(source: string): CrabChartSpec {
  const raw = parseJson(source);
  if (!isRecord(raw) || raw.version !== 1) throw new Error("仅支持 version: 1 的图表");
  const chartType = String(raw.type);
  if (!VALID_CHART_TYPES.has(chartType)) {
    throw new Error("不支持的图表类型");
  }
  if (!Array.isArray(raw.series) || raw.series.length === 0 || raw.series.length > MAX_SERIES) {
    throw new Error(`series 必须包含 1-${MAX_SERIES} 个系列`);
  }
  if (!Array.isArray(raw.data) || raw.data.length > MAX_DATA_ROWS) {
    throw new Error(`data 必须包含 0-${MAX_DATA_ROWS} 行数据`);
  }
  const emptyMessage = text(raw.emptyMessage, "emptyMessage");
  if (raw.data.length === 0 && !emptyMessage) {
    throw new Error(`data 必须包含 1-${MAX_DATA_ROWS} 行数据`);
  }

  const rawSeries = raw.series.map((item, index) => {
    // Accept the initial concise format ("series": ["revenue"]) so that
    // messages already saved in history remain renderable after schema upgrades.
    if (typeof item === "string") return { field: item, name: item };
    if (!isRecord(item)) throw new Error(`series[${index}] 无效`);
    return item;
  });

  const x = raw.x;
  const seriesFields = rawSeries
    .map((item) => item.field)
    .filter((field): field is string => typeof field === "string");
  const explicitXField = isRecord(x) ? text(x.field, "x.field") : text(raw.xField, "xField");

  // Infer category (or numeric for scatter) column from data when x.field is omitted.
  const inferredXField = (() => {
    if (explicitXField) return undefined;
    const entries = raw.data.flatMap((row) => (isRecord(row) ? Object.entries(row) : []));
    if (chartType === "scatter") {
      return entries.find(([key, value]) => !seriesFields.includes(key) && typeof value === "number")?.[0];
    }
    return entries.find(([key, value]) => !seriesFields.includes(key) && typeof value === "string")?.[0];
  })();

  const xField = explicitXField || inferredXField;
  if (!OPTIONAL_X_TYPES.has(chartType) && !xField) {
    throw new Error("除饼图/漏斗图/树图外必须提供 x.field，或在数据中包含分类字段");
  }

  const layout =
    raw.layout == null
      ? undefined
      : raw.layout === "horizontal" || raw.layout === "vertical"
        ? raw.layout
        : (() => {
            throw new Error("layout 仅支持 vertical 或 horizontal");
          })();

  const stacked = raw.stacked == null ? undefined : Boolean(raw.stacked);
  const donut = raw.donut == null ? undefined : Boolean(raw.donut);

  const xType =
    isRecord(x) && x.type != null
      ? x.type === "category" || x.type === "number"
        ? x.type
        : (() => {
            throw new Error("x.type 仅支持 category 或 number");
          })()
      : undefined;

  let referenceLines: ChartReferenceLine[] | undefined;
  if (raw.referenceLines != null) {
    if (!Array.isArray(raw.referenceLines) || raw.referenceLines.length > MAX_REF_LINES) {
      throw new Error(`referenceLines 最多支持 ${MAX_REF_LINES} 条参考线`);
    }
    referenceLines = raw.referenceLines.map((item, idx) => {
      if (!isRecord(item) || typeof item.value !== "number" || !Number.isFinite(item.value)) {
        throw new Error(`referenceLines[${idx}].value 必须是有限数字`);
      }
      const yAxis =
        item.yAxis == null
          ? undefined
          : item.yAxis === "left" || item.yAxis === "right"
            ? item.yAxis
            : (() => {
                throw new Error(`referenceLines[${idx}].yAxis 仅支持 left 或 right`);
              })();
      return {
        value: item.value,
        label: text(item.label, `referenceLines[${idx}].label`),
        color: optionalColor(item.color, `referenceLines[${idx}].color`),
        yAxis,
      };
    });
  }

  const yObj = isRecord(raw.y) ? raw.y : undefined;

  return {
    version: 1,
    type: chartType as ChartType,
    title: text(raw.title, "title"),
    description: text(raw.description, "description"),
    layout,
    stacked,
    donut,
    emptyMessage,
    x: xField
      ? {
          field: xField,
          label: isRecord(x) ? text(x.label, "x.label") : undefined,
          type: xType,
        }
      : undefined,
    y: yObj
      ? {
          label: text(yObj.label, "y.label"),
          rightLabel: text(yObj.rightLabel, "y.rightLabel"),
          unit: text(yObj.unit, "y.unit", false, 32),
          rightUnit: text(yObj.rightUnit, "y.rightUnit", false, 32),
          decimals: optionalDecimals(yObj.decimals, "y.decimals"),
        }
      : undefined,
    series: rawSeries.map((item, index) => {
      const seriesType =
        item.type == null
          ? undefined
          : item.type === "bar" || item.type === "line" || item.type === "area"
            ? item.type
            : (() => {
                throw new Error(`series[${index}].type 仅支持 bar、line 或 area`);
              })();
      const yAxis =
        item.yAxis == null
          ? undefined
          : item.yAxis === "left" || item.yAxis === "right"
            ? item.yAxis
            : (() => {
                throw new Error(`series[${index}].yAxis 仅支持 left 或 right`);
              })();
      return {
        field: text(item.field, `series[${index}].field`, true)!,
        name: text(item.name, `series[${index}].name`),
        color: optionalColor(item.color, `series[${index}].color`),
        unit: text(item.unit, `series[${index}].unit`, false, 32),
        decimals: optionalDecimals(item.decimals, `series[${index}].decimals`),
        type: seriesType,
        yAxis,
        stackId: text(item.stackId, `series[${index}].stackId`, false, 40),
      };
    }),
    referenceLines,
    data: raw.data.map((row, index) => {
      if (!isRecord(row)) throw new Error(`data[${index}] 无效`);
      const clean: Record<string, string | number | null> = {};
      for (const [key, value] of Object.entries(row)) {
        if (key.length > 80) throw new Error(`data[${index}] 包含无效字段`);
        if (value === null || typeof value === "string") {
          clean[key] = value;
        } else if (typeof value === "number") {
          if (!Number.isFinite(value)) throw new Error(`data[${index}] 包含非有限数值`);
          clean[key] = value;
        } else {
          throw new Error(`data[${index}] 包含无效字段`);
        }
      }
      return clean;
    }),
  };
}

function parseKpiItem(raw: Record<string, unknown>, prefix = ""): CrabKpiItem {
  const key = (name: string) => (prefix ? `${prefix}.${name}` : name);
  if (typeof raw.value !== "string" && (typeof raw.value !== "number" || !Number.isFinite(raw.value))) {
    throw new Error(`${key("value")} 必须是文本或有限数字`);
  }
  const trend = raw.trend;
  if (trend != null && trend !== "up" && trend !== "down" && trend !== "neutral") {
    throw new Error(`${key("trend")} 必须是 up、down 或 neutral`);
  }
  const sentiment = raw.sentiment;
  if (sentiment != null && sentiment !== "positive" && sentiment !== "negative" && sentiment !== "neutral") {
    throw new Error(`${key("sentiment")} 必须是 positive、negative 或 neutral`);
  }
  let sparkline: number[] | undefined;
  if (raw.sparkline != null) {
    if (
      !Array.isArray(raw.sparkline) ||
      raw.sparkline.length < 2 ||
      raw.sparkline.length > MAX_SPARKLINE_POINTS ||
      raw.sparkline.some((n) => typeof n !== "number" || !Number.isFinite(n))
    ) {
      throw new Error(`${key("sparkline")} 必须是包含 2-${MAX_SPARKLINE_POINTS} 个数字的数组`);
    }
    sparkline = raw.sparkline as number[];
  }
  return {
    title: text(raw.title, key("title"), true)!,
    value: raw.value,
    unit: text(raw.unit, key("unit"), false, 32),
    change: text(raw.change, key("change")),
    trend: (trend as KpiTrend | undefined) || undefined,
    sentiment: (sentiment as KpiSentiment | undefined) || undefined,
    period: text(raw.period, key("period"), false, 60),
    baseline: text(raw.baseline, key("baseline"), false, 60),
    description: text(raw.description, key("description")),
    sparkline,
  };
}

export function parseKpiSpec(source: string): CrabKpiSpec {
  const raw = parseJson(source);
  if (!isRecord(raw) || raw.version !== 1) throw new Error("仅支持 version: 1 的指标卡");

  if (Array.isArray(raw.items)) {
    if (raw.items.length === 0 || raw.items.length > MAX_KPI_ITEMS) {
      throw new Error(`items 必须包含 1-${MAX_KPI_ITEMS} 个指标`);
    }
    const items = raw.items.map((item, idx) => {
      if (!isRecord(item)) throw new Error(`items[${idx}] 无效`);
      return parseKpiItem(item, `items[${idx}]`);
    });
    const title = text(raw.title, "title") || "核心指标";
    return { version: 1, title, description: text(raw.description, "description"), items };
  }

  const single = parseKpiItem(raw);
  return {
    version: 1,
    ...single,
    items: [single],
  };
}
