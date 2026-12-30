import { memo, useCallback, useMemo, useState } from "react";
import { AlertTriangle, ArrowDown, ArrowUp, ArrowUpDown, Check, ClipboardCopy, Download, Loader2, Search } from "lucide-react";
import { buildCsv, buildTsv, formatNumericValue, type PrimitiveCell } from "./csvExport";
import { useStableVisualization } from "./stableVisualization";
import { safeExportName, saveBlob, VisualizationFrame } from "./VisualizationFrame";

export type TableColumnType = "text" | "number" | "percent" | "currency" | "badge" | "progress" | "date";

export interface TableColumn {
  field: string;
  label: string;
  type?: TableColumnType;
  unit?: string;
  decimals?: number;
  align?: "left" | "center" | "right";
}

export interface TableScope {
  kind?: "full" | "subset" | "sample";
  returnedRows?: number;
  totalRows?: number;
  note?: string;
}

export interface CrabTableSpec {
  version: 1;
  title?: string;
  description?: string;
  columns: TableColumn[];
  data: Array<Record<string, string | number | boolean | null>>;
  scope?: TableScope;
  searchable?: boolean;
}

const VALID_COL_TYPES: ReadonlySet<string> = new Set<TableColumnType>([
  "text",
  "number",
  "percent",
  "currency",
  "badge",
  "progress",
  "date",
]);
const MAX_ROWS = 200;
const MAX_COLS = 30;

function isRecord(v: unknown): v is Record<string, unknown> {
  return !!v && typeof v === "object" && !Array.isArray(v);
}

function optText(v: unknown, field: string, required = false, maxLen = 160): string | undefined {
  if (v == null && !required) return undefined;
  if (typeof v !== "string" || !v.trim() || v.length > maxLen) {
    throw new Error(`${field} 必须是长度不超过 ${maxLen} 的文本`);
  }
  return v.trim();
}

export function parseTableSpec(source: string): CrabTableSpec {
  let raw: unknown;
  try {
    raw = JSON.parse(source);
  } catch {
    throw new Error("JSON 格式无效");
  }
  if (!isRecord(raw) || raw.version !== 1) throw new Error("仅支持 version: 1 的数据表");
  if (!Array.isArray(raw.columns) || raw.columns.length === 0 || raw.columns.length > MAX_COLS) {
    throw new Error(`columns 必须包含 1-${MAX_COLS} 列`);
  }
  if (!Array.isArray(raw.data) || raw.data.length > MAX_ROWS) {
    throw new Error(`data 最多支持 ${MAX_ROWS} 行`);
  }

  const columns: TableColumn[] = raw.columns.map((item, idx) => {
    if (typeof item === "string") {
      return { field: item, label: item, type: "text" };
    }
    if (!isRecord(item)) throw new Error(`columns[${idx}] 无效`);
    const field = optText(item.field, `columns[${idx}].field`, true, 80)!;
    const label = optText(item.label, `columns[${idx}].label`, false, 80) || field;
    const typeRaw = item.type == null ? "text" : String(item.type);
    if (!VALID_COL_TYPES.has(typeRaw)) throw new Error(`columns[${idx}].type 不支持`);
    const align =
      item.align == null
        ? undefined
        : item.align === "left" || item.align === "center" || item.align === "right"
          ? item.align
          : (() => {
              throw new Error(`columns[${idx}].align 仅支持 left、center 或 right`);
            })();
    const decimals =
      item.decimals == null
        ? undefined
        : typeof item.decimals === "number" && Number.isInteger(item.decimals) && item.decimals >= 0 && item.decimals <= 6
          ? item.decimals
          : (() => {
              throw new Error(`columns[${idx}].decimals 必须是 0-6 的整数`);
            })();
    return {
      field,
      label,
      type: typeRaw as TableColumnType,
      unit: optText(item.unit, `columns[${idx}].unit`, false, 32),
      decimals,
      align,
    };
  });

  const data = raw.data.map((row, idx) => {
    if (!isRecord(row)) throw new Error(`data[${idx}] 无效`);
    const clean: Record<string, string | number | boolean | null> = {};
    for (const [k, v] of Object.entries(row)) {
      if (k.length > 80) throw new Error(`data[${idx}] 字段名过长`);
      if (v === null || typeof v === "string" || typeof v === "boolean") {
        clean[k] = v;
      } else if (typeof v === "number") {
        if (!Number.isFinite(v)) throw new Error(`data[${idx}] 包含非有限数值`);
        clean[k] = v;
      } else {
        throw new Error(`data[${idx}] 包含无效字段类型`);
      }
    }
    return clean;
  });

  let scope: TableScope | undefined;
  if (isRecord(raw.scope)) {
    const kind = raw.scope.kind;
    if (kind != null && kind !== "full" && kind !== "subset" && kind !== "sample") {
      throw new Error("scope.kind 仅支持 full、subset 或 sample");
    }
    scope = {
      kind: kind as TableScope["kind"],
      returnedRows: typeof raw.scope.returnedRows === "number" ? raw.scope.returnedRows : undefined,
      totalRows: typeof raw.scope.totalRows === "number" ? raw.scope.totalRows : undefined,
      note: optText(raw.scope.note, "scope.note"),
    };
  }

  return {
    version: 1,
    title: optText(raw.title, "title"),
    description: optText(raw.description, "description"),
    columns,
    data,
    scope,
    searchable: typeof raw.searchable === "boolean" ? raw.searchable : undefined,
  };
}

function badgeTone(text: string): "positive" | "negative" | "warning" | "info" | "neutral" {
  const lower = text.toLowerCase();
  if (/^(done|pass|passed|ok|success|completed|healthy|active|yes|true|正常|完成|通过|成功|已上线|健康)$/.test(lower)) {
    return "positive";
  }
  if (/^(fail|failed|error|critical|blocked|rejected|down|no|false|高风险|故障|失败|异常|错误|阻塞|超标)$/.test(lower)) {
    return "negative";
  }
  if (/^(warn|warning|pending|degraded|review|in_progress|partial|中风险|警告|告警|待处理|进行中|部分完成|延迟)$/.test(lower)) {
    return "warning";
  }
  if (/^(info|draft|planned|queued|计划中|排队中|草稿)$/.test(lower)) {
    return "info";
  }
  return "neutral";
}

function formatCellText(value: PrimitiveCell, col: TableColumn): string {
  if (value === null || value === undefined || value === "") return "—";
  if (typeof value === "boolean") return value ? "是" : "否";
  if (typeof value === "number") {
    if (col.type === "percent") {
      return formatNumericValue(value, { unit: "%", decimals: col.decimals ?? 1 });
    }
    if (col.type === "currency") {
      return formatNumericValue(value, { unit: col.unit || "¥", decimals: col.decimals ?? 2 });
    }
    return formatNumericValue(value, { unit: col.unit, decimals: col.decimals });
  }
  return col.unit ? `${value} ${col.unit}` : String(value);
}

function cellAlign(col: TableColumn): "left" | "center" | "right" {
  if (col.align) return col.align;
  if (col.type === "number" || col.type === "currency" || col.type === "percent") return "right";
  if (col.type === "badge") return "center";
  return "left";
}

function renderCell(value: PrimitiveCell, col: TableColumn) {
  if (value === null || value === undefined || value === "") {
    return <span className="crab-table__null">—</span>;
  }
  if (col.type === "badge") {
    const label = String(value);
    return <span className={`crab-table__badge crab-table__badge--${badgeTone(label)}`}>{label}</span>;
  }
  if (col.type === "progress" && typeof value === "number") {
    const pct = Math.max(0, Math.min(100, value));
    return (
      <div className="crab-table__progress">
        <div className="crab-table__progress-track">
          <div className="crab-table__progress-bar" style={{ width: `${pct}%` }} />
        </div>
        <span>{formatNumericValue(value, { unit: col.unit || "%", decimals: col.decimals ?? 0 })}</span>
      </div>
    );
  }
  return formatCellText(value, col);
}

function compareValues(a: PrimitiveCell, b: PrimitiveCell): number {
  if (a == null && b == null) return 0;
  if (a == null) return 1;
  if (b == null) return -1;
  if (typeof a === "number" && typeof b === "number") return a - b;
  return String(a).localeCompare(String(b), undefined, { numeric: true, sensitivity: "base" });
}

export const DataTableBlock = memo(function DataTableBlock({
  source,
  isStreaming = false,
}: {
  source: string;
  isStreaming?: boolean;
}) {
  const parse = useCallback(parseTableSpec, []);
  const { candidate, stable } = useStableVisualization(source, parse);
  const spec = stable?.value;

  const [query, setQuery] = useState("");
  const [sort, setSort] = useState<{ field: string; dir: "asc" | "desc" } | null>(null);
  const [copiedTsv, setCopiedTsv] = useState(false);

  const filteredRows = useMemo(() => {
    if (!spec) return [];
    const q = query.trim().toLowerCase();
    let rows = spec.data;
    if (q) {
      rows = rows.filter((row) =>
        spec.columns.some((col) => {
          const val = row[col.field];
          return val != null && String(val).toLowerCase().includes(q);
        }),
      );
    }
    if (sort) {
      rows = [...rows].sort((a, b) => {
        const cmp = compareValues(a[sort.field], b[sort.field]);
        return sort.dir === "asc" ? cmp : -cmp;
      });
    }
    return rows;
  }, [spec, query, sort]);

  if (!candidate && !isStreaming) {
    return (
      <VisualizationFrame title="数据表" source={source} hideImageExport>
        <div className="visualization-error">
          <AlertTriangle size={17} />
          <span>数据表配置无效，已保留源内容。</span>
        </div>
      </VisualizationFrame>
    );
  }

  if (!spec) {
    return (
      <VisualizationFrame title="数据表" source={source} hideImageExport>
        <div className="visualization-loading">
          <Loader2 size={16} className="animate-spin" />
          正在生成数据表…
        </div>
      </VisualizationFrame>
    );
  }

  const toggleSort = (field: string) => {
    setSort((prev) => {
      if (!prev || prev.field !== field) return { field, dir: "asc" };
      if (prev.dir === "asc") return { field, dir: "desc" };
      return null;
    });
  };

  const headers = spec.columns.map((c) => c.label);
  const exportMatrix = () => filteredRows.map((row) => spec.columns.map((c) => row[c.field]));

  const copyTsv = async () => {
    try {
      await navigator.clipboard?.writeText(buildTsv(headers, exportMatrix()));
      setCopiedTsv(true);
      window.setTimeout(() => setCopiedTsv(false), 1500);
    } catch {
      // ignore
    }
  };

  const downloadCsv = () => {
    const csv = buildCsv(headers, exportMatrix());
    saveBlob(
      new Blob([csv], { type: "text/csv;charset=utf-8" }),
      `${safeExportName(spec.title || "table")}.csv`,
    );
  };

  const showSearch = spec.searchable ?? spec.data.length >= 6;
  const scopeText = (() => {
    if (!spec.scope) return "";
    const parts: string[] = [];
    if (spec.scope.returnedRows != null && spec.scope.totalRows != null) {
      parts.push(`当前展示 ${spec.scope.returnedRows} / 共 ${spec.scope.totalRows} 行`);
    } else if (spec.scope.kind === "sample") {
      parts.push("抽样数据");
    } else if (spec.scope.kind === "subset") {
      parts.push("部分结果");
    }
    if (spec.scope.note) parts.push(spec.scope.note);
    return parts.join(" · ");
  })();

  const extraActions = (
    <>
      <button type="button" onClick={copyTsv} title="复制为表格 (TSV)" aria-label="复制为表格">
        {copiedTsv ? <Check size={13} /> : <ClipboardCopy size={13} />}
      </button>
      <button type="button" onClick={downloadCsv} title="下载 CSV" aria-label="下载 CSV">
        <Download size={13} />
      </button>
    </>
  );

  return (
    <VisualizationFrame
      title={spec.title || "数据表"}
      subtitle={`${filteredRows.length}${filteredRows.length !== spec.data.length ? ` / ${spec.data.length}` : ""} 行 × ${spec.columns.length} 列`}
      source={source}
      extraActions={extraActions}
      hideImageExport
    >
      {spec.description && <p className="visualization-description">{spec.description}</p>}
      {(showSearch || scopeText) && (
        <div className="crab-table__toolbar">
          {showSearch && (
            <label className="crab-table__search">
              <Search size={12} />
              <input
                type="search"
                value={query}
                onChange={(e) => setQuery(e.target.value)}
                placeholder="筛选当前表格…"
                aria-label="筛选当前表格"
              />
            </label>
          )}
          {scopeText && <span className="crab-table__scope">{scopeText}</span>}
        </div>
      )}
      <div className="crab-table__scroll">
        <table className="crab-table">
          <thead>
            <tr>
              {spec.columns.map((col) => {
                const activeSort = sort?.field === col.field ? sort.dir : null;
                return (
                  <th key={col.field} style={{ textAlign: cellAlign(col) }}>
                    <button
                      type="button"
                      className={`crab-table__sort${activeSort ? " is-active" : ""}`}
                      onClick={() => toggleSort(col.field)}
                    >
                      <span>{col.label}</span>
                      {activeSort === "asc" ? (
                        <ArrowUp size={11} />
                      ) : activeSort === "desc" ? (
                        <ArrowDown size={11} />
                      ) : (
                        <ArrowUpDown size={11} className="crab-table__sort-idle" />
                      )}
                    </button>
                  </th>
                );
              })}
            </tr>
          </thead>
          <tbody>
            {filteredRows.length === 0 ? (
              <tr>
                <td colSpan={spec.columns.length} className="crab-table__empty">
                  {query ? "没有匹配的数据行" : "暂无数据"}
                </td>
              </tr>
            ) : (
              filteredRows.map((row, rIdx) => (
                <tr key={rIdx}>
                  {spec.columns.map((col) => (
                    <td
                      key={col.field}
                      style={{ textAlign: cellAlign(col) }}
                      className={
                        col.type === "number" || col.type === "currency" || col.type === "percent"
                          ? "is-numeric"
                          : undefined
                      }
                    >
                      {renderCell(row[col.field], col)}
                    </td>
                  ))}
                </tr>
              ))
            )}
          </tbody>
        </table>
      </div>
    </VisualizationFrame>
  );
});
