import { useEffect, useRef, useState } from "react";
import {
  Bar,
  CartesianGrid,
  ComposedChart,
  Line,
  ResponsiveContainer,
  Tooltip,
  XAxis,
  YAxis,
} from "recharts";
import { Sparkles, ArrowUp, ArrowDown, GripVertical } from "lucide-react";
import { api } from "../api/client";
import type { DailyApp } from "./WorkbenchDaily";
import type { ChartApp, WorkbenchApp } from "./WorkbenchPage";
import {
  type TileWidth,
  WIDTH_OPTIONS,
  widthClass,
} from "./workbenchUtils";
export type Tile = {
  kind: "metric" | "line" | "bar" | "table" | "note" | "timeline";
  title: string;
  series: number;
  width: TileWidth;
  text: string;
};
type Layout = Omit<ChartApp, "id" | "revision">;
const example: Layout = {
  title: "门店销量观察",
  chart: "line",
  demo: true,
  unit: "件",
  items: [
    { label: "华东", values: [120, 132, 128, 145, 150, 158] },
    { label: "华南", values: [98, 105, 110, 108, 116, 121] },
  ],
  tiles: [
    {
      kind: "metric",
      title: "华东 · 当期销量",
      series: 0,
      width: "half",
      text: "",
    },
    {
      kind: "metric",
      title: "华南 · 当期销量",
      series: 1,
      width: "half",
      text: "",
    },
    { kind: "line", title: "华东销量趋势", series: 0, width: "full", text: "" },
    { kind: "bar", title: "华南销量分布", series: 1, width: "half", text: "" },
    {
      kind: "timeline",
      title: "运营时间线",
      series: 0,
      width: "half",
      text: "第 1 期 · 门店开业\n第 3 期 · 华南补货\n第 6 期 · 复盘销量",
    },
    { kind: "table", title: "区域对比", width: "full", series: 0, text: "" },
    {
      kind: "note",
      title: "备注",
      width: "full",
      series: 0,
      text: "示例按期展示，点击指标卡可切换右侧提问对象。",
    },
  ],
};
function errorText(e: unknown) {
  return e instanceof Error ? e.message : "请求未完成，请重试";
}
export function Blocks({
  app,
  select,
  selected,
  edit,
}: {
  app: Layout;
  select?: (i: number) => void;
  selected?: number;
  edit?: (tiles: Tile[]) => void;
}) {
  const tiles = app.tiles ?? [];
  const [dragFrom, setDragFrom] = useState<number | null>(null);
  const [dragOver, setDragOver] = useState<number | null>(null);
  const dragRef = useRef<number | null>(null);
  function move(from: number, to: number) {
    if (from === to || !tiles[from] || !tiles[to]) return;
    const next = tiles.slice();
    next.splice(to, 0, ...next.splice(from, 1));
    edit?.(next);
  }
  function clearDrag() {
    dragRef.current = null;
    setDragFrom(null);
    setDragOver(null);
  }
  return (
    <div className="wb-blocks">
      {tiles.map((t, i) => {
        const entry = app.items[t.series];
        const v = entry?.values ?? [];
        const end = v[v.length - 1];
        const isDragging = dragFrom === i;
        const isDropTarget = dragOver === i && dragFrom !== i;
        return (
          <article
            key={i}
            draggable={!!edit}
            onDragStart={(e) => {
              if (!edit) return;
              dragRef.current = i;
              setDragFrom(i);
              e.dataTransfer.effectAllowed = "move";
              e.dataTransfer.setData("text/plain", String(i));
            }}
            onDragOver={(e) => {
              if (!edit) return;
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
              if (!edit) return;
              e.preventDefault();
              const from = dragRef.current;
              clearDrag();
              if (from !== null && from !== i) move(from, i);
            }}
            onDragEnd={clearDrag}
            className={
              "wb-card wb-block " +
              widthClass(t.width, t.kind) +
              (isDragging ? " is-dragging" : "") +
              (isDropTarget ? " is-drop-target" : "")
            }
          >
            <header>
              <strong className="wb-block-title">
                {edit && <GripVertical size={14} className="wb-grip" />}
                {t.title}
              </strong>
              {edit && (
                <div>
                  <button
                    disabled={!i}
                    aria-label="上移"
                    onClick={() => move(i, i - 1)}
                  >
                    <ArrowUp size={14} />
                  </button>
                  <button
                    disabled={i === tiles.length - 1}
                    aria-label="下移"
                    onClick={() => move(i, i + 1)}
                  >
                    <ArrowDown size={14} />
                  </button>
                  <select
                    className="we-width-select"
                    aria-label={`组件 ${i + 1} 宽度`}
                    value={t.width}
                    onMouseDown={(e) => e.stopPropagation()}
                    onChange={(e) =>
                      edit(
                        tiles.map((tile, k) =>
                          k === i
                            ? { ...tile, width: e.target.value as TileWidth }
                            : tile,
                        ),
                      )
                    }
                  >
                    {WIDTH_OPTIONS.map((opt) => (
                      <option key={opt.value} value={opt.value}>
                        {opt.short}
                      </option>
                    ))}
                  </select>
                </div>
              )}
            </header>
            {t.kind === "metric" && (
              <button
                disabled={!select}
                className="wb-value"
                aria-pressed={selected === t.series}
                onClick={() => select?.(t.series)}
              >
                <b>{end?.toLocaleString()}</b> {app.unit} · {entry.label}
                <small>
                  较首期 {end >= v[0] ? "+" : ""}
                  {Number((end - v[0]).toFixed(4))} {app.unit}
                </small>
              </button>
            )}
            {(t.kind === "line" || t.kind === "bar") && (
              <>
                <small>
                  {entry.label} · {app.unit} / 按期
                </small>
                <ResponsiveContainer width="100%" height={185}>
                  <ComposedChart
                    data={v.map((value, k) => ({ period: k + 1, value }))}
                  >
                    <XAxis dataKey="period" fontSize={11} />
                    <YAxis width={40} fontSize={11} />
                    <CartesianGrid vertical={false} stroke="var(--border)" />
                    <Tooltip />
                    {t.kind === "bar" ? (
                      <Bar
                        dataKey="value"
                        name={entry.label}
                        fill="var(--brand)"
                      />
                    ) : (
                      <Line
                        dataKey="value"
                        name={entry.label}
                        strokeWidth={2}
                        stroke="var(--brand)"
                      />
                    )}
                  </ComposedChart>
                </ResponsiveContainer>
              </>
            )}
            {t.kind === "table" && (
              <table>
                <thead>
                  <tr>
                    <th>对象</th>
                    <th>首期</th>
                    <th>末期</th>
                    <th>变化 ({app.unit})</th>
                  </tr>
                </thead>
                <tbody>
                  {app.items.map((it, k) => {
                    const last = it.values[it.values.length - 1];
                    return (
                      <tr key={k}>
                        <td>{it.label}</td>
                        <td>{it.values[0]}</td>
                        <td>{last}</td>
                        <td>{Number((last - it.values[0]).toFixed(4))}</td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            )}
            {t.kind === "note" && <p>{t.text}</p>}
            {t.kind === "timeline" && (
              <ol>
                {t.text.split("\n").map((s, k) => (
                  <li key={k}>{s}</li>
                ))}
              </ol>
            )}
          </article>
        );
      })}
    </div>
  );
}
type Draft = Layout | Omit<DailyApp, "id" | "revision">;
export function Builder({ saved }: { saved: (id: string) => void }) {
  const [q, setQ] = useState(""),
    [busy, setBusy] = useState(false),
    [error, setError] = useState("");
  const [draft, setDraft] = useState<Draft>();
  async function run(save: boolean) {
    setError("");
    setBusy(true);
    try {
      if (save && draft) {
        const a = await api.post<WorkbenchApp>(
          draft.kind === "daily" ? "/workbench/daily" : "/workbench",
          draft.kind === "daily" ? {} : draft,
        );
        saved(a.id);
        setDraft(undefined);
        setQ("");
      } else {
        const d = await api.post<Draft>("/workbench/draft", {
          question: q.trim(),
        });
        if (d.kind !== "daily" && !d.tiles?.length)
          throw Error("请更新工作台后端");
        setDraft(d);
      }
    } catch (e) {
      setError(errorText(e));
    } finally {
      setBusy(false);
    }
  }
  return (
    <section className="wb-build wb-card">
      <form
        className="wb-question"
        onSubmit={(e) => {
          e.preventDefault();
          void run(false);
        }}
      >
        <input
          aria-label="描述看板"
          maxLength={2000}
          placeholder="例如：创建工作首页，展示我的任务、日程和待办"
          value={q}
          disabled={busy}
          onChange={(e) => {
            setQ(e.target.value);
            setDraft(undefined);
          }}
        />
        <button className="wb-primary" disabled={busy || !q.trim()}>
          <Sparkles size={16} />
          {busy ? "处理中…" : "生成预览"}
        </button>
      </form>
      <div className="wb-tools">
        <small>工作首页使用内置数据 · 其他看板由默认模型生成模拟数据</small>
        <button
          disabled={busy}
          onClick={() => {
            setDraft(example);
            setQ("");
            setError("");
          }}
        >
          试用本地多组件示例 ↗
        </button>
      </div>
      {error && (
        <p role="alert" className="wb-error">
          {error}
        </p>
      )}
      {draft && (
        <>
          <div className="wb-tools">
            <strong>
              预览 · {draft.title}
              {draft.kind === "daily" ? "（内置数据）" : "（模拟）"}
            </strong>
            <button disabled={busy} onClick={() => setDraft(undefined)}>
              取消
            </button>
            <button
              className="wb-primary"
              disabled={busy}
              onClick={() => run(true)}
            >
              保存为页签
            </button>
          </div>
          {draft.kind === "daily" ? (
            <p>
              今日日程 · 未完成任务与逾期统计 · 最近会话待办 · AI
              问答。保存后读取当前账号数据，每 5 分钟刷新。
            </p>
          ) : (
            <Blocks app={draft} />
          )}
        </>
      )}
    </section>
  );
}
type Turn = { question: string; answer: string };
export function DataChat({
  app,
  selected,
  dataRevision,
}: {
  dataRevision?: number;
  app: Exclude<WorkbenchApp, { kind: "records" }>;
  selected: number;
}) {
  const [q, setQ] = useState(""),
    [error, setError] = useState(""),
    [busy, setBusy] = useState(false),
    [turns, setTurns] = useState<Turn[]>([]);
  const list = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (list.current) list.current.scrollTop = list.current.scrollHeight;
  }, [turns, busy]);
  async function ask() {
    const question = q.trim();
    if (!question || busy) return;
    setBusy(true);
    setError("");
    try {
      const r = await api.post<{ answer: string }>(`/workbench/${app.id}/ask`, {
        question,
        selected,
        revision: app.revision,
        dataRevision,
        history: turns
          .slice(-4)
          .map((t) => ({ ...t, answer: t.answer.slice(0, 6000) })),
      });
      if (!r.answer) throw Error("未收到回答，请检查后端版本");
      setTurns((old) => [...old, { question, answer: r.answer }]);
      setQ("");
    } catch (e) {
      setError(errorText(e));
    } finally {
      setBusy(false);
    }
  }
  return (
    <aside className="wb-card wb-dialog">
      <h3>
        <Sparkles size={16} /> 看板问答
      </h3>
      <div className="wb-ref">
        {app.kind === "live" ? (
          `${app.title} · 快照 ${dataRevision}`
        ) : app.kind === "daily" ? (
          `任务 · 日程 · 待办 / 快照 ${dataRevision}`
        ) : (
          <>
            {" "}
            {app.items[selected]?.label} · {app.items[selected]?.values.length}{" "}
            期 · V{app.revision}
            {app.demo ? " · 模拟" : ""}
          </>
        )}
      </div>
      <div ref={list} className="wb-log" aria-live="polite">
        {turns.map((t, i) => (
          <div key={i}>
            <b>{t.question}</b>
            <p>{t.answer}</p>
          </div>
        ))}
        {busy && <p>正在分析…</p>}
      </div>
      {error && (
        <p role="alert" className="wb-error">
          {error}
        </p>
      )}
      <button
        className="wb-starter"
        disabled={busy}
        onClick={() =>
          setQ(
            app.kind === "live"
              ? "概括当前数据的主要特点与需要关注的事项。"
              : app.kind === "daily"
                ? "结合日程和逾期情况，建议今天先做哪三件事？"
                : "选中对象的首末期相差多少？哪一期最高？",
          )
        }
      >
        {app.kind === "live"
          ? "总结当前看板"
          : app.kind === "daily"
            ? "规划今天的优先事项"
            : "比较首末期与峰值"}{" "}
        ↗
      </button>
      <form
        onSubmit={(e) => {
          e.preventDefault();
          void ask();
        }}
      >
        <textarea
          aria-label="看板问题"
          maxLength={2000}
          value={q}
          disabled={busy}
          placeholder="针对当前数据提问…"
          onChange={(e) => setQ(e.target.value)}
        />
        <button className="wb-primary" disabled={!q.trim() || busy}>
          发送至默认模型
        </button>
      </form>
      <small>
        {app.kind
          ? "发送工作快照（含每类最多 12 条明细）及最近 4 轮问答。数据变化后重置对话。"
          : "发送整张已保存看板和最近 4 轮问答。切换对象或版本后重置对话。"}
      </small>
    </aside>
  );
}
