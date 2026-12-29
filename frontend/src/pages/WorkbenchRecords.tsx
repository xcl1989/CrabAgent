import { useEffect, useMemo, useState, type FormEvent } from "react";
import { api } from "../api/client";
import Panel from "./WorkbenchPanel";
import "./workbench-records.css";

export type Field = {
  label: string;
  type: "text" | "number" | "date" | "select" | "note";
  required: boolean;
  options: string[];
};
export type RecordsApp = {
  id: string;
  revision: number;
  kind: "records";
  title: string;
  fields: Field[];
  dueIndex: number | null;
};
type Draft = Pick<RecordsApp, "title" | "fields" | "dueIndex">;
type Row = {
  id: number;
  revision: number;
  values: string[];
  archived: boolean;
};
const first = (): Field => ({
  label: "名称",
  type: "text",
  required: true,
  options: [],
});
const blank = (): Draft => ({ title: "", fields: [first()], dueIndex: null });
const template = (): Draft => ({
  title: "客户跟进",
  fields: [
    { ...first(), label: "客户名称" },
    { label: "联系人", type: "text", required: false, options: [] },
    {
      label: "跟进状态",
      type: "select",
      required: false,
      options: ["待跟进", "跟进中", "已成交", "已流失"],
    },
    { label: "下次跟进日期", type: "date", required: false, options: [] },
    { label: "备注", type: "note", required: false, options: [] },
  ],
  dueIndex: 3,
});
const message = (e: unknown) =>
  e instanceof Error ? e.message : "操作失败，请重试";
function validate(d: Draft): string | null {
  if (!d.title.trim()) return "请输入应用名称";
  if (!Array.isArray(d.fields) || d.fields.length < 1 || d.fields.length > 12)
    return "字段数量须为 1–12 个";
  if (d.fields[0].type !== "text" || !d.fields[0].required)
    return "首字段必须是必填文本";
  for (const f of d.fields) {
    if (!f.label?.trim()) return "请填写所有字段名称";
    if (!["text", "number", "date", "select", "note"].includes(f.type))
      return "字段类型无效";
    if (
      f.type === "select" &&
      (!Array.isArray(f.options) ||
        f.options.length < 2 ||
        f.options.length > 20 ||
        f.options.some((x) => !x.trim()) ||
        new Set(f.options.map((x) => x.trim())).size !== f.options.length)
    )
      return "单选字段需有 2–20 个不重复的非空选项";
  }
  if (
    d.dueIndex !== null &&
    (!Number.isInteger(d.dueIndex) || d.fields[d.dueIndex]?.type !== "date")
  )
    return "到期字段必须是日期字段";
  return null;
}
export function RecordsBuilder({ saved }: { saved: (id: string) => void }) {
  const [draft, setDraft] = useState<Draft>(blank);
  const [question, setQuestion] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const update = (i: number, patch: Partial<Field>) =>
    setDraft((d) => ({
      ...d,
      fields: d.fields.map((f, n) => (n === i ? { ...f, ...patch } : f)),
      dueIndex:
        d.dueIndex === i && patch.type && patch.type !== "date"
          ? null
          : d.dueIndex,
    }));
  async function plan() {
    if (!question.trim()) {
      setError("请先描述需要管理的内容");
      return;
    }
    setBusy(true);
    setError("");
    try {
      const result = await api.post<Draft>("/workbench/records/plan", {
        question: question.trim(),
      });
      if (!result || !Array.isArray(result.fields))
        throw new Error("生成的草稿格式无效");
      setDraft(result);
    } catch (e) {
      setError(message(e));
    } finally {
      setBusy(false);
    }
  }
  async function create(e: FormEvent) {
    e.preventDefault();
    const problem = validate(draft);
    if (problem) {
      setError(problem);
      return;
    }
    setBusy(true);
    setError("");
    try {
      const result = await api.post<RecordsApp>("/workbench/records", {
        title: draft.title.trim(),
        fields: draft.fields.map((f) => ({
          ...f,
          label: f.label.trim(),
          options: f.type === "select" ? f.options.map((x) => x.trim()) : [],
        })),
        dueIndex: draft.dueIndex,
      });
      saved(result.id);
    } catch (err) {
      setError(message(err));
    } finally {
      setBusy(false);
    }
  }
  return (
    <div className="wbr" data-testid="records-builder">
      <div className="wbr-intro">
        <div>
          <span className="wbr-kicker">YOUR WORKSPACE</span>
          <h2>创建记录应用</h2>
          <p>从模板开始，或设计适合自己的记录方式。</p>
        </div>
        <div className="wbr-actions">
          <button
            type="button"
            onClick={() => {
              setDraft(template());
              setError("");
            }}
          >
            客户跟进模板
          </button>
          <button
            type="button"
            onClick={() => {
              setDraft(blank());
              setError("");
            }}
          >
            空白设计
          </button>
        </div>
      </div>
      <div className="wbr-ai">
        <label htmlFor="wbr-question">用一句话描述你的需求</label>
        <div className="wbr-actions">
          <input
            id="wbr-question"
            value={question}
            onChange={(e) => setQuestion(e.target.value)}
            placeholder="例如：管理客户跟进和下次联系日期"
          />
          <button type="button" disabled={busy} onClick={plan}>
            AI 生成草稿
          </button>
        </div>
        <small>生成后可检查和修改，确认创建才会保存。</small>
      </div>
      <form onSubmit={create}>
        <label>
          应用名称
          <input
            value={draft.title}
            onChange={(e) => setDraft({ ...draft, title: e.target.value })}
          />
        </label>
        <div className="wbr-section-title">
          <h3>
            字段设计 <small>{draft.fields.length} / 12</small>
          </h3>
          <button
            type="button"
            disabled={draft.fields.length >= 12}
            onClick={() =>
              setDraft((d) => ({
                ...d,
                fields: [
                  ...d.fields,
                  { label: "", type: "text", required: false, options: [] },
                ],
              }))
            }
          >
            ＋ 添加字段
          </button>
        </div>
        {draft.fields.map((f, i) => (
          <div className="wbr-field" key={i}>
            <div className="wbr-field-row">
              <span className="wbr-index">
                {String(i + 1).padStart(2, "0")}
              </span>
              <label>
                字段名称
                <input
                  aria-label={`字段${i + 1}名称`}
                  value={f.label}
                  onChange={(e) => update(i, { label: e.target.value })}
                />
              </label>
              <label>
                类型
                <select
                  aria-label={`字段${i + 1}类型`}
                  value={f.type}
                  disabled={i === 0}
                  onChange={(e) =>
                    update(i, { type: e.target.value as Field["type"] })
                  }
                >
                  <option value="text">文本</option>
                  <option value="number">数字</option>
                  <option value="date">日期</option>
                  <option value="select">单选</option>
                  <option value="note">多行备注</option>
                </select>
              </label>
              <label className="wbr-check">
                <input
                  type="checkbox"
                  checked={f.required}
                  disabled={i === 0}
                  onChange={(e) => update(i, { required: e.target.checked })}
                />
                必填
              </label>
              {i > 0 && (
                <button
                  type="button"
                  aria-label={`删除字段${i + 1}`}
                  onClick={() =>
                    setDraft((d) => ({
                      ...d,
                      fields: d.fields.filter((_, n) => n !== i),
                      dueIndex:
                        d.dueIndex === i
                          ? null
                          : d.dueIndex !== null && d.dueIndex > i
                            ? d.dueIndex - 1
                            : d.dueIndex,
                    }))
                  }
                >
                  删除
                </button>
              )}
            </div>
            {f.type === "select" && (
              <label>
                选项（每行一个）
                <textarea
                  aria-label={`字段${i + 1}选项`}
                  value={f.options.join("\n")}
                  onChange={(e) =>
                    update(i, { options: e.target.value.split("\n") })
                  }
                  rows={3}
                />
              </label>
            )}
          </div>
        ))}
        <label>
          到期日期字段
          <select
            value={draft.dueIndex ?? ""}
            onChange={(e) =>
              setDraft({
                ...draft,
                dueIndex: e.target.value === "" ? null : Number(e.target.value),
              })
            }
          >
            <option value="">不设置</option>
            {draft.fields.map(
              (f, i) =>
                f.type === "date" && (
                  <option key={i} value={i}>
                    {f.label || `字段 ${i + 1}`}
                  </option>
                ),
            )}
          </select>
        </label>
        {error && (
          <p className="wbr-error" role="alert">
            {error}
          </p>
        )}
        <button className="wbr-primary" disabled={busy} type="submit">
          {busy ? "处理中…" : "创建应用"}
        </button>
      </form>
    </div>
  );
}

export function RecordsPage({ app }: { app: RecordsApp }) {
  const [rows, setRows] = useState<Row[]>([]);
  const [today, setToday] = useState("");
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const [editing, setEditing] = useState<Row | "new" | null>(null);
  const [values, setValues] = useState<string[]>([]);
  const [search, setSearch] = useState("");
  const [archive, setArchive] = useState("active");
  const [statusIndex, setStatusIndex] = useState("");
  const [status, setStatus] = useState("");
  const [due, setDue] = useState("all");
  const [sort, setSort] = useState("0");
  const [desc, setDesc] = useState(false);
  const [page, setPage] = useState(1);
  const path = `/workbench/${encodeURIComponent(app.id)}/records`;
  useEffect(() => {
    let alive = true;
    setLoading(true);
    setRows([]);
    setToday("");
    setError("");
    api
      .get<{ rows: Row[]; today: string }>(path)
      .then((data) => {
        if (alive) {
          setRows(data.rows);
          setToday(data.today);
        }
      })
      .catch((e) => {
        if (alive) setError(message(e));
      })
      .finally(() => {
        if (alive) setLoading(false);
      });
    return () => {
      alive = false;
    };
  }, [path]);
  const open = (row: Row | "new") => {
    setEditing(row);
    setValues(
      app.fields.map((_, i) => (row === "new" ? "" : (row.values[i] ?? ""))),
    );
    setError("");
  };
  async function save(e: FormEvent) {
    e.preventDefault();
    if (app.fields.some((f, i) => f.required && !values[i]?.trim())) {
      setError("请填写所有必填字段");
      return;
    }
    setBusy(true);
    setError("");
    try {
      const row =
        editing === "new"
          ? await api.post<Row>(path, { values })
          : await api.put<Row>(`${path}/${(editing as Row).id}`, {
              revision: (editing as Row).revision,
              values,
              archived: (editing as Row).archived,
            });
      setRows((old) =>
        editing === "new"
          ? [row, ...old]
          : old.map((r) => (r.id === row.id ? row : r)),
      );
      setEditing(null);
    } catch (err) {
      setError(message(err));
    } finally {
      setBusy(false);
    }
  }
  async function toggle(row: Row) {
    setBusy(true);
    setError("");
    try {
      const result = await api.put<Row>(`${path}/${row.id}`, {
        revision: row.revision,
        values: row.values,
        archived: !row.archived,
      });
      setRows((old) => old.map((r) => (r.id === result.id ? result : r)));
      if (editing !== null && editing !== "new" && editing.id === result.id)
        setEditing(result);
    } catch (err) {
      setError(message(err));
    } finally {
      setBusy(false);
    }
  }
  const dueOf = (row: Row) =>
    app.dueIndex === null ? "" : row.values[app.dueIndex] || "";
  const active = rows.filter((r) => !r.archived);
  const overdue = active.filter((r) => dueOf(r) && dueOf(r) < today).length;
  const dueToday = active.filter((r) => dueOf(r) && dueOf(r) === today).length;
  const filtered = useMemo(() => {
    const q = search.trim().toLocaleLowerCase();
    const index = Number(sort);
    return rows
      .filter((r) => {
        const date = app.dueIndex === null ? "" : r.values[app.dueIndex] || "";
        return (
          (archive === "all" ||
            (archive === "archived" ? r.archived : !r.archived)) &&
          (!q || r.values.some((v) => v.toLocaleLowerCase().includes(q))) &&
          (!status ||
            (statusIndex !== "" && r.values[Number(statusIndex)] === status)) &&
          (due === "all" ||
            (due === "none"
              ? !date
              : !!date &&
                !!today &&
                (due === "overdue"
                  ? date < today
                  : due === "today"
                    ? date === today
                    : date > today)))
        );
      })
      .sort((a, b) => {
        const x = a.values[index] || "",
          y = b.values[index] || "";
        const cmp =
          app.fields[index]?.type === "number" && x && y
            ? Number(x) - Number(y)
            : x.localeCompare(y, "zh-CN", { numeric: true });
        return (desc ? -cmp : cmp) || a.id - b.id;
      });
  }, [
    rows,
    search,
    archive,
    statusIndex,
    status,
    due,
    today,
    app.dueIndex,
    app.fields,
    sort,
    desc,
  ]);
  useEffect(
    () => setPage(1),
    [search, archive, statusIndex, status, due, sort, desc, app.id],
  );
  const pages = Math.max(1, Math.ceil(filtered.length / 10));
  const current = Math.min(page, pages);
  return (
    <div className="wbr" data-testid="records-page">
      <div className="wbr-intro">
        <div>
          <span className="wbr-kicker">RECORDS</span>
          <h2>{app.title}</h2>
          <p>管理和追踪你的每一条记录</p>
        </div>
        <button className="wbr-primary" onClick={() => open("new")}>
          ＋ 新增记录
        </button>
      </div>
      <div className="wbr-stats">
        <div>
          <span>全部记录</span>
          <strong>{rows.length}</strong>
        </div>
        <div>
          <span>进行中</span>
          <strong>{active.length}</strong>
        </div>
        <div>
          <span>已归档</span>
          <strong>{rows.length - active.length}</strong>
        </div>
        {app.dueIndex !== null && (
          <>
            <div>
              <span>已逾期</span>
              <strong>{overdue}</strong>
            </div>
            <div>
              <span>今日到期</span>
              <strong>{dueToday}</strong>
            </div>
          </>
        )}
      </div>
      <div className="wbr-toolbar">
        <input
          aria-label="搜索记录"
          placeholder="搜索记录…"
          value={search}
          onChange={(e) => setSearch(e.target.value)}
        />
        <select
          aria-label="归档状态"
          value={archive}
          onChange={(e) => setArchive(e.target.value)}
        >
          <option value="active">未归档</option>
          <option value="archived">已归档</option>
          <option value="all">全部记录</option>
        </select>
        <select
          aria-label="状态字段"
          value={statusIndex}
          onChange={(e) => {
            setStatusIndex(e.target.value);
            setStatus("");
          }}
        >
          <option value="">选择状态字段</option>
          {app.fields.map(
            (f, i) =>
              f.type === "select" && (
                <option key={i} value={i}>
                  {f.label}
                </option>
              ),
          )}
        </select>
        {statusIndex !== "" && (
          <select
            aria-label="状态筛选"
            value={status}
            onChange={(e) => setStatus(e.target.value)}
          >
            <option value="">全部状态</option>
            {app.fields[Number(statusIndex)]?.options.map((o) => (
              <option key={o}>{o}</option>
            ))}
          </select>
        )}
        {app.dueIndex !== null && (
          <select
            aria-label="到期筛选"
            value={due}
            onChange={(e) => setDue(e.target.value)}
          >
            <option value="all">全部日期</option>
            <option value="overdue">已逾期</option>
            <option value="today">今日到期</option>
            <option value="future">未来到期</option>
            <option value="none">未设置日期</option>
          </select>
        )}
        <select
          aria-label="排序字段"
          value={sort}
          onChange={(e) => setSort(e.target.value)}
        >
          {app.fields.map((f, i) => (
            <option value={i} key={i}>
              {f.label}
            </option>
          ))}
        </select>
        <button onClick={() => setDesc(!desc)} aria-label="切换排序方向">
          {desc ? "降序 ↓" : "升序 ↑"}
        </button>
      </div>
      {error && !editing && (
        <p role="alert" className="wbr-error">
          {error}
        </p>
      )}
      {loading ? (
        <div className="wb-loading-wrap" role="status">
          <div className="wb-loading-banner">
            <span className="wb-spinner" aria-hidden />
            <span>正在载入记录…</span>
          </div>
          <div className="wb-card wb-skel-card">
            <div className="wb-skel wb-skel-line" />
            <div className="wb-skel wb-skel-line" />
            <div className="wb-skel wb-skel-line short" />
          </div>
        </div>
      ) : (
        <>
          <p className="wbr-count">
            共 {filtered.length} 条匹配记录
            {rows.length >= 500 ? "（最多显示 500 条）" : ""}
          </p>
          <div className="wbr-table-wrap">
            <table>
              <thead>
                <tr>
                  {app.fields.map((f, i) => (
                    <th key={i}>{f.label}</th>
                  ))}
                  <th>状态</th>
                  <th>操作</th>
                </tr>
              </thead>
              <tbody>
                {filtered.slice((current - 1) * 10, current * 10).map((r) => (
                  <tr key={r.id}>
                    {app.fields.map((_, i) => (
                      <td key={i}>{r.values[i] || "—"}</td>
                    ))}
                    <td>{r.archived ? "已归档" : "未归档"}</td>
                    <td>
                      <div className="wbr-actions">
                        <button onClick={() => open(r)}>详情 / 修改</button>
                        <button disabled={busy} onClick={() => toggle(r)}>
                          {r.archived ? "恢复" : "归档"}
                        </button>
                      </div>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
            {!filtered.length && <p className="wbr-empty">暂无匹配记录</p>}
          </div>
          <div className="wbr-pagination">
            <button
              disabled={current <= 1}
              onClick={() => setPage(current - 1)}
            >
              上一页
            </button>
            <span>
              第 {current} / {pages} 页
            </span>
            <button
              disabled={current >= pages}
              onClick={() => setPage(current + 1)}
            >
              下一页
            </button>
          </div>
        </>
      )}
      {editing !== null && (
        <Panel
          title={editing === "new" ? "新增记录" : "记录详情"}
          close={() => setEditing(null)}
          locked={busy}
        >
          <form className="wbr wbr-form" onSubmit={save}>
            {app.fields.map((f, i) => (
              <label key={i}>
                {f.label}
                {f.required && " *"}
                {f.type === "select" ? (
                  <select
                    required={f.required}
                    value={values[i] ?? ""}
                    onChange={(e) =>
                      setValues((v) =>
                        v.map((x, n) => (n === i ? e.target.value : x)),
                      )
                    }
                  >
                    <option value="">请选择</option>
                    {f.options.map((o) => (
                      <option key={o}>{o}</option>
                    ))}
                  </select>
                ) : f.type === "note" ? (
                  <textarea
                    required={f.required}
                    value={values[i] ?? ""}
                    onChange={(e) =>
                      setValues((v) =>
                        v.map((x, n) => (n === i ? e.target.value : x)),
                      )
                    }
                    rows={4}
                  />
                ) : (
                  <input
                    type={f.type}
                    step={f.type === "number" ? "any" : undefined}
                    required={f.required}
                    value={values[i] ?? ""}
                    onChange={(e) =>
                      setValues((v) =>
                        v.map((x, n) => (n === i ? e.target.value : x)),
                      )
                    }
                  />
                )}
              </label>
            ))}
            {error && (
              <p className="wbr-error" role="alert">
                {error}
              </p>
            )}
            <div className="wbr-actions">
              <button className="wbr-primary" disabled={busy} type="submit">
                {busy ? "保存中…" : "保存"}
              </button>
              <button
                type="button"
                disabled={busy}
                onClick={() => setEditing(null)}
              >
                取消
              </button>
            </div>
          </form>
        </Panel>
      )}
    </div>
  );
}
