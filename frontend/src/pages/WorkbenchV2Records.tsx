import { useMemo, useRef, useState, type FormEvent } from "react";
import {
  Archive,
  ArrowLeft,
  CalendarClock,
  ChevronRight,
  Plus,
  RotateCcw,
  Search,
  X,
} from "lucide-react";
import "./workbench-v2-records.css";
import type { V2Doc } from "./WorkbenchV2";
import { RecordActions } from "./V2Actions";

type Field = {
  id: string;
  label: string;
  type: "text" | "number" | "date" | "note";
  required: boolean;
};
type Row = { id: string; values: Record<string, string>; archived: boolean };
type Props = {
  doc?: V2Doc;
  table: { id: string; label: string; fields: Field[] };
  rows: Row[];
  filter: string;
  onSelect: (value: string) => void;
  onSave: (
    id: string,
    values: Record<string, string>,
    archived: boolean,
  ) => Promise<void>;
};

/** Date-only arithmetic in UTC avoids timezone and daylight-saving drift. */
function due(value: string): { text: string; kind: string } | null {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return null;
  const date = new Date(`${value}T00:00:00Z`);
  if (Number.isNaN(date.getTime()) || date.toISOString().slice(0, 10) !== value)
    return null;
  const now = new Date();
  const today = Date.UTC(now.getFullYear(), now.getMonth(), now.getDate());
  const days = Math.round((date.getTime() - today) / 86400000);
  if (days < 0) return { text: `已逾期 ${-days} 天`, kind: "late" };
  if (days === 0) return { text: "今天到期", kind: "today" };
  if (days <= 7) return { text: `${days} 天后到期`, kind: "soon" };
  return null;
}

export function WorkbenchV2Records(props: Props) {
  return <RecordsView key={props.table.id} {...props} />;
}

function RecordsView({ doc, table, rows, filter, onSelect, onSave }: Props) {
  const [search, setSearch] = useState("");
  const [scope, setScope] = useState<"active" | "archived">("active");
  const [selected, setSelected] = useState<string | null>(null);
  const [draft, setDraft] = useState<{
    id: string;
    values: Record<string, string>;
    archived: boolean;
  } | null>(null);
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const saving = useRef(false);
  const selectedRow = rows.find((row) => row.id === selected);
  const visible = useMemo(() => {
    const terms = [search, filter]
      .map((s) => s.trim().toLocaleLowerCase())
      .filter(Boolean);
    return rows.filter(
      (row) =>
        row.archived === (scope === "archived") &&
        terms.every((term) =>
          table.fields.some((field) =>
            (row.values[field.id] || "").toLocaleLowerCase().includes(term),
          ),
        ),
    );
  }, [rows, table.fields, search, filter, scope]);
  const activeCount = rows.filter((row) => !row.archived).length;
  const archivedCount = rows.length - activeCount;
  const title = (row: Row) => row.values[table.fields[0]?.id] || "未命名记录";
  const openDraft = (row?: Row) => {
    setError("");
    setDraft(
      row
        ? { id: row.id, values: { ...row.values }, archived: row.archived }
        : { id: "", values: {}, archived: false },
    );
  };
  async function persist(
    id: string,
    values: Record<string, string>,
    archived: boolean,
    after: () => void,
  ) {
    if (saving.current) return;
    saving.current = true;
    setBusy(true);
    setError("");
    try {
      await onSave(id, { ...values }, archived);
      after();
    } catch (e) {
      setError(
        e instanceof Error && e.message ? e.message : "操作失败，请重试",
      );
    } finally {
      saving.current = false;
      setBusy(false);
    }
  }
  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!draft || saving.current) return;
    const missing = table.fields.find(
      (field) => field.required && !(draft.values[field.id] || "").trim(),
    );
    if (missing) {
      setError(`请填写${missing.label}`);
      return;
    }
    void persist(draft.id, draft.values, draft.archived, () => {
      setDraft(null);
      if (!draft.id) setSelected(null);
    });
  }
  const filterValue = (value: string) => {
    if (value.trim()) onSelect(value);
  };
  const dueBadges = (row: Row) =>
    table.fields
      .filter(
        (f) => f.type === "date" && /到期|截止|期限|due|expiry/i.test(f.label),
      )
      .map((f) => {
        const badge = due(row.values[f.id] || "");
        return badge ? (
          <span className={`wvr2-due ${badge.kind}`} key={f.id}>
            <CalendarClock size={12} />
            {f.label} · {badge.text}
          </span>
        ) : null;
      });

  return (
    <section className="wvr2" aria-label={`${table.label}记录`}>
      <header className="wvr2-header">
        <div>
          <h2>{table.label}</h2>
        </div>
        <button
          className="wvr2-primary"
          onClick={() => openDraft()}
          disabled={busy}
        >
          <Plus size={16} /> 新建记录
        </button>
      </header>
      <div className="wvr2-toolbar">
        <div className="wvr2-tabs" aria-label="记录状态">
          <button
            className={scope === "active" ? "is-active" : ""}
            onClick={() => {
              setScope("active");
              setSelected(null);
              setError("");
            }}
          >
            进行中 <span>{activeCount}</span>
          </button>
          <button
            className={scope === "archived" ? "is-active" : ""}
            onClick={() => {
              setScope("archived");
              setSelected(null);
              setError("");
            }}
          >
            已归档 <span>{archivedCount}</span>
          </button>
        </div>
        <label className="wvr2-search">
          <Search size={16} />
          <span className="wvr2-sr">搜索记录</span>
          <input
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            placeholder="搜索记录"
          />
          {search && (
            <button
              type="button"
              aria-label="清除搜索"
              onClick={() => setSearch("")}
            >
              <X size={14} />
            </button>
          )}
        </label>
      </div>
      {filter && (
        <div className="wvr2-filter">
          关联筛选 <strong>{filter}</strong>
          <button onClick={() => onSelect("")} aria-label="清除关联筛选">
            <X size={14} />
          </button>
        </div>
      )}
      {error && (
        <div role="alert" className="wvr2-error">
          {error}
        </div>
      )}
      <div className="wvr2-layout">
        <div className="wvr2-list">
          <div className="wvr2-listhead">
            <span>记录列表</span>
            <span>{visible.length} 条结果</span>
          </div>
          {visible.length === 0 ? (
            <div className="wvr2-empty">
              <strong>
                {search || filter
                  ? "没有匹配的记录"
                  : scope === "archived"
                    ? "暂无归档记录"
                    : "暂无记录"}
              </strong>
              <p>
                {search || filter
                  ? "试试调整搜索或筛选条件"
                  : scope === "archived"
                    ? "归档的记录会显示在这里"
                    : "新建一条记录，开始整理信息"}
              </p>
            </div>
          ) : (
            visible.map((row) => (
              <div
                className={`wvr2-row ${selected === row.id ? "is-selected" : ""}`}
                key={row.id}
              >
                <button
                  className="wvr2-rowopen"
                  onClick={() => {
                    setSelected(row.id);
                    setError("");
                  }}
                  aria-label={`查看 ${title(row)}`}
                >
                  <span className="wvr2-rowicon">{title(row).slice(0, 1)}</span>
                  <span className="wvr2-rowbody">
                    <strong>{title(row)}</strong>
                    <span className="wvr2-summary">
                      {table.fields
                        .slice(1, 3)
                        .map((f) => row.values[f.id])
                        .filter(Boolean)
                        .join(" · ") || "暂无更多信息"}
                    </span>
                    <span className="wvr2-badges">{dueBadges(row)}</span>
                  </span>
                  <ChevronRight size={16} />
                </button>
              </div>
            ))
          )}
        </div>
        <aside
          className={`wvr2-detail ${selectedRow ? "has-selection" : ""}`}
          aria-label="记录详情"
        >
          {selectedRow ? (
            <>
              <div className="wvr2-detailtop">
                <button className="wvr2-back" onClick={() => setSelected(null)}>
                  <ArrowLeft size={15} /> 返回列表
                </button>
                <span>记录详情</span>
                <span className="wvr2-status">
                  {selectedRow.archived ? "已归档" : "进行中"}
                </span>
              </div>
              <h3>{title(selectedRow)}</h3>
              <div className="wvr2-badges">{dueBadges(selectedRow)}</div>
              <div className="wvr2-fields">
                {table.fields.map((field) => {
                  const value = selectedRow.values[field.id] || "";
                  return (
                    <div className="wvr2-field" key={field.id}>
                      <span>{field.label}</span>
                      {value ? (
                        <button
                          className="wvr2-fieldvalue"
                          title="点击以关联筛选"
                          onClick={() => filterValue(value)}
                        >
                          {value}
                        </button>
                      ) : (
                        <em>未填写</em>
                      )}
                    </div>
                  );
                })}
              </div>
              {doc && (
                <RecordActions
                  key={`${doc.id}:${doc.revision}:${doc.dataRevision}:${selectedRow.id}:${selectedRow.archived}`}
                  doc={doc}
                  row={selectedRow}
                  tableId={table.id}
                />
              )}
              <div className="wvr2-actions">
                <button
                  className="wvr2-primary"
                  disabled={busy}
                  onClick={() => openDraft(selectedRow)}
                >
                  编辑记录
                </button>
                <button
                  className="wvr2-secondary"
                  disabled={busy}
                  onClick={() =>
                    void persist(
                      selectedRow.id,
                      selectedRow.values,
                      !selectedRow.archived,
                      () => {
                        setSelected(null);
                      },
                    )
                  }
                >
                  {selectedRow.archived ? (
                    <RotateCcw size={15} />
                  ) : (
                    <Archive size={15} />
                  )}
                  {selectedRow.archived ? "恢复" : "归档"}
                </button>
              </div>
            </>
          ) : (
            <div className="wvr2-detailplaceholder">
              <strong>选择一条记录</strong>
              <p>在这里查看详情并管理信息</p>
            </div>
          )}
        </aside>
      </div>
      {draft && (
        <div className="wvr2-overlay">
          <div
            className="wvr2-dialog"
            role="dialog"
            aria-modal="true"
            aria-labelledby="wvr2-form-title"
          >
            <div className="wvr2-dialoghead">
              <div>
                <h3 id="wvr2-form-title">
                  {draft.id ? "编辑记录" : "新建记录"}
                </h3>
              </div>
              <button
                className="wvr2-close"
                type="button"
                disabled={busy}
                aria-label="关闭"
                onClick={() => {
                  setDraft(null);
                  setError("");
                }}
              >
                <X size={20} />
              </button>
            </div>
            <form onSubmit={submit}>
              <div className="wvr2-formfields">
                {table.fields.map((field) => (
                  <label key={field.id}>
                    <span>
                      {field.label}
                      {field.required && <i> *</i>}
                    </span>
                    {field.type === "note" ? (
                      <textarea
                        value={draft.values[field.id] || ""}
                        required={field.required}
                        disabled={busy}
                        onChange={(e) =>
                          setDraft({
                            ...draft,
                            values: {
                              ...draft.values,
                              [field.id]: e.target.value,
                            },
                          })
                        }
                        rows={3}
                      />
                    ) : (
                      <input
                        type={field.type}
                        step={field.type === "number" ? "any" : undefined}
                        value={draft.values[field.id] || ""}
                        required={field.required}
                        disabled={busy}
                        onChange={(e) =>
                          setDraft({
                            ...draft,
                            values: {
                              ...draft.values,
                              [field.id]: e.target.value,
                            },
                          })
                        }
                      />
                    )}
                  </label>
                ))}
              </div>
              {error && (
                <div role="alert" className="wvr2-error">
                  {error}
                </div>
              )}
              <div className="wvr2-formactions">
                <button
                  type="button"
                  className="wvr2-secondary"
                  disabled={busy}
                  onClick={() => {
                    setDraft(null);
                    setError("");
                  }}
                >
                  取消
                </button>
                <button className="wvr2-primary" type="submit" disabled={busy}>
                  {busy ? "保存中…" : "保存记录"}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}
    </section>
  );
}
