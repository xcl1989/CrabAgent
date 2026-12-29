import {
  LineChart,
  Line,
  Tooltip,
  ResponsiveContainer,
  XAxis,
  YAxis,
} from "recharts";
import type { Binding, Catalog } from "./WorkbenchLive";
import { widthClass } from "./workbenchUtils";

export type Result = {
  value: string | null;
  points: [string, string | null][];
  matched: number;
  skipped: number;
};

const ops = { sum: "合计", avg: "平均", diff: "合计差额", ratio: "合计比率" };

export function MeasureEditor({
  b,
  s,
  patch,
}: {
  b: Binding;
  s: Catalog[string];
  patch: (next: Binding) => void;
}) {
  const nums = s.columns.filter((c) => !s.types || s.types[c] === "number"),
    dates = s.columns.filter((c) => !s.types || s.types[c] === "date");
  const select = (
    key: "field" | "other" | "group" | "dateField" | "where",
    name: string,
    cols: string[],
  ) => (
    <select
      aria-label={name}
      value={b[key] || ""}
      onChange={(e) =>
        patch({
          ...b,
          [key]: e.target.value || undefined,
          ...(key === "where"
            ? { equals: undefined }
            : key === "dateField"
              ? { start: undefined, end: undefined }
              : {}),
        })
      }
    >
      <option value="">{name}</option>
      {cols.map((c) => (
        <option key={c}>{c}</option>
      ))}
    </select>
  );
  return (
    <div className="wc-measure">
      <input
        aria-label="指标标题"
        placeholder="指标标题（可选）"
        value={b.caption || ""}
        maxLength={64}
        onChange={(e) => patch({ ...b, caption: e.target.value || undefined })}
      />
      <select
        aria-label="计算方式"
        value={b.op || "sum"}
        onChange={(e) =>
          patch({ ...b, op: e.target.value as Binding["op"], other: undefined })
        }
      >
        {Object.entries(ops).map(([k, v]) => (
          <option key={k} value={k}>
            {v}
          </option>
        ))}
      </select>
      {select("field", "数值字段", nums)}
      {(b.op === "diff" || b.op === "ratio") && (
        <>
          {b.op === "diff" ? "减" : "除以"}
          {select("other", "第二数值列", nums)}
        </>
      )}
      {b.kind === "rank" && select("group", "排名分组", s.columns)}
      {select("where", "不限条件", s.columns)}
      {b.where && (
        <input
          placeholder="精确匹配值"
          value={b.equals || ""}
          onChange={(e) => patch({ ...b, equals: e.target.value || undefined })}
        />
      )}
      {!!dates.length &&
        select(
          "dateField",
          b.kind === "trend" ? "趋势日期" : "不限日期",
          dates,
        )}
      {b.dateField && (
        <>
          <input
            type="date"
            aria-label="开始日期"
            value={b.start || ""}
            onChange={(e) =>
              patch({ ...b, start: e.target.value || undefined })
            }
          />
          至
          <input
            type="date"
            aria-label="结束日期"
            value={b.end || ""}
            onChange={(e) => patch({ ...b, end: e.target.value || undefined })}
          />
        </>
      )}
    </div>
  );
}

/** Format only numeric values; never infer whether an increase is desirable. */
export function formatMeasure(
  v: string | number | null,
  percent = false,
): string {
  if (v === null || v === undefined || String(v).trim() === "") return "—";
  const n = Number(v);
  if (!Number.isFinite(n)) return String(v);
  return (
    new Intl.NumberFormat("zh-CN", {
      maximumFractionDigits: percent ? 2 : 3,
    }).format(n) + (percent ? "%" : "")
  );
}

export function MeasureTile({
  b,
  r,
  source,
  onSelect,
}: {
  b: Binding;
  r: Result;
  source: string;
  onSelect?: (value: string) => void;
}) {
  const fmt = (v: string | number | null) =>
    formatMeasure(v, b.op === "ratio" || /同比|%|％/.test(b.caption || ""));
  const title =
    b.caption ||
    (b.kind === "rank" ? "排名" : b.kind === "trend" ? "趋势" : "指标");
  const formula = `${ops[b.op || "sum"]} · ${b.field || "未指定字段"}${b.other ? (b.op === "ratio" ? " ÷ " : " − ") + b.other : ""}`;
  return (
    <article
      className={
        "wb-card wb-block " +
        widthClass(b.width, b.kind) +
        (!b.width ? " wv2-auto-" + b.kind : "")
      }
    >
      <header>{title}</header>
      {b.kind === "metric" ? (
        <strong className="wc-value">{fmt(r.value)}</strong>
      ) : !r.points.length ? (
        <p>无可用数据</p>
      ) : b.kind === "rank" ? (
        r.points.map(([k, v], i) =>
          onSelect ? (
            <button
              type="button"
              className="wc-rank wv2-rank"
              key={k}
              onClick={() => onSelect(k)}
            >
              <small>{i + 1}</small>
              <span>{k}</span>
              <b>{fmt(v)}</b>
            </button>
          ) : (
            <div className="wc-rank" key={k}>
              <small>{i + 1}</small>
              <span>{k}</span>
              <b>{fmt(v)}</b>
            </div>
          ),
        )
      ) : (
        <ResponsiveContainer width="100%" height={210}>
          <LineChart
            data={r.points.map(([month, v]) => ({
              month,
              value: v === null ? null : Number(v),
            }))}
          >
            <XAxis dataKey="month" fontSize={11} />
            <YAxis width={78} fontSize={10} tickFormatter={(v) => fmt(v)} />
            <Tooltip
              formatter={(v) => [
                fmt(typeof v === "number" || typeof v === "string" ? v : null),
                title,
              ]}
            />
            <Line
              type="linear"
              dataKey="value"
              stroke="var(--brand)"
              strokeWidth={2}
              isAnimationActive={false}
            />
          </LineChart>
        </ResponsiveContainer>
      )}
      <details className="wc-foot wv2-details">
        <summary>口径详情</summary>
        <div>
          {source} · {formula}
          {b.kind === "rank" && ` · 按${b.group || "未指定字段"}排名`}
          {b.where && ` · ${b.where}=${b.equals}`}
          {b.dateField &&
            ` · ${b.dateField} ${b.start || "起始"} 至 ${b.end || "最新"}`}
          {` · 匹配 ${r.matched} 行`}
          {r.skipped ? ` · 无效日期 ${r.skipped} 行` : ""}
          {b.kind === "rank"
            ? " · 前 12 组"
            : b.kind === "trend"
              ? " · 最近 36 个有记录月份"
              : ""}
        </div>
      </details>
    </article>
  );
}
