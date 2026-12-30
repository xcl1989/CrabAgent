import { useEffect, useRef, useState } from "react";
import { api } from "../api/client";
import type { V2Action, V2Doc, V2Row } from "./WorkbenchV2";
import "./v2-actions.css";

const base = "/workbench/v2/apps";
type Preview = {
  token: string;
  kind: string;
  title: string;
  body: string;
  date: string;
  scope: string;
};
type Receipt = {
  id: string;
  kind: string;
  status: "done" | "rejected" | "sending" | "unknown";
  resultId: string;
  at: string;
  actionId: string;
  rowId: string;
};
const names: Record<string, string> = {
  task: "跟进任务",
  calendar: "日程",
  report: "报告草稿",
  push: "手机推送",
  done: "已完成",
  unknown: "发送结果未知，请核对设备，勿重复发送",
  sending: "已受理，送达待核实",
  rejected: "已拒绝",
};
const message = (e: unknown) =>
  e instanceof Error ? e.message : "操作失败，请重试";

export function RecordActions({
  doc,
  row,
  tableId,
}: {
  doc: V2Doc;
  row: V2Row;
  tableId: string;
}) {
  const actions = (doc.spec.actions ?? []).filter((a) => a.table === tableId);
  const [action, setAction] = useState<V2Action | null>(null);
  const [date, setDate] = useState("");
  const [preview, setPreview] = useState<Preview | null>(null);
  const [error, setError] = useState("");
  const [result, setResult] = useState<Receipt | null>(null);
  const [busy, setBusy] = useState(false);
  const lock = useRef(false);
  // A changed record or application must never retain a confirmation token.
  useEffect(() => {
    setAction(null);
    setPreview(null);
    setDate("");
    setError("");
    setResult(null);
  }, [doc.id, doc.revision, doc.dataRevision, row.id, row.archived]);
  if (!actions.length) return null;
  async function generate() {
    if (!action || lock.current || row.archived) return;
    if (action.kind === "calendar" && !date && !row.values[action.dateField]) {
      setError("日程必须有日期，请选择日期或填写绑定的日期字段。日程为全天。");
      return;
    }
    lock.current = true;
    setBusy(true);
    setError("");
    setPreview(null);
    try {
      const value = await api.post<Preview>(`${base}/actions/preview`, {
        id: doc.id,
        revision: doc.revision,
        dataRevision: doc.dataRevision,
        actionId: action.id,
        rowId: row.id,
        ...(date ? { date } : {}),
      });
      setPreview(value);
    } catch (e) {
      setError(message(e));
    } finally {
      lock.current = false;
      setBusy(false);
    }
  }
  async function decide(approve: boolean) {
    if (!preview || lock.current || row.archived) return;
    lock.current = true;
    setBusy(true);
    setError("");
    const token = preview.token;
    // Never retry a potentially consumed token after an ambiguous failure.
    setPreview(null);
    try {
      const receipt = await api.post<Receipt>(`${base}/actions/decide`, {
        token,
        approve,
      });
      setResult(receipt);
      setAction(null);
      window.dispatchEvent(
        new CustomEvent("v2-actions-changed", { detail: doc.id }),
      );
    } catch (e) {
      setError(`${message(e)}。结果可能尚未确定，请查看动作历史后再操作。`);
    } finally {
      lock.current = false;
      setBusy(false);
    }
  }
  return (
    <section className="v2a-record" aria-label="记录动作">
      <h4>记录动作</h4>
      {row.archived && <p>已归档记录不可执行动作。</p>}
      <div className="v2a-buttons">
        {actions.map((a) => (
          <button
            type="button"
            key={a.id}
            disabled={busy || row.archived || !!preview}
            onClick={() => {
              setAction(a);
              setDate("");
              setPreview(null);
              setResult(null);
              setError("");
            }}
          >
            {a.label}
          </button>
        ))}
      </div>
      {action && !preview && (
        <div className="v2a-panel">
          <strong>{action.label}</strong>
          {(action.kind === "task" || action.kind === "calendar") && (
            <>
              <label>
                {action.kind === "task" ? "截止日期（可选）" : "日程日期"}
                <input
                  type="date"
                  value={date}
                  disabled={busy}
                  onChange={(e) => setDate(e.target.value)}
                />
              </label>
              <small>
                留空使用绑定字段
                {action.kind === "calendar" ? "；日程为全天，必须有日期" : ""}。
              </small>
            </>
          )}
          <div className="v2a-buttons">
            <button
              disabled={busy || row.archived}
              onClick={() => void generate()}
            >
              预览动作
            </button>
            <button
              disabled={busy}
              onClick={() => {
                setAction(null);
                setError("");
              }}
            >
              取消
            </button>
          </div>
        </div>
      )}
      {preview && (
        <div className="v2a-panel" role="region" aria-label="动作确认">
          <strong>确认本次操作 · 10 分钟内有效</strong>
          <dl>
            {(
              [
                ["类型", names[preview.kind]],
                ["标题", preview.title],
                ["内容", preview.body],
                ["日期", preview.date || "未指定"],
                ["范围", preview.scope],
              ] as [string, string][]
            ).map(([k, v]) => (
              <div key={k}>
                <dt>{k}</dt>
                <dd>{typeof v === "string" ? v : JSON.stringify(v)}</dd>
              </div>
            ))}
          </dl>
          {preview.kind === "calendar" && <p>全天日程</p>}
          <div className="v2a-buttons">
            <button
              disabled={busy || row.archived}
              onClick={() => void decide(true)}
            >
              确认执行
            </button>
            <button
              disabled={busy || row.archived}
              onClick={() => void decide(false)}
            >
              拒绝
            </button>
          </div>
        </div>
      )}
      {result && (
        <p role="status">
          动作结果：{names[result.status]}{" "}
          {result.resultId && `· 结果 ${result.resultId}`}。可在动作历史中查看。
        </p>
      )}
      {error && <p role="alert">{error}</p>}
    </section>
  );
}

export function ActionHistory({ doc }: { doc: V2Doc }) {
  const [open, setOpen] = useState(false);
  const [receipts, setReceipts] = useState<Receipt[]>([]);
  const [report, setReport] = useState<{ title: string; body: string } | null>(
    null,
  );
  const [error, setError] = useState("");
  const [status, setStatus] = useState("");
  const [busy, setBusy] = useState(false);
  const [refresh, setRefresh] = useState(0);
  const lock = useRef(false);
  useEffect(() => {
    const listener = (event: Event) => {
      if ((event as CustomEvent).detail === doc.id) setRefresh((x) => x + 1);
    };
    window.addEventListener("v2-actions-changed", listener);
    return () => window.removeEventListener("v2-actions-changed", listener);
  }, [doc.id]);
  useEffect(() => {
    if (!open) return;
    let active = true;
    api
      .get<Receipt[]>(`${base}/${encodeURIComponent(doc.id)}/actions`)
      .then((data) => {
        if (active) {
          setReceipts(data);
          setError("");
        }
      })
      .catch((e) => {
        if (active) setError(message(e));
      });
    return () => {
      active = false;
    };
  }, [doc.id, open, refresh]);
  async function revoke() {
    if (lock.current) return;
    lock.current = true;
    setBusy(true);
    setError("");
    setStatus("");
    try {
      await api.post(`${base}/actions/revoke`, {
        id: doc.id,
        revision: doc.revision,
        dataRevision: doc.dataRevision,
      });
      setStatus(
        "已撤销本应用全部未执行确认；如需持久禁用，请删除动作配置并保存。",
      );
      setRefresh((x) => x + 1);
    } catch (e) {
      setError(message(e));
    } finally {
      lock.current = false;
      setBusy(false);
    }
  }
  async function loadReport(id: string) {
    setError("");
    setReport(null);
    try {
      setReport(
        await api.get<{ title: string; body: string }>(
          `${base}/${encodeURIComponent(doc.id)}/reports/${encodeURIComponent(id)}`,
        ),
      );
    } catch (e) {
      setError(message(e));
    }
  }
  return (
    <section className="v2a-history">
      <button type="button" aria-expanded={open} onClick={() => setOpen(!open)}>
        动作历史与管理 {open ? "−" : "+"}
      </button>
      {open && (
        <div className="v2a-panel">
          <p>最近 100 条动作记录，即使动作配置已删除仍可查看。</p>
          <button
            disabled={busy}
            onClick={() => {
              if (
                window.confirm(
                  "撤销本应用全部未执行确认？此操作不会删除动作配置。",
                )
              )
                void revoke();
            }}
          >
            撤销全部未执行确认
          </button>
          <p>持久禁用动作：在编辑应用中删除对应动作配置并保存。</p>
          {status && <p role="status">{status}</p>}
          {error && <p role="alert">{error}</p>}
          <button onClick={() => setRefresh((x) => x + 1)}>刷新历史</button>
          {receipts.length === 0 ? (
            <p>暂无动作记录。</p>
          ) : (
            <ul>
              {receipts.map((r) => (
                <li key={r.id}>
                  <strong>
                    {names[r.kind]} · {names[r.status]}
                  </strong>
                  <span>
                    时间：{new Date(r.at).toLocaleString()} · 动作：{r.actionId}{" "}
                    · 记录：{r.rowId}
                  </span>
                  <span>
                    回执：{r.id} · 结果：{r.resultId || "—"}
                  </span>
                  {r.kind === "report" && r.resultId && (
                    <button onClick={() => void loadReport(r.resultId)}>
                      查看报告草稿
                    </button>
                  )}
                </li>
              ))}
            </ul>
          )}
          {report && (
            <div className="v2a-report">
              <h4>{report.title}</h4>
              <pre>{report.body}</pre>
              <button
                onClick={() => {
                  if (!navigator.clipboard) {
                    setError("当前环境无法访问剪贴板，请手动复制。");
                    return;
                  }
                  void navigator.clipboard
                    .writeText(`${report.title}\n\n${report.body}`)
                    .then(
                      () => setStatus("草稿已复制。"),
                      (e) => setError(message(e)),
                    );
                }}
              >
                复制草稿
              </button>
            </div>
          )}
        </div>
      )}
    </section>
  );
}
