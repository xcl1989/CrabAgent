import SourceProposal, { type Suggestion } from "./WorkbenchProposal";
import Projects, { taskLabel } from "./WorkbenchProjects";
import "./workbench-canvas.css";
import "./workbench-live-v2.css";
import {
  MeasureEditor,
  MeasureTile,
  formatMeasure,
  type Result,
} from "./WorkbenchMeasures";
import { useEffect, useRef, useState } from "react";
import {
  GripVertical,
  Loader2,
  Pencil,
  RefreshCw,
  Plus,
  Sparkles,
  X,
} from "lucide-react";
import { api } from "../api/client";
import { DataChat } from "./WorkbenchBlocks";
import { useSnapshot } from "./WorkbenchDaily";
import {
  formatNextRefresh,
  formatRefreshInterval,
  REFRESH_INTERVALS,
  resolveWidth,
  type TileWidth,
  WIDTH_OPTIONS,
  widthClass,
} from "./workbenchUtils";

export type Catalog = Record<
  string,
  {
    label: string;
    type: string;
    columns: string[];
    online: boolean;
    skill?: string;
    types?: Record<string, string>;
  }
>;
export type Binding = {
  width?: TileWidth | null;
  source: string;
  kind: "bar" | "count" | "table" | "metric" | "trend" | "rank" | "projects";
  op?: "sum" | "avg" | "ratio" | "diff";
  other?: string;
  group?: string;
  where?: string;
  equals?: string;
  start?: string;
  end?: string;
  dateField?: string;
  caption?: string;
  field?: string | null;
};
export type Layout = {
  dailyRefresh?: boolean;
  title: string;
  refreshSeconds: number;
  bindings: Binding[];
};
export type LiveApp = Layout & { id: string; revision: number; kind: "live" };
type Dataset = {
  measures?: Record<string, Result>;
  label: string;
  columns: string[];
  total: number;
  sampleSize: number;
  rows: Record<string, string | number | boolean | null>[];
  groups: Record<string, [string, number][]>;
};
type Snapshot = {
  dataRevision: number;
  updatedAt: string;
  content: Record<string, Dataset>;
  stale?: boolean;
  cached?: boolean;
};
const fields: Record<string, string> = {
  title: "名称",
  due: "截止时间",
  priority: "优先级",
  status: "状态",
  overdue: "逾期",
  start: "开始",
  end: "结束",
  allDay: "全天",
};
const label = (key: string) =>
  Object.hasOwnProperty.call(fields, key) ? fields[key] : key;
const initial: Layout = {
  title: "工作进展",
  refreshSeconds: 300,
  bindings: [
    { source: "tasks", kind: "count" },
    { source: "tasks", kind: "bar", field: "status" },
    { source: "tasks", kind: "table" },
  ],
};
function sanitizeBinding(b: Binding): Binding {
  const clean: Binding = { source: b.source, kind: b.kind, width: b.width };
  if (b.kind === "bar") {
    if (b.field) clean.field = b.field;
    return clean;
  }
  if (b.kind === "count" || b.kind === "table") {
    return clean;
  }
  if (b.field) clean.field = b.field;
  if (b.op) clean.op = b.op;
  if (b.other) clean.other = b.other;
  if (b.group) clean.group = b.group;
  if (b.where) clean.where = b.where;
  if (b.equals) clean.equals = b.equals;
  if (b.dateField) clean.dateField = b.dateField;
  if (b.start) clean.start = b.start;
  if (b.end) clean.end = b.end;
  if (b.caption) clean.caption = b.caption;
  return clean;
}

function sanitizeLayout(layout: Layout): Layout {
  return {
    title: layout.title.trim(),
    refreshSeconds: layout.refreshSeconds,
    dailyRefresh: !!layout.dailyRefresh,
    bindings: layout.bindings.map(sanitizeBinding),
  };
}

function BindingFields({
  b,
  i,
  bindings,
  sources,
  patch,
}: {
  b: Binding;
  i: number;
  bindings: Binding[];
  sources: Catalog;
  patch: (i: number, b: Binding) => void;
}) {
  return (
    <>
      {" "}
      <select
        aria-label={`来源 ${i + 1}`}
        value={b.source}
        onChange={(e) => patch(i, { source: e.target.value, kind: "table" })}
      >
        {!sources[b.source] && <option value={b.source}>未授权</option>}
        {Object.entries(sources).map(([k, v]) => (
          <option key={k} value={k} disabled={!v.online}>
            {v.type === "builtin"
              ? "内置"
              : v.type === "file"
                ? "文件"
                : v.type === "api"
                  ? "外部 API"
                  : v.type === "bash"
                    ? "Bash"
                    : v.skill || "MCP"}{" "}
            / {v.label}
            {!v.online ? " · 不可用" : ""}
          </option>
        ))}
      </select>
      <select
        aria-label={`组件 ${i + 1}`}
        value={b.kind}
        onChange={(e) => {
          const kind = e.target.value as Binding["kind"];
          patch(i, {
            source: b.source,
            kind,
            width: kind === "projects" ? "full" : b.width,
            field: kind === "bar" ? sources[b.source]?.columns[0] : undefined,
          });
        }}
      >
        {b.source === "tasks" && (
          <option
            value="projects"
            disabled={bindings.some((x, j) => j !== i && x.kind === "projects")}
          >
            项目任务管理
          </option>
        )}
        <option value="count">记录总数</option>
        <option value="bar">分组计数</option>
        <option value="table">明细表</option>
        {sources[b.source]?.type !== "builtin" && (
          <>
            <option value="metric">业务指标</option>
            <option value="rank">分组排名</option>
            <option value="trend">月度趋势</option>
          </>
        )}
      </select>
      {b.kind === "bar" && (
        <select
          aria-label={`分组字段 ${i + 1}`}
          value={b.field ?? ""}
          onChange={(e) => patch(i, { ...b, field: e.target.value })}
        >
          {sources[b.source]?.columns.map((k) => (
            <option key={k} value={k}>
              {label(k)}
            </option>
          ))}
        </select>
      )}
      {sources[b.source] && ["metric", "rank", "trend"].includes(b.kind) && (
        <MeasureEditor b={b} s={sources[b.source]} patch={(v) => patch(i, v)} />
      )}
    </>
  );
}

function LiveLayoutForm({
  layout,
  set,
  sources,
  busy,
  error,
  q,
  setQ,
  onPlan,
  onSubmit,
  submitLabel,
  hintText,
  onCancel,
}: {
  layout: Layout;
  set: (next: Layout) => void;
  sources: Catalog;
  busy: boolean;
  error: string;
  q: string;
  setQ: (v: string) => void;
  onPlan: () => void;
  onSubmit: () => void;
  submitLabel: string;
  hintText: string;
  onCancel?: () => void;
}) {
  const bindings = layout.bindings;
  const [expanded, expand] = useState(false);
  const [previous, remember] = useState<Layout | null>(null);
  const [dragFrom, setDragFrom] = useState<number | null>(null);
  const [dragOver, setDragOver] = useState<number | null>(null);
  const dragRef = useRef<number | null>(null);
  const kinds = {
    projects: "项目任务管理",
    count: "记录总数",
    table: "明细表",
    bar: "分组计数",
    metric: "业务指标",
    trend: "月度趋势",
    rank: "分组排名",
  };
  function move(from: number, to: number) {
    if (!bindings[from] || !bindings[to] || from === to) return;
    const next = bindings.slice();
    next.splice(to, 0, ...next.splice(from, 1));
    set({ ...layout, bindings: next });
  }
  function clearDrag() {
    dragRef.current = null;
    setDragFrom(null);
    setDragOver(null);
  }
  function patch(index: number, b: Binding) {
    set({
      ...layout,
      bindings: bindings.map((old, i) => (index === i ? b : old)),
    });
  }
  return (
    <fieldset disabled={busy}>
      {error && (
        <p role="alert" className="wb-error">
          {error}
        </p>
      )}
      {!sources.tasks ? (
        !error && "加载数据源…"
      ) : (
        <>
          <form
            className="wb-question"
            onSubmit={(e) => {
              e.preventDefault();
              remember(layout);
              onPlan();
            }}
          >
            <input
              aria-label="描述真实看板"
              placeholder={
                onCancel
                  ? "描述想调整的内容"
                  : "描述需求，如使用 Bash 监控本机磁盘，或读取订单 API"
              }
              value={q}
              maxLength={2000}
              onChange={(e) => setQ(e.target.value)}
            />
            <button className="wb-primary" disabled={!q.trim()}>
              <Sparkles size={15} />
              AI 配置
            </button>
          </form>
          <small>
            AI
            会收到需求、字段和布局，不发送明细。不要粘贴密钥。创建时若缺少数据源，会先提出取数方案。
          </small>
          <div className="wb-tools">
            <input
              aria-label="看板名称"
              maxLength={80}
              value={layout.title}
              onChange={(e) => set({ ...layout, title: e.target.value })}
            />
            <select
              aria-label="刷新频率"
              value={layout.refreshSeconds}
              onChange={(e) =>
                set({ ...layout, refreshSeconds: Number(e.target.value) })
              }
            >
              {REFRESH_INTERVALS.map(({ value, label: text }) => (
                <option value={value} key={value}>
                  每 {text}
                </option>
              ))}
            </select>
          </div>
          <label className="wb-tools">
            <input
              type="checkbox"
              checked={!!layout.dailyRefresh}
              onChange={(e) =>
                set({ ...layout, dailyRefresh: e.target.checked })
              }
            />
            服务在线时每天 08:00 自动刷新（无需打开页面）
          </label>
          <div className="wb-tab-tools">
            <strong>布局预览</strong>
            <small>拖动卡片排序，点击宽度切换大小</small>
            {previous && (
              <button
                onClick={() => {
                  set(previous);
                  remember(null);
                }}
              >
                恢复 AI 配置前的布局
              </button>
            )}
          </div>
          <div className="wb-blocks wl-preview">
            {bindings.map((b, i) => {
              const resolved = resolveWidth(b.width, b.kind);
              const isDragging = dragFrom === i;
              const isDropTarget = dragOver === i && dragFrom !== i;
              return (
                <div
                  className={
                    `wb-block w-${resolved}` +
                    (isDragging ? " is-dragging" : "") +
                    (isDropTarget ? " is-drop-target" : "")
                  }
                  key={i}
                  draggable={!busy}
                  onDragStart={(e) => {
                    dragRef.current = i;
                    setDragFrom(i);
                    e.dataTransfer.effectAllowed = "move";
                    e.dataTransfer.setData("text/plain", String(i));
                  }}
                  onDragOver={(e) => {
                    e.preventDefault();
                    e.dataTransfer.dropEffect = "move";
                    if (
                      dragRef.current !== null &&
                      dragRef.current !== i &&
                      dragOver !== i
                    ) {
                      setDragOver(i);
                    }
                  }}
                  onDragLeave={(e) => {
                    if (
                      !e.currentTarget.contains(e.relatedTarget as Node) &&
                      dragOver === i
                    ) {
                      setDragOver(null);
                    }
                  }}
                  onDrop={(e) => {
                    e.preventDefault();
                    const from = dragRef.current;
                    clearDrag();
                    if (from !== null && from !== i) move(from, i);
                  }}
                  onDragEnd={clearDrag}
                >
                  <span className="wl-preview-title">
                    <GripVertical size={14} className="wb-grip" />
                    {i + 1} ·{" "}
                    {b.caption || sources[b.source]?.label || b.source} /{" "}
                    {kinds[b.kind]}
                  </span>
                  <select
                    className="we-width-select"
                    disabled={b.kind === "projects"}
                    aria-label={`切换组件 ${i + 1} 宽度`}
                    value={resolved}
                    onClick={(e) => e.stopPropagation()}
                    onMouseDown={(e) => e.stopPropagation()}
                    onChange={(e) =>
                      patch(i, { ...b, width: e.target.value as TileWidth })
                    }
                  >
                    {WIDTH_OPTIONS.map((opt) => (
                      <option key={opt.value} value={opt.value}>
                        {opt.short}
                      </option>
                    ))}
                  </select>
                </div>
              );
            })}
          </div>
          <details
            className="wb-fields"
            open={expanded}
            onToggle={(e) => expand(e.currentTarget.open)}
          >
            <summary>配置数据源与组件 · {bindings.length} 项</summary>
            {bindings.map((b, i) => (
              <div
                className={
                  "wb-tools wl-row" +
                  (dragFrom === i ? " is-dragging" : "") +
                  (dragOver === i && dragFrom !== i ? " is-drop-target" : "")
                }
                key={i}
                draggable={!busy}
                onDragStart={(e) => {
                  dragRef.current = i;
                  setDragFrom(i);
                  e.dataTransfer.effectAllowed = "move";
                  e.dataTransfer.setData("text/plain", String(i));
                }}
                onDragOver={(e) => {
                  e.preventDefault();
                  e.dataTransfer.dropEffect = "move";
                  if (
                    dragRef.current !== null &&
                    dragRef.current !== i &&
                    dragOver !== i
                  ) {
                    setDragOver(i);
                  }
                }}
                onDragLeave={(e) => {
                  if (
                    !e.currentTarget.contains(e.relatedTarget as Node) &&
                    dragOver === i
                  ) {
                    setDragOver(null);
                  }
                }}
                onDrop={(e) => {
                  e.preventDefault();
                  const from = dragRef.current;
                  clearDrag();
                  if (from !== null && from !== i) move(from, i);
                }}
                onDragEnd={clearDrag}
              >
                <b title="拖动排序">⠿ {String(i + 1).padStart(2, "0")}</b>
                <button
                  aria-label="上移组件"
                  disabled={!i}
                  onClick={() => move(i, i - 1)}
                >
                  ↑
                </button>
                <button
                  aria-label="下移组件"
                  disabled={i === bindings.length - 1}
                  onClick={() => move(i, i + 1)}
                >
                  ↓
                </button>
                <select
                  disabled={b.kind === "projects"}
                  aria-label={`组件宽度 ${i + 1}`}
                  value={b.width ?? ""}
                  onChange={(e) =>
                    patch(i, {
                      ...b,
                      width: (e.target.value || null) as Binding["width"],
                    })
                  }
                >
                  <option value="">自动宽度</option>
                  {WIDTH_OPTIONS.map((opt) => (
                    <option key={opt.value} value={opt.value}>
                      {opt.label}
                    </option>
                  ))}
                </select>
                <BindingFields
                  b={b}
                  i={i}
                  bindings={bindings}
                  sources={sources}
                  patch={patch}
                />
                <button
                  aria-label={`移除组件 ${i + 1}`}
                  onClick={() =>
                    set({
                      ...layout,
                      bindings: bindings.filter((_, j) => j !== i),
                    })
                  }
                >
                  <X size={16} />
                </button>
              </div>
            ))}
          </details>
          <div className="wb-tools">
            <button
              disabled={bindings.length >= 16}
              onClick={() => {
                expand(true);
                set({
                  ...layout,
                  bindings: [...bindings, { source: "tasks", kind: "table" }],
                });
              }}
            >
              <Plus size={16} />
              添加组件
            </button>
            <small>{hintText}</small>
            {onCancel && (
              <button type="button" onClick={onCancel}>
                取消
              </button>
            )}
            <button
              className="wb-primary"
              disabled={
                !bindings.length ||
                !layout.title.trim() ||
                bindings.some((b) => !sources[b.source]?.online)
              }
              onClick={onSubmit}
            >
              {busy ? "处理中…" : submitLabel}
            </button>
          </div>
        </>
      )}
    </fieldset>
  );
}

function useSourceRevision() {
  const [epoch, setEpoch] = useState(0);
  useEffect(() => {
    const reload = () => setEpoch((x) => x + 1);
    window.addEventListener("wb-sources", reload);
    return () => window.removeEventListener("wb-sources", reload);
  }, []);
  return epoch;
}
export function LiveBuilder({ saved }: { saved: (id: string) => void }) {
  const [suggestion, propose] = useState<Suggestion>();
  async function useConnection(id: string, s: Catalog[string]) {
    propose(undefined);
    setSources((prev) => ({ ...prev, [id]: s }));
    const fallback: Layout = {
      title: s.label,
      bindings: [{ kind: "table", source: id, width: "full" }],
      refreshSeconds: 300,
    };
    set(fallback);
    working(true);
    fail("");
    try {
      const draft = await api.post<Layout>("/workbench/live/plan", {
        question:
          q.trim().slice(0, 1800) +
          `\n使用刚试读的来源 ${id}，必须保留该来源。`,
        current: fallback,
      });
      if (!draft.bindings.some((b) => b.source === id)) throw Error();
      set(draft);
    } catch {
      fail("连接已保存，已生成明细表，可手动调整布局。");
    } finally {
      working(false);
    }
  }
  const epoch = useSourceRevision();
  const [sources, setSources] = useState<Catalog>({}),
    [layout, set] = useState(initial),
    [q, setQ] = useState(""),
    [busy, working] = useState(false),
    [error, fail] = useState("");
  useEffect(() => {
    const controller = new AbortController();
    fail("");
    setSources({});
    api
      .get<Catalog>("/workbench/sources", undefined, controller.signal)
      .then((data) => {
        if (!controller.signal.aborted) setSources(data);
      })
      .catch(() => {
        if (!controller.signal.aborted) fail("无法载入数据源，请关闭后重试");
      });
    return () => controller.abort();
  }, [epoch]);
  async function run(save: boolean) {
    working(true);
    fail("");
    try {
      if (save) {
        const app = await api.post<LiveApp>(
          "/workbench/live",
          sanitizeLayout(layout),
        );
        saved(app.id);

        set(initial);
        setQ("");
      } else {
        const result = await api.post<Layout | Suggestion>(
          "/workbench/live/plan",
          {
            question: q.trim(),
            discover: true,
            ...(layout !== initial &&
            layout.bindings.length &&
            layout.title.trim()
              ? { current: sanitizeLayout(layout) }
              : {}),
          },
        );
        if ("proposal" in result) propose(result);
        else set(result);
      }
    } catch (e) {
      fail(e instanceof Error ? e.message : "操作失败");
    } finally {
      working(false);
    }
  }
  if (suggestion)
    return (
      <section className="wb-live-editor wb-card">
        <SourceProposal
          suggestion={suggestion}
          done={useConnection}
          cancel={() => propose(undefined)}
        />
      </section>
    );
  return (
    <section className="wb-live-editor wb-card">
      <div className="wb-tab-tools">
        <small>从模板开始</small>
        <button
          disabled={busy}
          onClick={() =>
            set({
              ...initial,
              title: "项目任务中心",
              bindings: [
                { kind: "projects", source: "tasks", width: "full" },
                {
                  kind: "bar",
                  field: "priority",
                  source: "tasks",
                  width: "half",
                },
                {
                  kind: "bar",
                  field: "status",
                  source: "tasks",
                  width: "half",
                },
              ],
            })
          }
        >
          项目管理
        </button>
        <button
          disabled={busy}
          onClick={() => set({ ...initial, title: "未命名看板", bindings: [] })}
        >
          空白看板
        </button>
        <button disabled={busy} onClick={() => set(initial)}>
          任务进展
        </button>
        <button
          disabled={busy}
          onClick={() =>
            set({
              ...initial,
              title: "今日安排",
              bindings: [
                { source: "events", kind: "count" },
                { source: "todos", kind: "count" },
                { source: "events", kind: "table" },
                { source: "tasks", kind: "table" },
              ],
            })
          }
        >
          今日安排
        </button>
      </div>
      <LiveLayoutForm
        layout={layout}
        set={set}
        sources={sources}
        busy={busy}
        error={error}
        q={q}
        setQ={setQ}
        onPlan={() => void run(false)}
        onSubmit={() => void run(true)}
        submitLabel="确认绑定并保存"
        hintText="保存后读取并缓存绑定数据，仅页面可见时轮询。"
      />
    </section>
  );
}
function Tile({
  b,
  d,
  onSelect,
}: {
  b: Binding;
  d: Dataset;
  onSelect?: (value: string) => void;
}) {
  const groups = b.field ? d.groups[b.field] : [];
  return (
    <article
      className={
        "wb-card wb-block " +
        widthClass(b.width, b.kind) +
        (!b.width ? " wv2-auto-" + b.kind : "")
      }
    >
      <header>
        {b.caption ||
          `${d.label} · ${b.kind === "count" ? "记录总数" : b.kind === "table" ? "明细" : "分组统计"}`}
      </header>
      {b.kind === "count" ? (
        <strong className="wl-count">{formatMeasure(d.total)}</strong>
      ) : !d.total ? (
        <p>暂无记录</p>
      ) : b.kind === "table" ? (
        <>
          <div style={{ overflowX: "auto" }}>
            <table>
              <thead>
                <tr>
                  {d.columns.map((c) => (
                    <th key={c}>{label(c)}</th>
                  ))}
                </tr>
              </thead>
              <tbody>
                {d.rows.map((r, i) => (
                  <tr key={i}>
                    {d.columns.map((c) => (
                      <td key={c}>
                        {r[c] === null
                          ? "—"
                          : typeof r[c] === "boolean"
                            ? r[c]
                              ? "是"
                              : "否"
                            : b.source === "tasks"
                              ? taskLabel(c, String(r[c]))
                              : String(r[c])}
                      </td>
                    ))}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          <small>
            显示 {d.rows.length} / {d.total} 条
          </small>
        </>
      ) : (
        <>
          {groups.map(([name, n]) => (
            <div key={name} className="wl-bar">
              {onSelect ? (
                <button
                  type="button"
                  className="wv2-value"
                  onClick={() => onSelect(name)}
                >
                  {b.source === "tasks"
                    ? taskLabel(b.field!, name)
                    : name || "空字符串"}
                </button>
              ) : (
                <span title={name}>
                  {b.source === "tasks"
                    ? taskLabel(b.field!, name)
                    : name || "空字符串"}
                </span>
              )}
              <meter max={groups[0][1]} value={n} />
              <b>{formatMeasure(n)}</b>
            </div>
          ))}
          <details className="wv2-details wc-foot">
            <summary>口径详情</summary>
            <div>
              分组字段：{b.field} · 按 {d.sampleSize} 条记录统计 · 最多展示前 12
              组
            </div>
          </details>
        </>
      )}
    </article>
  );
}
type PageIndex = {
  appId: string;
  revision: number;
  renderer: string;
  componentCount: number;
  pages: { id: string; indices: number[] }[];
};

/** Render the original bindings using their original snapshot measure indices. */
function LiveBindings({
  app,
  snapshot,
  indices,
  refresh,
  onSelect,
}: {
  app: LiveApp;
  snapshot: Snapshot;
  indices: number[];
  refresh: () => void;
  onSelect?: (value: string) => void;
}) {
  if (!indices.length) return <p className="wb-card">此页面暂无组件。</p>;
  return (
    <div className="wb-blocks">
      {indices.map((i) => {
        const b = app.bindings[i];
        if (!b) return null;
        if (b.kind === "projects")
          return (
            <Projects
              key={i}
              id={app.id}
              stamp={snapshot.updatedAt}
              refresh={refresh}
            />
          );
        const dataset = snapshot.content[b.source];
        if (!dataset)
          return (
            <article
              key={i}
              className={
                "wb-card wb-block " +
                widthClass(b.width, b.kind) +
                (!b.width ? " wv2-auto-" + b.kind : "")
              }
            >
              <header>
                {b.caption ||
                  (b.kind === "rank"
                    ? "排名"
                    : b.kind === "trend"
                      ? "趋势"
                      : b.kind === "metric"
                        ? "指标"
                        : "数据")}
              </header>
              <p>该数据源暂无快照，请点击刷新数据。</p>
            </article>
          );
        const result = dataset.measures?.[String(i)];
        if (result)
          return (
            <MeasureTile
              key={i}
              source={dataset.label}
              b={b}
              r={result}
              onSelect={b.kind === "rank" ? onSelect : undefined}
            />
          );
        if (["metric", "rank", "trend"].includes(b.kind))
          return (
            <article
              key={i}
              className={
                "wb-card wb-block " +
                widthClass(b.width, b.kind) +
                (!b.width ? " wv2-auto-" + b.kind : "")
              }
            >
              <header>
                {b.caption ||
                  (b.kind === "rank"
                    ? "排名"
                    : b.kind === "trend"
                      ? "趋势"
                      : b.kind === "metric"
                        ? "指标"
                        : "数据")}
              </header>
              <p>指标暂无数据</p>
            </article>
          );
        return <Tile key={i} b={b} d={dataset} onSelect={onSelect} />;
      })}
    </div>
  );
}

/** Embedded live view. The list endpoint is the existing authorized app lookup. */
export type V2LiveGoal = {
  id: string;
  index: number;
  label: string;
  target: number;
  text?: string;
};

export function V2Live({
  appId,
  revision,
  indices,
  onSelect,
  goals = [],
}: {
  appId: string;
  revision: number;
  indices: number[];
  onSelect?: (value: string) => void;
  goals?: V2LiveGoal[];
}) {
  const [state, setState] = useState<{
    key: string;
    app?: LiveApp;
    error?: string;
  }>({ key: "" });
  const key = JSON.stringify([appId, revision]);
  useEffect(() => {
    const controller = new AbortController();
    setState({ key });
    api
      .get<LiveApp[]>("/workbench", undefined, controller.signal)
      .then((apps) => {
        const app = apps.find((item) => item.id === appId);
        if (!app || app.kind !== "live")
          throw new Error("应用不存在或无权访问。");
        if (app.revision !== revision)
          throw new Error("应用版本已变化，请刷新列表。");
        if (!controller.signal.aborted) setState({ key, app });
      })
      .catch((e: unknown) => {
        if (!controller.signal.aborted)
          setState({
            key,
            error: e instanceof Error ? e.message : "无法读取应用。",
          });
      });
    return () => controller.abort();
  }, [appId, revision, key]);
  if (state.key !== key || (!state.app && !state.error))
    return <p role="status">正在读取应用…</p>;
  if (state.error)
    return (
      <p role="alert" className="wb-error">
        {state.error}
      </p>
    );
  return (
    <V2LiveContent
      key={key}
      app={state.app!}
      indices={indices}
      onSelect={onSelect}
      goals={goals}
    />
  );
}

function V2LiveContent({
  app,
  indices,
  onSelect,
  goals,
}: {
  app: LiveApp;
  indices: number[];
  onSelect?: (value: string) => void;
  goals: V2LiveGoal[];
}) {
  const { snapshot, busy, failed, refresh } = useSnapshot<Snapshot>(app);
  const valid = [
    ...new Set(
      indices.filter(
        (i) => Number.isInteger(i) && i >= 0 && i < app.bindings.length,
      ),
    ),
  ];
  return (
    <section className="wv2-embed" aria-busy={busy}>
      <div className="wv2-actions">
        <span role="status">
          {failed
            ? "刷新失败"
            : busy
              ? "刷新中…"
              : snapshot
                ? "数据已更新"
                : "暂未获取数据"}
          {snapshot?.updatedAt &&
          Number.isFinite(Date.parse(snapshot.updatedAt))
            ? ` · 最近快照 ${new Date(snapshot.updatedAt).toLocaleString("zh-CN", { hour12: false })}`
            : ""}
        </span>
        <button
          className="wb-outline"
          disabled={busy}
          onClick={() => void refresh(true)}
        >
          刷新数据
        </button>
      </div>
      {failed && (
        <p role="alert" className="wb-error">
          读取失败，请检查连接与授权。{snapshot ? "当前显示上次成功快照。" : ""}
        </p>
      )}
      {!snapshot && busy && <p role="status">正在读取数据源，请稍候…</p>}
      {snapshot && (
        <LiveBindings
          app={app}
          snapshot={snapshot}
          indices={valid}
          refresh={() => void refresh(true)}
          onSelect={onSelect}
        />
      )}
      {goals.length > 0 && (
        <div className="v2r-goals">
          {goals.map((goal) => {
            const binding = valid.includes(goal.index)
              ? app.bindings[goal.index]
              : undefined;
            const dataset = binding && snapshot?.content[binding.source];
            const raw =
              binding?.kind === "count"
                ? dataset?.total
                : binding?.kind === "metric"
                  ? dataset?.measures?.[String(goal.index)]?.value
                  : null;
            const value =
              raw === null ||
              raw === undefined ||
              (typeof raw === "string" && !raw.trim())
                ? null
                : Number(raw);
            const percent =
              value !== null &&
              Number.isFinite(value) &&
              Number.isFinite(goal.target) &&
              goal.target > 0
                ? (value / goal.target) * 100
                : null;
            return (
              <article className="v2r-goal" key={goal.id}>
                <div className="v2r-goal-head">
                  <strong>{goal.label}</strong>
                  <span>
                    {percent === null
                      ? "暂无数据"
                      : `${new Intl.NumberFormat(undefined, { maximumFractionDigits: 1 }).format(percent)}%`}
                  </span>
                </div>
                {goal.text && <p>{goal.text}</p>}
                <div
                  className="v2r-progress"
                  role="progressbar"
                  aria-label={goal.label}
                  aria-valuemin={0}
                  aria-valuemax={100}
                  aria-valuenow={
                    percent === null
                      ? undefined
                      : Math.max(0, Math.min(100, percent))
                  }
                >
                  <span
                    style={{
                      width: `${percent === null ? 0 : Math.max(0, Math.min(100, percent))}%`,
                    }}
                  />
                </div>
                <small>
                  {percent === null
                    ? "指标缺失或不支持计算目标进度"
                    : `当前 ${value} / 目标 ${goal.target}`}
                </small>
              </article>
            );
          })}
        </div>
      )}
    </section>
  );
}

export function LivePage({
  app,
  reload,
  onEditing,
  deleting,
}: {
  app: LiveApp;
  reload: () => void;
  onEditing: (editing: boolean) => void;
  deleting?: boolean;
}) {
  const epoch = useSourceRevision();
  const isOverview = (i: number) =>
    ["count", "metric"].includes(app.bindings[i].kind);
  const split =
    app.bindings.some((_, i) => isOverview(i)) &&
    app.bindings.some((_, i) => !isOverview(i));
  const [page, setPage] = useState<"overview" | "analysis">("overview");
  const [pageIndex, setPageIndex] = useState<{
    key: string;
    indices?: number[];
    failed?: boolean;
  }>({ key: "" });
  const indexKey = JSON.stringify([app.id, app.revision]);
  useEffect(() => {
    setPage("overview");
    if (!split) return;
    const controller = new AbortController();
    setPageIndex({ key: indexKey });
    api
      .get<PageIndex>(
        `/workbench/${encodeURIComponent(app.id)}/page-index?revision=${app.revision}`,
        undefined,
        controller.signal,
      )
      .then((result) => {
        const main = result.pages?.find((p) => p.id === "main");
        const indices = main?.indices;
        if (
          result.appId !== app.id ||
          result.revision !== app.revision ||
          result.renderer !== "bindings" ||
          result.componentCount !== app.bindings.length ||
          !Array.isArray(indices) ||
          indices.length !== app.bindings.length ||
          new Set(indices).size !== indices.length ||
          indices.some(
            (i) => !Number.isInteger(i) || i < 0 || i >= app.bindings.length,
          )
        )
          throw new Error("页面索引无效");
        if (!controller.signal.aborted)
          setPageIndex({ key: indexKey, indices });
      })
      .catch(() => {
        if (!controller.signal.aborted)
          setPageIndex({ key: indexKey, failed: true });
      });
    return () => controller.abort();
  }, [split, app.id, app.revision, app.bindings.length, indexKey]);
  const [editing, setEditing] = useState(false);
  const [sources, setSources] = useState<Catalog>({});
  const [draft, setDraft] = useState<Layout>(() => ({
    title: app.title,
    refreshSeconds: app.refreshSeconds,
    dailyRefresh: !!app.dailyRefresh,
    bindings: app.bindings,
  }));
  const [editQ, setEditQ] = useState("");
  const [editBusy, setEditBusy] = useState(false);
  const [editError, setEditError] = useState("");

  useEffect(() => {
    if (!editing) return;
    setDraft({
      title: app.title,
      refreshSeconds: app.refreshSeconds,
      dailyRefresh: !!app.dailyRefresh,
      bindings: app.bindings,
    });
  }, [editing, app.id, app.revision]);
  useEffect(() => {
    if (!editing) return;
    const controller = new AbortController();
    setEditError("");
    setSources({});
    api
      .get<Catalog>("/workbench/sources", undefined, controller.signal)
      .then((data) => {
        if (!controller.signal.aborted) setSources(data);
      })
      .catch(() => {
        if (!controller.signal.aborted)
          setEditError("无法载入数据源，请取消后重试");
      });
    return () => controller.abort();
  }, [editing, app.id, app.revision, epoch]);

  async function saveEdit(planOnly: boolean) {
    setEditBusy(true);
    setEditError("");
    try {
      if (planOnly) {
        apply(
          await api.post<Layout>("/workbench/live/plan", {
            question: editQ.trim(),
            ...(draft.bindings.length && draft.title.trim()
              ? { current: sanitizeLayout(draft) }
              : {}),
          }),
        );
      } else {
        await api.put<LiveApp>(
          `/workbench/${encodeURIComponent(app.id)}/live`,
          {
            ...sanitizeLayout(draft),
            revision: app.revision,
          },
        );
        setEditing(false);
        setEditQ("");
        reload();
      }
    } catch (e) {
      setEditError(e instanceof Error ? e.message : "保存失败");
    } finally {
      setEditBusy(false);
    }
  }

  const [selected, select] = useState(0);
  const [dragFrom, setDragFrom] = useState<number | null>(null);
  const [dragOver, setDragOver] = useState<number | null>(null);
  const dragRef = useRef<number | null>(null);
  const clearDrag = () => {
    dragRef.current = null;
    setDragFrom(null);
    setDragOver(null);
  };
  const [history, remember] = useState<Layout[]>([]);
  const [preview, display] = useState<{
    key: string;
    content: Snapshot["content"];
  }>();
  const [problem, warn] = useState("");
  const [reading, read] = useState(false);
  const [manual, request] = useState<{ key: string } | null>(null);
  useEffect(() => {
    onEditing(editing);
    return () => onEditing(false);
  }, [editing, onEditing]);
  const keyOf = (b: Binding) =>
    JSON.stringify({ ...sanitizeBinding(b), width: undefined });
  const fingerprint = JSON.stringify(draft.bindings.map(keyOf));
  const original = app.bindings.map(keyOf);
  const changed = draft.bindings.some((b) => !original.includes(keyOf(b)));
  const external = draft.bindings.some(
    (b) => b.source.includes(":") && !b.source.startsWith("file:"),
  );
  const { snapshot, busy, failed, refresh } = useSnapshot<Snapshot>(app);
  const fresh = preview?.key === fingerprint ? preview.content : undefined;
  const bindings = draft.bindings;
  const current = bindings[selected];
  const patch = (i: number, b: Binding) =>
    apply(
      { ...draft, bindings: bindings.map((old, j) => (i === j ? b : old)) },
      i,
    );
  function apply(next: Layout, index = selected) {
    remember((h) => [...h.slice(-29), draft]);
    setDraft(next);
    select(Math.max(0, Math.min(index, next.bindings.length - 1)));
    setEditError("");
  }
  function move(i: number, j: number) {
    if (i === j || !bindings[i] || !bindings[j]) return;
    const next = bindings.slice();
    next.splice(j, 0, ...next.splice(i, 1));
    apply({ ...draft, bindings: next }, j);
  }
  function remove(i: number) {
    apply({ ...draft, bindings: bindings.filter((_, j) => j !== i) }, i);
  }
  function begin() {
    remember([]);
    select(0);
    setEditQ("");
    display(undefined);
    request(null);
    setEditing(true);
  }
  const automatic = editing && changed && !external;
  useEffect(() => {
    warn("");
    read(false);
    if (manual && manual.key !== fingerprint) request(null);
    if (!editing || !changed || (!automatic && manual?.key !== fingerprint))
      return;
    const controller = new AbortController();
    const timer = setTimeout(async () => {
      read(true);
      try {
        const result = await api.post<Snapshot["content"]>(
          "/workbench/live/preview",
          {
            title: "预览",
            bindings: JSON.parse(fingerprint).map((v: string) => JSON.parse(v)),
          },
          controller.signal,
        );
        if (!controller.signal.aborted)
          display({ key: fingerprint, content: result });
      } catch (e) {
        if (!controller.signal.aborted)
          warn(e instanceof Error ? e.message : "预览失败");
      } finally {
        if (!controller.signal.aborted) read(false);
      }
    }, 350);
    return () => {
      clearTimeout(timer);
      controller.abort();
    };
  }, [editing, automatic, changed, manual, fingerprint]);
  function renderBinding(b: Binding, i: number) {
    const index = fresh ? i : original.indexOf(keyOf(b));
    const dataset = (fresh ?? snapshot?.content)?.[b.source];
    if (
      b.kind === "projects" &&
      app.bindings.some((v) => v.kind === "projects")
    )
      return (
        <div inert>
          <Projects
            id={app.id}
            stamp={snapshot?.updatedAt ?? ""}
            refresh={() => void refresh(true)}
          />
        </div>
      );
    if (!dataset || index < 0 || b.kind === "projects")
      return (
        <div className="we-empty">
          {sources[b.source]?.label ?? b.source} ·{" "}
          {b.kind === "projects"
            ? "保存后启用项目交互"
            : reading
              ? "正在读取…"
              : external
                ? "点击试读查看数据"
                : "等待有效配置"}
        </div>
      );
    const result = dataset.measures?.[String(index)];
    if (result) return <MeasureTile source={dataset.label} b={b} r={result} />;
    if (["metric", "rank", "trend"].includes(b.kind))
      return <div className="we-empty">指标待配置</div>;
    return <Tile b={b} d={dataset} />;
  }
  if (editing)
    return (
      <fieldset className="we-canvas" disabled={editBusy}>
        <div className="we-toolbar">
          <input
            aria-label="看板名称"
            value={draft.title}
            maxLength={80}
            onChange={(e) => apply({ ...draft, title: e.target.value })}
          />
          <button
            className="wb-outline"
            disabled={!history.length}
            onClick={() => {
              setDraft(history[history.length - 1]);
              remember((h) => h.slice(0, -1));
              select(0);
            }}
          >
            撤销
          </button>
          <button
            className="wb-outline"
            disabled={bindings.length >= 16}
            onClick={() => {
              apply(
                {
                  ...draft,
                  bindings: [...bindings, { source: "tasks", kind: "count" }],
                },
                bindings.length,
              );
              requestAnimationFrame(() =>
                document
                  .querySelector(".we-item.selected")
                  ?.scrollIntoView({ block: "nearest" }),
              );
            }}
          >
            ＋ 添加组件
          </button>
          <button className="wb-outline" onClick={() => setEditing(false)}>
            取消
          </button>
          <button
            className="wb-primary"
            disabled={
              !draft.title.trim() ||
              !bindings.length ||
              bindings.some((b) => !sources[b.source]?.online)
            }
            onClick={() => void saveEdit(false)}
          >
            保存更改
          </button>
        </div>
        {editError && (
          <p role="alert" className="wb-error">
            {editError}
          </p>
        )}
        <div className="wb-split wl-view">
          <div className="wb-blocks we-grid">
            {bindings.map((b, i) => {
              const resolved = resolveWidth(b.width, b.kind);
              const isDragging = dragFrom === i;
              const isDropTarget = dragOver === i && dragFrom !== i;
              return (
                <section
                  key={i}
                  draggable={!editBusy}
                  className={
                    `we-item w-${resolved}` +
                    (selected === i ? " selected" : "") +
                    (isDragging ? " is-dragging" : "") +
                    (isDropTarget ? " is-drop-target" : "")
                  }
                  onClick={() => select(i)}
                  onDragStart={(e) => {
                    dragRef.current = i;
                    setDragFrom(i);
                    select(i);
                    e.dataTransfer.effectAllowed = "move";
                    e.dataTransfer.setData("text/plain", String(i));
                  }}
                  onDragOver={(e) => {
                    e.preventDefault();
                    e.dataTransfer.dropEffect = "move";
                    if (
                      dragRef.current !== null &&
                      dragRef.current !== i &&
                      dragOver !== i
                    ) {
                      setDragOver(i);
                    }
                  }}
                  onDragLeave={(e) => {
                    if (
                      !e.currentTarget.contains(e.relatedTarget as Node) &&
                      dragOver === i
                    ) {
                      setDragOver(null);
                    }
                  }}
                  onDrop={(e) => {
                    e.preventDefault();
                    const from = dragRef.current;
                    clearDrag();
                    if (from !== null && from !== i) move(from, i);
                  }}
                  onDragEnd={clearDrag}
                >
                  <div
                    className="we-controls"
                    onClick={(e) => e.stopPropagation()}
                  >
                    <button
                      type="button"
                      className="we-handle"
                      onClick={() => select(i)}
                      aria-label={`拖动或选择组件 ${i + 1}`}
                      title="按住任意卡片区域即可拖动排序"
                    >
                      <GripVertical size={14} />
                      <span>{i + 1}</span>
                    </button>
                    <button
                      type="button"
                      disabled={!i}
                      aria-label={`上移组件 ${i + 1}`}
                      onClick={() => move(i, i - 1)}
                    >
                      ↑
                    </button>
                    <button
                      type="button"
                      disabled={i === bindings.length - 1}
                      aria-label={`下移组件 ${i + 1}`}
                      onClick={() => move(i, i + 1)}
                    >
                      ↓
                    </button>
                    {b.kind !== "projects" && (
                      <select
                        className="we-width-select"
                        aria-label={`切换组件 ${i + 1} 宽度`}
                        value={resolved}
                        onMouseDown={(e) => e.stopPropagation()}
                        onChange={(e) =>
                          patch(i, {
                            ...b,
                            width: e.target.value as TileWidth,
                          })
                        }
                      >
                        {WIDTH_OPTIONS.map((opt) => (
                          <option key={opt.value} value={opt.value}>
                            {opt.short}
                          </option>
                        ))}
                      </select>
                    )}
                    <button
                      type="button"
                      aria-label={`移除组件 ${i + 1}`}
                      onClick={() => remove(i)}
                    >
                      <X size={15} />
                    </button>
                  </div>
                  {renderBinding(b, i)}
                </section>
              );
            })}
            {!bindings.length && (
              <p className="w-full">点击「添加组件」开始布置看板。</p>
            )}
          </div>
          <aside className="wb-card we-props">
            <strong>组件属性 {current ? `· ${selected + 1}` : ""}</strong>
            {current && (
              <>
                <div className="we-width-field">
                  <small>卡片宽度（12 列栅格）</small>
                  <div
                    className="we-width-pills"
                    role="group"
                    aria-label="卡片宽度"
                  >
                    {WIDTH_OPTIONS.map((opt) => {
                      const activeWidth = resolveWidth(
                        current.width,
                        current.kind,
                      );
                      return (
                        <button
                          key={opt.value}
                          type="button"
                          disabled={
                            current.kind === "projects" && opt.value !== "full"
                          }
                          aria-pressed={activeWidth === opt.value}
                          onClick={() =>
                            patch(selected, { ...current, width: opt.value })
                          }
                        >
                          {opt.short}
                        </button>
                      );
                    })}
                  </div>
                </div>
                <BindingFields
                  i={selected}
                  b={current}
                  bindings={bindings}
                  sources={sources}
                  patch={patch}
                />
              </>
            )}
            {external && changed && (
              <button
                className="wb-outline"
                disabled={reading}
                onClick={() => {
                  warn("");
                  request({ key: fingerprint });
                }}
              >
                试读外部数据
              </button>
            )}
            {problem && <small role="alert">{problem}</small>}
            <hr />
            <strong>看板设置</strong>
            <select
              aria-label="刷新频率"
              value={draft.refreshSeconds}
              onChange={(e) =>
                apply({ ...draft, refreshSeconds: Number(e.target.value) })
              }
            >
              {REFRESH_INTERVALS.map(({ value, label: text }) => (
                <option key={value} value={value}>
                  每 {text}自动刷新
                </option>
              ))}
            </select>
            <label>
              <input
                type="checkbox"
                checked={!!draft.dailyRefresh}
                onChange={(e) =>
                  apply({ ...draft, dailyRefresh: e.target.checked })
                }
              />{" "}
              每日 08:00 后台刷新
            </label>
            <hr />
            <strong>AI 调整布局</strong>
            <textarea
              placeholder="例如：把任务统计移到第一行"
              value={editQ}
              maxLength={2000}
              onChange={(e) => setEditQ(e.target.value)}
            />
            <small>仅发送需求、配置和字段信息，不包含数据明细。</small>
            <button
              className="wb-outline"
              disabled={!editQ.trim()}
              onClick={() => void saveEdit(true)}
            >
              应用到草稿
            </button>
          </aside>
        </div>
      </fieldset>
    );
  const nextLabel = formatNextRefresh(snapshot?.updatedAt, app.refreshSeconds);
  return (
    <section className="wd" aria-busy={busy}>
      <header>
        <div>
          <h2>{app.title}</h2>
          <small>
            {new Set(app.bindings.map((b) => b.source)).size} 个数据源 · 每{" "}
            {formatRefreshInterval(app.refreshSeconds)}自动刷新
            {app.dailyRefresh ? " · 每日 08:00 后台刷新" : ""}
            {snapshot &&
              ` · 更新于 ${new Date(snapshot.updatedAt).toLocaleTimeString()}`}
            {nextLabel ? ` · 下次自动刷新 ${nextLabel}` : ""}
          </small>
        </div>
        <div className="wd-actions">
          <button
            className="wb-outline"
            disabled={busy || deleting || editBusy}
            onClick={begin}
          >
            <Pencil size={15} />
            编辑看板
          </button>
          <button
            className="wb-outline"
            disabled={busy || deleting}
            onClick={() => void refresh(true)}
          >
            <RefreshCw size={15} className={busy ? "wb-spin" : ""} />
            {busy ? "刷新中…" : "刷新数据"}
          </button>
        </div>
      </header>
      {busy && snapshot && <div className="wb-progress-bar" aria-hidden />}
      {failed && (
        <p role="alert" className="wb-error">
          读取失败，请检查连接与授权。{snapshot ? "当前显示上次成功快照。" : ""}
        </p>
      )}
      {!snapshot && busy && (
        <div className="wb-loading-wrap" role="status">
          <div className="wb-loading-banner">
            <Loader2 size={16} className="wb-spin" />
            <span>正在读取数据源，请稍候…</span>
          </div>
          <div className="wb-split wl-view">
            <div className="wb-blocks">
              {app.bindings.map((b, i) => (
                <div
                  key={i}
                  className={
                    "wb-card wb-skel-card " + widthClass(b.width, b.kind)
                  }
                >
                  <div className="wb-skel wb-skel-line short" />
                  <div
                    className={
                      b.kind === "count" || b.kind === "metric"
                        ? "wb-skel wb-skel-num"
                        : "wb-skel wb-skel-block"
                    }
                  />
                </div>
              ))}
            </div>
            <div className="wb-card wb-skel-card">
              <div className="wb-skel wb-skel-line short" />
              <div className="wb-skel wb-skel-block" />
            </div>
          </div>
        </div>
      )}
      {split && pageIndex.key === indexKey && pageIndex.failed && (
        <p role="alert" className="wb-error">
          暂时无法分页，已展示全部组件。
        </p>
      )}
      {split && pageIndex.key === indexKey && pageIndex.indices && (
        <nav className="wv2-tabs" aria-label="工作台页面">
          <button
            type="button"
            aria-current={page === "overview" ? "page" : undefined}
            onClick={() => setPage("overview")}
          >
            总览
          </button>
          <button
            type="button"
            aria-current={page === "analysis" ? "page" : undefined}
            onClick={() => setPage("analysis")}
          >
            分析
          </button>
        </nav>
      )}
      {snapshot && (
        <div className="wb-split wl-view">
          <LiveBindings
            app={app}
            snapshot={snapshot}
            refresh={() => void refresh(true)}
            indices={
              split && pageIndex.key === indexKey && pageIndex.indices
                ? pageIndex.indices.filter(
                    (i) => isOverview(i) === (page === "overview"),
                  )
                : app.bindings.map((_, i) => i)
            }
          />
          <div>
            {app.bindings.some((b) => b.kind === "projects") && (
              <p
                style={{
                  fontSize: 12,
                  marginBottom: 10,
                  color: "var(--text-secondary)",
                }}
              >
                项目筛选仅影响项目任务区。下方图表和问答使用全部未完成任务的快照，不包含项目详情。
              </p>
            )}
            <DataChat
              app={app}
              key={`${app.revision}-${snapshot.dataRevision}`}
              selected={0}
              dataRevision={snapshot.dataRevision}
            />
          </div>
        </div>
      )}
    </section>
  );
}
