import { useEffect, useState } from "react";
import { Plus, Folder, ChevronRight } from "lucide-react";
import { api } from "../api/client";
import Panel from "./WorkbenchPanel";
import "./workbench-projects.css";

const states: Record<string, string> = {
  pending: "待处理",
  in_progress: "进行中",
  waiting_user: "待确认",
  done: "已完成",
  partial: "部分完成",
  failed: "失败",
  cancelled: "已取消",
};
const priorities: Record<string, string> = {
  high: "高",
  medium: "中",
  low: "低",
};
const metrics: Record<string, string> = {
  all: "全部任务",
  open: "未完成",
  overdue: "已逾期",
  done: "已完成",
};
export function taskLabel(field: string, value: string) {
  const dict =
    field === "priority"
      ? priorities
      : field === "status"
        ? states
        : field === "overdue"
          ? { True: "已逾期", False: "未逾期" }
          : null;
  return dict && Object.prototype.hasOwnProperty.call(dict, value)
    ? (dict as Record<string, string>)[value]
    : value;
}
type Row = {
  id: number;
  title: string;
  project: string;
  assignee: string;
  deadline: string | null;
  overdue: boolean;
  priority: string;
  status: string;
};
type Detail = Row & {
  description: string;
  updated_at: string;
  active_run_id: number | null;
  owner_type: string;
};
type Response = {
  projects: { name: string; count: number }[];
  counts: Record<string, number>;
  rows: Row[];
  total: number;
  page: number;
  size: number;
};
const date = (s: string | null) =>
  s ? s.slice(0, 16).replace("T", " ") : "无截止时间";
const message = (e: unknown) => (e instanceof Error ? e.message : "操作失败");
export default function Projects({
  id,
  stamp,
  refresh,
}: {
  id: string;
  stamp: string;
  refresh: () => void;
}) {
  const base = `/workbench/${id}/projects`;
  const [project, choose] = useState<string | null>(null),
    [status, setStatus] = useState("open"),
    [priority, setPriority] = useState(""),
    [q, search] = useState(""),
    [page, go] = useState(1);
  const [data, setData] = useState<Response>(),
    [error, fail] = useState(""),
    [loading, load] = useState(false),
    [epoch, reload] = useState(0);
  const [panel, open] = useState<number | "add" | null>(null),
    [detail, setDetail] = useState<Detail>(),
    [saving, save] = useState(false),
    [problem, report] = useState("");
  useEffect(() => {
    const c = new AbortController();
    load(true);
    fail("");
    const timer = setTimeout(
      () =>
        api
          .get<Response>(
            base,
            {
              ...(project === null ? {} : { project }),
              status,
              priority,
              q,
              page: String(page),
            },
            c.signal,
          )
          .then((d) => {
            if (!c.signal.aborted) setData(d);
          })
          .catch((e) => {
            if (!c.signal.aborted) fail(message(e));
          })
          .finally(() => {
            if (!c.signal.aborted) load(false);
          }),
      q ? 220 : 0,
    );
    return () => {
      clearTimeout(timer);
      c.abort();
    };
  }, [base, project, status, priority, q, page, epoch, stamp]);
  useEffect(() => {
    if (typeof panel !== "number") return;
    const c = new AbortController();
    api
      .get<Detail>(`/tasks/${panel}`, undefined, c.signal)
      .then((t) => {
        if (!c.signal.aborted) setDetail(t);
      })
      .catch((e) => {
        if (!c.signal.aborted) report(message(e));
      });
    return () => c.abort();
  }, [panel]);
  function show(next: typeof panel) {
    setDetail(undefined);
    report("");
    open(next);
  }
  function reset() {
    setPriority("");
    search("");
    setStatus("open");
    go(1);
  }
  async function submit(form: HTMLFormElement) {
    if (saving) return;
    save(true);
    report("");
    const fields = new FormData(form);
    try {
      if (panel === "add") {
        const values = Object.fromEntries(
          Array.from(fields.entries(), ([k, v]) => [k, String(v).trim()]),
        );
        if (!values.title) throw Error("请填写任务名称");
        const t = await api.post<Row>("/tasks", {
          ...values,
          owner_type: "human",
        });
        reset();
        choose(t.project);
      } else if (detail) {
        const next = String(fields.get("status"));
        if (next === detail.status) throw Error("请先选择新的状态");
        await api.patch(`${base}/${detail.id}`, {
          status: next,
          version: detail.updated_at,
        });
      }
      show(null);
      reload((v) => v + 1);
      refresh();
    } catch (e) {
      report(message(e));
    } finally {
      save(false);
    }
  }
  const editable =
    detail?.owner_type === "human" &&
    !detail.active_run_id &&
    !["done", "cancelled"].includes(detail.status);
  const projects = data?.projects ?? [];
  return (
    <section className="wb-card wp-board" aria-label="项目任务管理">
      <div className="wp-head">
        <h3>项目任务</h3>
        <button className="wb-primary" onClick={() => show("add")}>
          <Plus size={15} />
          新增任务
        </button>
      </div>
      <div className="wp-body">
        <nav aria-label="项目筛选">
          {[
            { name: null, count: projects.reduce((n, p) => n + p.count, 0) },
            ...projects,
          ].map((p) => (
            <button
              key={JSON.stringify(p.name)}
              aria-pressed={project === p.name}
              onClick={() => {
                choose(p.name);
                reset();
              }}
            >
              <Folder size={14} />
              <span>{p.name === null ? "所有项目" : p.name || "未归类"}</span>
              <b>{p.count}</b>
            </button>
          ))}
        </nav>
        <div className="wp-main" aria-busy={loading}>
          <div className="wp-stats">
            {Object.entries(metrics).map(([k, label]) => (
              <button
                key={k}
                aria-pressed={status === k}
                onClick={() => {
                  setStatus(k);
                  go(1);
                }}
              >
                {label}
                <strong>{data?.counts[k] ?? "—"}</strong>
              </button>
            ))}
          </div>
          <div className="wp-filter">
            <input
              type="search"
              aria-label="查找任务"
              maxLength={200}
              placeholder="搜索任务或负责人"
              value={q}
              onChange={(e) => {
                search(e.target.value);
                go(1);
              }}
            />
            <select
              aria-label="按优先级筛选"
              value={priority}
              onChange={(e) => {
                setPriority(e.target.value);
                go(1);
              }}
            >
              <option value="">全部优先级</option>
              {Object.entries(priorities).map(([k, v]) => (
                <option key={k} value={k}>
                  {v}优先级
                </option>
              ))}
            </select>
            <select
              aria-label="按状态筛选"
              value={status}
              onChange={(e) => {
                setStatus(e.target.value);
                go(1);
              }}
            >
              {Object.entries({ ...metrics, ...states }).map(([k, v]) => (
                <option key={k} value={k}>
                  {v}
                </option>
              ))}
            </select>
          </div>
          {error ? (
            <p role="alert">
              {error} <button onClick={() => reload((n) => n + 1)}>重试</button>
            </p>
          ) : !data ? (
            <p>正在读取任务…</p>
          ) : (
            <>
              {data.rows.map((t) => (
                <button
                  key={t.id}
                  className="wp-row"
                  onClick={() => show(t.id)}
                >
                  <span>
                    <strong>{t.title}</strong>
                    <small className={t.overdue ? "wd-late" : ""}>
                      {t.project || "未归类"} · {t.assignee || "未分配"} ·{" "}
                      {date(t.deadline)}
                      {t.overdue ? " · 已逾期" : ""}
                    </small>
                  </span>
                  <span>{taskLabel("priority", t.priority)}优先级</span>
                  <span>{taskLabel("status", t.status)}</span>
                  <ChevronRight size={14} />
                </button>
              ))}
              {!data.total && (
                <p>
                  没有符合条件的任务。{" "}
                  <button
                    onClick={() => {
                      reset();
                      setStatus("all");
                    }}
                  >
                    查看全部状态
                  </button>
                </p>
              )}
              <footer>
                <span>
                  共 {data.total} 条 · 第 {data.page} 页
                </span>
                <button
                  disabled={data.page <= 1 || loading}
                  onClick={() => go(data.page - 1)}
                >
                  上一页
                </button>
                <button
                  disabled={data.page * data.size >= data.total || loading}
                  onClick={() => go(data.page + 1)}
                >
                  下一页
                </button>
              </footer>
            </>
          )}
        </div>
      </div>
      {panel !== null && (
        <Panel
          compact
          locked={saving}
          close={() => show(null)}
          title={panel === "add" ? "新增人工任务" : "任务详情"}
        >
          <form
            className="wp-form"
            onSubmit={(e) => {
              e.preventDefault();
              void submit(e.currentTarget);
            }}
          >
            {panel === "add" ? (
              <>
                <label>
                  任务名称
                  <input name="title" required maxLength={500} />
                </label>
                <label>
                  所属项目
                  <input
                    name="project"
                    list="wp-names"
                    defaultValue={project ?? ""}
                    maxLength={200}
                    placeholder="选择已有项目或输入新名称"
                  />
                </label>
                <datalist id="wp-names">
                  {projects
                    .filter((p) => p.name)
                    .map((p) => (
                      <option key={p.name} value={p.name} />
                    ))}
                </datalist>
                <label>
                  负责人
                  <input name="assignee" maxLength={100} />
                </label>
                <label>
                  优先级
                  <select name="priority" defaultValue="medium">
                    {Object.entries(priorities).map(([k, v]) => (
                      <option key={k} value={k}>
                        {v}
                      </option>
                    ))}
                  </select>
                </label>
                <label>
                  截止时间
                  <input name="deadline" type="datetime-local" />
                </label>
                <label>
                  说明
                  <textarea name="description" maxLength={4000} />
                </label>
                <button className="wb-primary" disabled={saving}>
                  确认创建
                </button>
              </>
            ) : detail ? (
              <>
                <strong>{detail.title}</strong>
                <small>
                  {detail.project || "未归类"} · {detail.assignee || "未分配"} ·{" "}
                  {date(detail.deadline)}
                </small>
                <p>{detail.description || "暂无说明"}</p>
                {editable ? (
                  <>
                    <label>
                      任务状态
                      <select name="status" defaultValue={detail.status}>
                        {[
                          ...new Set([
                            detail.status,
                            "pending",
                            "in_progress",
                            "done",
                          ]),
                        ].map((k) => (
                          <option key={k} value={k}>
                            {states[k]}
                          </option>
                        ))}
                      </select>
                    </label>
                    <button className="wb-primary" disabled={saving}>
                      保存状态
                    </button>
                  </>
                ) : (
                  <small>
                    {states[detail.status]} ·
                    智能体任务、执行中受管任务和已关闭任务只读
                  </small>
                )}
              </>
            ) : (
              !problem && "读取详情中…"
            )}
            {problem && (
              <p role="alert" className="wb-error">
                {problem}
              </p>
            )}
          </form>
        </Panel>
      )}
    </section>
  );
}
