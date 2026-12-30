import { useEffect, useRef, useState } from "react";
import {
  ArrowLeft,
  ArrowRight,
  Bot,
  Code2,
  Database,
  History,
  Layers3,
  PanelLeftClose,
  PanelLeftOpen,
  Play,
  Plus,
  Sparkles,
  X,
} from "lucide-react";
import { api } from "../api/client";
import { V2Runtime } from "./V2Runtime";
import type { WorkbenchApp } from "./WorkbenchPage";
import "./workbench-v2.css";

export type V2Field = {
  id: string;
  label: string;
  type: "text" | "number" | "date" | "note";
  required: boolean;
};
export type V2Table = { id: string; label: string; fields: V2Field[] };
export type V2Block = {
  id: string;
  label: string;
  kind: "live" | "records" | "goal" | "jump" | "filter" | "note";
  ref: string;
  index: number | null;
  target: number | null;
  text: string;
};
export type V2Page = { id: string; label: string; blocks: V2Block[] };
export type V2Action = {
  id: string;
  label: string;
  kind: "task" | "calendar" | "report" | "push";
  table: string;
  titleField: string;
  fields: string[];
  dateField: string;
};
export type Spec = {
  actions?: V2Action[];
  schemaVersion: 2;
  title: string;
  tables: V2Table[];
  pages: V2Page[];
};
export type V2Spec = Spec;
export type V2Row = {
  id: string;
  values: Record<string, string>;
  archived: boolean;
};
export type V2Doc = {
  id: string;
  revision: number;
  dataRevision: number;
  source: { id: string; revision: number } | null;
  spec: Spec;
  rows: Record<string, V2Row[]>;
  history: { revision: number; title: string }[];
};
type Preview = {
  spec: Spec;
  changes: string[];
  warnings: string[];
  token: string;
};
type AppSummary = { id: string; title: string };
type Message = { role: "user" | "assistant"; text: string };
const base = "/workbench/v2/apps";
const recentKey = "workbench-v2-recent";
const sidebarKey = "workbench-v2-sidebar-collapsed";
function readPreference(key: string): string | null {
  try {
    return localStorage.getItem(key);
  } catch {
    return null;
  }
}
function writePreference(key: string, value: string) {
  try {
    localStorage.setItem(key, value);
  } catch {
    /* Storage can be unavailable. */
  }
}

export default function WorkbenchV2({
  apps,
  onExit,
  onConnect,
  initialId,
}: {
  apps: WorkbenchApp[];
  initialId?: string;
  onExit: () => void;
  onConnect: () => void;
}) {
  const [loading, setLoading] = useState(true);
  const [collapsed, setCollapsed] = useState(
    () =>
      (readPreference(sidebarKey) ?? String(window.innerWidth < 760)) ===
      "true",
  );
  const [list, setList] = useState<AppSummary[]>([]);
  const [doc, setDoc] = useState<V2Doc | null>(null);
  const [source, setSource] = useState<V2Doc["source"]>(null);
  const [preview, setPreview] = useState<Preview | null>(null);
  const [json, setJson] = useState("");
  const [question, setQuestion] = useState("");
  const [messages, setMessages] = useState<Message[]>([]);
  const [mode, setMode] = useState<"studio" | "run">("studio");
  const [tab, setTab] = useState<"chat" | "json" | "history">("chat");
  const [busy, setBusy] = useState(false);
  const lock = useRef(false);
  const [error, setError] = useState("");
  const live = apps.filter((app) => app.kind === "live");
  const refreshList = async () => setList(await api.get<AppSummary[]>(base));
  useEffect(() => {
    let current = true;
    setLoading(true);
    (async () => {
      try {
        const value = await api.get<AppSummary[]>(base);
        if (!current) return;
        setList(value);
        if (
          initialId &&
          value.length &&
          !value.some((item) => item.id === initialId)
        ) {
          setError("请求的应用不存在或无权访问，请从列表选择其他应用。");
          setDoc(null);
          setMode("studio");
          return;
        }
        const recent = readPreference(recentKey);
        const id =
          value.find((item) => item.id === initialId)?.id ??
          value.find((item) => item.id === recent)?.id ??
          value[0]?.id;
        if (!id) {
          setDoc(null);
          setSource(null);
          setMode("studio");
        } else {
          const next = await api.get<V2Doc>(
            `${base}/${encodeURIComponent(id)}`,
          );
          if (!current) return;
          setDoc(next);
          setSource(next.source);
          setJson(JSON.stringify(next.spec, null, 2));
          setMode("run");
          writePreference(recentKey, next.id);
        }
      } catch (e) {
        if (current)
          setError(e instanceof Error ? e.message : "应用列表加载失败");
      } finally {
        if (current) setLoading(false);
      }
    })();
    return () => {
      current = false;
    };
  }, [initialId]);
  async function perform(action: () => Promise<void>) {
    if (lock.current) return;
    lock.current = true;
    setBusy(true);
    setError("");
    try {
      await action();
    } catch (e) {
      setError(e instanceof Error ? e.message : "操作失败，请重试");
    } finally {
      lock.current = false;
      setBusy(false);
    }
  }
  function reset() {
    setDoc(null);
    setSource(null);
    setPreview(null);
    setJson("");
    setMessages([]);
    setQuestion("");
    setMode("studio");
    setTab("chat");
    setError("");
  }
  async function open(id: string) {
    await perform(async () => {
      const next = await api.get<V2Doc>(`${base}/${encodeURIComponent(id)}`);
      setDoc(next);
      setSource(next.source);
      setPreview(null);
      setJson(JSON.stringify(next.spec, null, 2));
      setMessages([]);
      setQuestion("");
      setMode("run");
      writePreference(recentKey, next.id);
      setTab("chat");
    });
  }
  async function propose(
    input: { question: string } | { spec: Spec } | { restore: number },
  ) {
    await perform(async () => {
      const result = await api.post<Preview>(`${base}/preview`, {
        id: doc?.id ?? "",
        revision: doc?.revision ?? 0,
        dataRevision: doc?.dataRevision ?? 0,
        source: doc ? doc.source : source,
        ...("question" in input && preview ? { draft: preview.spec } : {}),
        ...input,
      });
      setPreview(result);
      setJson(JSON.stringify(result.spec, null, 2));
      if ("question" in input) {
        setMessages((prev) => [
          ...prev,
          { role: "user", text: input.question },
          { role: "assistant", text: "方案已生成，请查看变更并确认保存。" },
        ]);
        setQuestion("");
      }
    });
  }
  async function apply() {
    if (!preview) return;
    await perform(async () => {
      const next = await api.post<V2Doc>(`${base}/apply`, {
        token: preview.token,
      });
      setDoc(next);
      setSource(next.source);
      setPreview(null);
      setJson(JSON.stringify(next.spec, null, 2));
      setMode("run");
      writePreference(recentKey, next.id);
      try {
        await refreshList();
      } catch {
        setError("应用已保存，但列表刷新失败。");
      }
    });
  }
  async function save(
    table: string,
    id: string,
    values: Record<string, string>,
    archived: boolean,
  ) {
    if (!doc || lock.current) throw new Error("正在处理其他操作，请稍后重试");
    lock.current = true;
    setBusy(true);
    setError("");
    try {
      const next = await api.post<V2Doc>(`${base}/row`, {
        id: doc.id,
        revision: doc.revision,
        dataRevision: doc.dataRevision,
        table,
        rowId: id,
        values,
        archived,
      });
      setDoc(next);
    } finally {
      lock.current = false;
      setBusy(false);
    }
  }
  function previewJson() {
    try {
      const spec = JSON.parse(json) as Spec;
      void propose({ spec });
    } catch {
      setError("JSON 格式不正确，请检查后重试。");
    }
  }
  return (
    <main className="wv2">
      <div className="wv2-shell">
        <header className="wv2-top">
          <div className="wv2-brand">
            <span className="wv2-brand-icon">
              <Layers3 size={21} />
            </span>
            <div>
              <strong>个人应用</strong>
            </div>
          </div>
          <div className="wv2-topactions">
            <button
              className="wv2-ghost"
              aria-label={collapsed ? "展开侧栏" : "收起侧栏"}
              aria-expanded={!collapsed}
              onClick={() =>
                setCollapsed((old) => {
                  writePreference(sidebarKey, String(!old));
                  return !old;
                })
              }
            >
              {collapsed ? (
                <PanelLeftOpen size={16} />
              ) : (
                <PanelLeftClose size={16} />
              )}
              {collapsed ? "展开侧栏" : "收起侧栏"}
            </button>
            <button className="wv2-ghost" disabled={busy} onClick={onConnect}>
              <Database size={16} /> 数据连接
            </button>
            <button className="wv2-ghost" disabled={busy} onClick={onExit}>
              <ArrowLeft size={16} /> 数据看板
            </button>
          </div>
        </header>
        <div className={`wv2-layout ${collapsed ? "is-collapsed" : ""}`}>
          <aside className="wv2-sidebar" hidden={collapsed}>
            <div className="wv2-sidehead">
              <span>我的应用</span>
              <button
                aria-label="新建个人应用"
                disabled={busy || loading}
                onClick={reset}
              >
                <Plus size={18} />
              </button>
            </div>

            <button
              className={`wv2-new ${!doc ? "active" : ""}`}
              disabled={busy || loading}
              onClick={reset}
            >
              <Plus size={17} /> 创建新应用
            </button>
            <div className="wv2-list-label">
              应用列表 <span>{list.length}</span>
            </div>
            <nav aria-label="个人应用列表">
              {list.length === 0 && (
                <div className="wv2-list-empty">
                  还没有应用，从一个想法开始。
                </div>
              )}
              {list.map((item) => (
                <button
                  key={item.id}
                  className={`wv2-app ${doc?.id === item.id ? "active" : ""}`}
                  disabled={busy || loading}
                  onClick={() => void open(item.id)}
                >
                  <span className="wv2-app-icon">{item.title.slice(0, 1)}</span>
                  <span>{item.title}</span>
                  <ArrowRight size={14} />
                </button>
              ))}
            </nav>
          </aside>
          <section className="wv2-main">
            {error && (
              <div className="wv2-error" role="alert">
                {error}
              </div>
            )}
            {loading ? (
              <div className="wv2-loading" role="status">
                正在打开应用…
              </div>
            ) : mode === "run" && doc ? (
              <>
                <div className="wv2-runhead">
                  <div>
                    <h1>{doc.spec.title}</h1>
                  </div>
                  <button
                    className="wv2-secondary"
                    disabled={busy}
                    onClick={() => setMode("studio")}
                  >
                    <Sparkles size={16} /> 编辑应用
                  </button>
                </div>
                <V2Runtime
                  key={doc.id}
                  doc={doc}
                  save={save}
                  connect={onConnect}
                />
              </>
            ) : (
              <>
                <div className="wv2-hero">
                  <div>
                    <h1>
                      {doc ? doc.spec.title : "让你的想法，\n成为一个应用。"}
                    </h1>
                    <p>
                      {doc
                        ? "描述要调整的页面、指标或记录字段。试试“给车辆添加跟进任务”或“给车辆添加全部动作”。"
                        : "连接已有数据，或从零开始。描述你需要什么，剩下的交给 AI。"}
                    </p>
                  </div>
                  {doc && (
                    <button
                      className="wv2-secondary"
                      disabled={busy}
                      onClick={() => setMode("run")}
                    >
                      <Play size={16} /> 运行应用
                    </button>
                  )}
                </div>
                {!doc && (
                  <div className="wv2-source">
                    <div>
                      <span className="wv2-step">01 / 选择起点</span>
                      <h2>从哪里开始？</h2>
                      <p>创建后数据来源不可更改。</p>
                    </div>
                    <div className="wv2-sourcechoices">
                      <button
                        disabled={busy || !!preview}
                        className={!source ? "selected" : ""}
                        onClick={() => setSource(null)}
                      >
                        <span className="wv2-choiceicon">
                          <Plus size={19} />
                        </span>
                        <span>
                          <strong>独立创建</strong>
                          <small>从一个全新的想法开始</small>
                        </span>
                      </button>
                      <label className={source ? "selected" : ""}>
                        <span className="wv2-choiceicon">
                          <Database size={18} />
                        </span>
                        <span>
                          <strong>基于已有实时看板</strong>
                          <select
                            aria-label="选择已有实时应用"
                            disabled={busy || !!preview}
                            value={source?.id ?? ""}
                            onChange={(e) => {
                              const item = live.find(
                                (x) => x.id === e.target.value,
                              );
                              setSource(
                                item
                                  ? { id: item.id, revision: item.revision }
                                  : null,
                              );
                            }}
                          >
                            <option value="">选择实时看板</option>
                            {live.map((item) => (
                              <option key={item.id} value={item.id}>
                                {item.title}
                              </option>
                            ))}
                          </select>
                        </span>
                      </label>
                    </div>
                  </div>
                )}
                <div className="wv2-work">
                  <div className="wv2-workhead">
                    <div>
                      <span className="wv2-step">
                        {doc ? "编辑应用" : "02 / 开始创作"}
                      </span>
                      <h2>应用工作室</h2>
                    </div>
                    <div className="wv2-tabs" role="tablist">
                      <button
                        role="tab"
                        aria-selected={tab === "chat"}
                        onClick={() => setTab("chat")}
                      >
                        <Bot size={15} /> AI 对话
                      </button>
                      <button
                        role="tab"
                        aria-selected={tab === "json"}
                        onClick={() => setTab("json")}
                      >
                        <Code2 size={15} /> JSON
                      </button>
                      <button
                        role="tab"
                        aria-selected={tab === "history"}
                        onClick={() => setTab("history")}
                      >
                        <History size={15} /> 历史
                      </button>
                    </div>
                  </div>
                  {tab === "chat" && (
                    <div className="wv2-chat">
                      <div className="wv2-chat-intro">
                        <span>
                          <Sparkles size={18} />
                        </span>
                        <div>
                          <strong>你好，我是你的应用助手</strong>
                          <p>
                            {source && !doc
                              ? "输入“创建副本”，或告诉我你想如何使用已有数据。"
                              : "试着描述你的需求，例如“家庭车辆管理”。"}
                          </p>
                        </div>
                      </div>
                      {messages.map((m, i) => (
                        <div key={i} className={`wv2-message ${m.role}`}>
                          <small>{m.role === "user" ? "你" : "应用助手"}</small>
                          <p>{m.text}</p>
                        </div>
                      ))}
                      <form
                        className="wv2-compose"
                        onSubmit={(e) => {
                          e.preventDefault();
                          if (question.trim())
                            void propose({ question: question.trim() });
                        }}
                      >
                        <label htmlFor="wv2-question">告诉我你的想法</label>
                        <textarea
                          id="wv2-question"
                          value={question}
                          disabled={busy}
                          onChange={(e) => {
                            setQuestion(e.target.value);
                          }}
                          placeholder={
                            source && !doc
                              ? "例如：创建副本"
                              : "例如：创建一个家庭车辆管理应用…"
                          }
                          rows={3}
                        />
                        <div>
                          <span>
                            {preview
                              ? "继续描述可修改当前草稿，清空输入后可保存"
                              : "先预览，再决定是否保存"}
                          </span>
                          <button
                            className="wv2-primary"
                            disabled={busy || !question.trim()}
                          >
                            <Sparkles size={15} />
                            {busy ? "处理中…" : "生成预览"}
                          </button>
                        </div>
                      </form>
                    </div>
                  )}
                  {tab === "json" && (
                    <div className="wv2-json">
                      <p>直接编辑应用定义，提交后将重新校验并生成预览。</p>
                      <textarea
                        aria-label="应用定义 JSON"
                        spellCheck={false}
                        disabled={busy}
                        value={json}
                        onChange={(e) => {
                          setJson(e.target.value);
                          setPreview(null);
                        }}
                      />
                      <button
                        className="wv2-primary"
                        disabled={busy || !json.trim()}
                        onClick={previewJson}
                      >
                        <Code2 size={15} /> 重新预览
                      </button>
                    </div>
                  )}
                  {tab === "history" && (
                    <div className="wv2-history">
                      {!doc || doc.history.length === 0 ? (
                        <p>暂无历史版本。保存后的版本会显示在这里。</p>
                      ) : (
                        doc.history.map((h) => (
                          <div key={h.revision}>
                            <span className="wv2-history-dot" />
                            <div>
                              <strong>{h.title}</strong>
                              <small>版本 {h.revision}</small>
                            </div>
                            <button
                              disabled={busy}
                              onClick={() =>
                                void propose({ restore: h.revision })
                              }
                            >
                              预览恢复 <ArrowRight size={14} />
                            </button>
                          </div>
                        ))
                      )}
                    </div>
                  )}
                </div>
                {preview && (
                  <section className="wv2-preview" aria-label="变更预览">
                    <div className="wv2-previewhead">
                      <div>
                        <h2>确认你的应用</h2>
                        <p>预览不会修改已保存的内容。</p>
                      </div>
                      <button
                        aria-label="取消预览"
                        disabled={busy}
                        onClick={() => setPreview(null)}
                      >
                        <X size={19} />
                      </button>
                    </div>
                    <div className="wv2-previewtitle">
                      <span>✳</span>
                      <div>
                        <strong>{preview.spec.title}</strong>
                        <small>
                          {preview.spec.pages.length} 个页面 ·{" "}
                          {preview.spec.tables.length} 个数据表
                        </small>
                      </div>
                    </div>
                    <div className="wv2-previewgrid">
                      <div>
                        <h3>本次变更</h3>
                        {preview.changes.length ? (
                          <ul>
                            {preview.changes.map((x, i) => (
                              <li key={i}>{x}</li>
                            ))}
                          </ul>
                        ) : (
                          <p>无变更说明</p>
                        )}
                      </div>
                      <div>
                        <h3>注意事项</h3>
                        {preview.warnings.length ? (
                          <ul>
                            {preview.warnings.map((x, i) => (
                              <li key={i}>{x}</li>
                            ))}
                          </ul>
                        ) : (
                          <p>没有需要注意的事项</p>
                        )}
                      </div>
                    </div>
                    <div className="wv2-previewactions">
                      <button
                        className="wv2-secondary"
                        disabled={busy}
                        onClick={() => setPreview(null)}
                      >
                        取消
                      </button>
                      <button
                        className="wv2-secondary"
                        disabled={busy}
                        onClick={() => setTab("json")}
                      >
                        编辑 JSON
                      </button>
                      <button
                        className="wv2-primary"
                        disabled={busy || !!question.trim()}
                        onClick={() => void apply()}
                      >
                        {busy ? "保存中…" : "确认保存并运行"}
                        <ArrowRight size={16} />
                      </button>
                    </div>
                  </section>
                )}
              </>
            )}
          </section>
        </div>
      </div>
    </main>
  );
}
