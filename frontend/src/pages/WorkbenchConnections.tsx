import { useEffect, useMemo, useRef, useState } from "react";
import {
  Check,
  Code2,
  Copy,
  ExternalLink,
  FileSpreadsheet,
  Globe,
  Loader2,
  Pencil,
  Play,
  Plug,
  Plus,
  Search,
  Terminal,
  Trash2,
  Upload,
  X,
} from "lucide-react";
import { api } from "../api/client";
import type { WorkbenchApp } from "./WorkbenchPage";
import SourceProposal, { type Suggestion } from "./WorkbenchProposal";

type Connection = {
  id: string;
  label: string;
  columns: string[];
  type: string;
  online: boolean;
  skill?: string;
  managed?: boolean;
};

type Detail = Connection & {
  script?: string;
  url?: string;
  path?: string[];
  recipe?: string | null;
  server?: string;
  tool?: string;
  total?: number;
  sample?: Record<string, unknown>[];
};

type Preview = {
  id: string;
  columns: string[];
  rows: Record<string, unknown>[];
  total: number;
};

type Props = {
  apps?: WorkbenchApp[];
  onOpenApp?: (id: string) => void;
};

const base = "/workbench/connections";

const TYPE_META: Record<string, { label: string; group: string }> = {
  bash: { label: "Bash 脚本", group: "bash" },
  file: { label: "导入文件", group: "file" },
  api: { label: "外部 API", group: "api" },
  mcp: { label: "MCP", group: "mcp" },
  skill: { label: "技能", group: "mcp" },
};

function TypeIcon({ type }: { type: string }) {
  if (type === "bash") return <Terminal size={15} />;
  if (type === "file") return <FileSpreadsheet size={15} />;
  if (type === "api") return <Globe size={15} />;
  return <Plug size={15} />;
}

export default function WorkbenchConnections({ apps = [], onOpenApp }: Props) {
  const [items, setItems] = useState<Connection[]>([]);
  const [loading, setLoading] = useState(true);
  const [message, setMessage] = useState<{
    kind: "ok" | "err";
    text: string;
  } | null>(null);
  const [busy, setBusy] = useState(false);
  const [query, setQuery] = useState("");
  const [filter, setFilter] = useState("all");
  const [dragFile, setDragFile] = useState(false);
  const fileInput = useRef<HTMLInputElement>(null);

  // Per-card interactive state
  const [expandedFields, setExpandedFields] = useState<Record<string, boolean>>(
    {},
  );
  const [previews, setPreviews] = useState<Record<string, Preview>>({});
  const [details, setDetails] = useState<Record<string, Detail>>({});
  const [openDrawer, setOpenDrawer] = useState<
    Record<string, "preview" | "detail" | null>
  >({});
  const [cardBusy, setCardBusy] = useState<Record<string, string>>({});
  const [cardError, setCardError] = useState<Record<string, string>>({});
  const [renaming, setRenaming] = useState<{
    id: string;
    label: string;
  } | null>(null);
  const [copiedId, setCopiedId] = useState("");

  // Add new public API or built-in collector inline
  const [adding, setAdding] = useState<"api" | "disk" | "load" | null>(null);

  async function load() {
    setLoading(true);
    try {
      setItems(await api.get<Connection[]>(base));
    } catch (e) {
      setMessage({
        kind: "err",
        text: e instanceof Error ? e.message : String(e),
      });
    } finally {
      setLoading(false);
    }
  }

  useEffect(() => {
    void load();
  }, []);

  const usageMap = useMemo(() => {
    const map = new Map<string, { id: string; title: string }[]>();
    for (const app of apps) {
      if (app.kind !== "live") continue;
      const seen = new Set<string>();
      for (const b of app.bindings) {
        if (seen.has(b.source)) continue;
        seen.add(b.source);
        const list = map.get(b.source) ?? [];
        list.push({ id: app.id, title: app.title });
        map.set(b.source, list);
      }
    }
    return map;
  }, [apps]);

  const counts = useMemo(() => {
    const c: Record<string, number> = {
      all: items.length,
      bash: 0,
      file: 0,
      api: 0,
      mcp: 0,
    };
    for (const item of items) {
      const g = TYPE_META[item.type]?.group ?? "mcp";
      c[g] = (c[g] ?? 0) + 1;
    }
    return c;
  }, [items]);

  const filtered = useMemo(() => {
    const q = query.trim().toLowerCase();
    return items.filter((item) => {
      const g = TYPE_META[item.type]?.group ?? "mcp";
      if (filter !== "all" && g !== filter) return false;
      if (!q) return true;
      return (
        item.label.toLowerCase().includes(q) ||
        item.id.toLowerCase().includes(q) ||
        item.columns.some((col) => col.toLowerCase().includes(q))
      );
    });
  }, [items, query, filter]);

  async function upload(file: File) {
    if (!/\.(csv|xlsx)$/i.test(file.name)) {
      setMessage({ kind: "err", text: "仅支持导入 .csv 或 .xlsx 文件" });
      return;
    }
    if (file.size > 5_000_000) {
      setMessage({ kind: "err", text: "文件不能超过 5 MB" });
      return;
    }
    setBusy(true);
    setMessage(null);
    try {
      const bytes = new Uint8Array(await file.arrayBuffer());
      let binary = "";
      for (let i = 0; i < bytes.length; i += 8192)
        binary += String.fromCharCode(...bytes.subarray(i, i + 8192));
      const created = await api.post<{ label: string; total: number }>(
        `${base}/import`,
        { filename: file.name, content: btoa(binary) },
      );
      window.dispatchEvent(new Event("wb-sources"));
      await load();
      setMessage({
        kind: "ok",
        text: `已导入「${created.label}」（${created.total} 行）`,
      });
    } catch (e) {
      setMessage({
        kind: "err",
        text: e instanceof Error ? e.message : String(e),
      });
    } finally {
      setBusy(false);
    }
  }

  async function handlePreview(item: Connection, forceReload = false) {
    if (!forceReload && openDrawer[item.id] === "preview") {
      setOpenDrawer((d) => ({ ...d, [item.id]: null }));
      return;
    }
    setCardError((e) => ({ ...e, [item.id]: "" }));
    setCardBusy((b) => ({ ...b, [item.id]: "preview" }));
    try {
      const data = await api.post<Preview>(
        `${base}/${encodeURIComponent(item.id)}/preview`,
        {},
      );
      setPreviews((p) => ({ ...p, [item.id]: data }));
      setOpenDrawer((d) => ({ ...d, [item.id]: "preview" }));
    } catch (e) {
      setCardError((err) => ({
        ...err,
        [item.id]: e instanceof Error ? e.message : "试读失败",
      }));
    } finally {
      setCardBusy((b) => ({ ...b, [item.id]: "" }));
    }
  }

  async function handleDetail(item: Connection) {
    if (openDrawer[item.id] === "detail") {
      setOpenDrawer((d) => ({ ...d, [item.id]: null }));
      return;
    }
    if (details[item.id]) {
      setOpenDrawer((d) => ({ ...d, [item.id]: "detail" }));
      return;
    }
    setCardError((e) => ({ ...e, [item.id]: "" }));
    setCardBusy((b) => ({ ...b, [item.id]: "detail" }));
    try {
      const data = await api.get<Detail>(
        `${base}/${encodeURIComponent(item.id)}/detail`,
      );
      setDetails((prev) => ({ ...prev, [item.id]: data }));
      setOpenDrawer((d) => ({ ...d, [item.id]: "detail" }));
    } catch (e) {
      setCardError((err) => ({
        ...err,
        [item.id]: e instanceof Error ? e.message : "读取详情失败",
      }));
    } finally {
      setCardBusy((b) => ({ ...b, [item.id]: "" }));
    }
  }

  async function saveRename() {
    if (!renaming) return;
    const label = renaming.label.trim();
    if (!label) return;
    setCardBusy((b) => ({ ...b, [renaming.id]: "rename" }));
    setCardError((e) => ({ ...e, [renaming.id]: "" }));
    try {
      await api.patch(`${base}/${encodeURIComponent(renaming.id)}`, { label });
      window.dispatchEvent(new Event("wb-sources"));
      setRenaming(null);
      await load();
    } catch (e) {
      setCardError((err) => ({
        ...err,
        [renaming.id]: e instanceof Error ? e.message : "重命名失败",
      }));
    } finally {
      setCardBusy((b) => ({ ...b, [renaming.id]: "" }));
    }
  }

  async function handleDelete(item: Connection) {
    const usedBy = usageMap.get(item.id) ?? [];
    const warn = usedBy.length
      ? `\n\n注意：该连接正被以下看板使用：${usedBy.map((u) => `「${u.title}」`).join("、")}。删除后对应看板将无法刷新。`
      : "";
    if (!window.confirm(`确定删除数据源「${item.label}」吗？${warn}`)) return;
    setCardBusy((b) => ({ ...b, [item.id]: "delete" }));
    setCardError((e) => ({ ...e, [item.id]: "" }));
    try {
      await api.del(`${base}/${encodeURIComponent(item.id)}`);
      window.dispatchEvent(new Event("wb-sources"));
      await load();
      setMessage({ kind: "ok", text: `已删除数据源「${item.label}」` });
    } catch (e) {
      setCardError((err) => ({
        ...err,
        [item.id]: e instanceof Error ? e.message : "删除失败",
      }));
    } finally {
      setCardBusy((b) => ({ ...b, [item.id]: "" }));
    }
  }

  function makeSuggestion(mode: "api" | "disk" | "load"): Suggestion {
    if (mode === "api") {
      return {
        proposal: {
          type: "api",
          label: "公开接口数据",
          url: "",
          path: [],
          recipe: null,
        },
      };
    }
    return {
      proposal: {
        type: "bash",
        label: mode === "disk" ? "本机磁盘监控" : "本机系统负载",
        url: "",
        path: [],
        recipe: mode,
      },
      script:
        mode === "disk"
          ? "只读采集 / 分区容量与使用率（df -Pk）"
          : "只读采集 1/5/15 分钟系统平均负载（uptime）",
    };
  }

  const onlineCount = items.filter((i) => i.online).length;

  return (
    <section
      className={"wbc" + (dragFile ? " is-drag-file" : "")}
      onDragOver={(e) => {
        if (e.dataTransfer.types.includes("Files")) {
          e.preventDefault();
          setDragFile(true);
        }
      }}
      onDragLeave={(e) => {
        if (!e.currentTarget.contains(e.relatedTarget as Node)) {
          setDragFile(false);
        }
      }}
      onDrop={(e) => {
        if (e.dataTransfer.files?.length) {
          e.preventDefault();
          setDragFile(false);
          void upload(e.dataTransfer.files[0]);
        }
      }}
    >
      <div className="wbc-top">
        <div className="wbc-summary">
          <strong>
            共 {items.length} 个数据连接
            {items.length > 0 && (
              <span className="wbc-online-pill">{onlineCount} 个可用</span>
            )}
          </strong>
          <small>
            支持拖入或导入 CSV / XLSX（5 MB、5000 行、8 列以内），或在对话中通过
            AI 创建并审批业务 Bash 数据源。
          </small>
        </div>
        <div className="wbc-top-actions">
          <input
            ref={fileInput}
            type="file"
            accept=".csv,.xlsx"
            hidden
            onChange={(e) => {
              const file = e.target.files?.[0];
              e.target.value = "";
              if (file) void upload(file);
            }}
          />
          <button
            type="button"
            className="wb-primary"
            disabled={busy}
            onClick={() => fileInput.current?.click()}
          >
            {busy ? (
              <Loader2 size={14} className="wb-spin" />
            ) : (
              <Upload size={14} />
            )}
            导入 CSV / XLSX
          </button>
          <button
            type="button"
            className="wb-outline"
            disabled={busy}
            onClick={() => setAdding(adding ? null : "api")}
          >
            <Plus size={14} />
            新增 API / 采集器
          </button>
        </div>
      </div>

      {dragFile && (
        <div className="wbc-drop-banner">松开鼠标即可导入 CSV / XLSX 文件</div>
      )}

      {adding && (
        <div className="wbc-add-box">
          <div className="wbc-add-modes">
            <button
              type="button"
              aria-pressed={adding === "api"}
              onClick={() => setAdding("api")}
            >
              公开 HTTPS API
            </button>
            <button
              type="button"
              aria-pressed={adding === "disk"}
              onClick={() => setAdding("disk")}
            >
              本机磁盘监控（管理员）
            </button>
            <button
              type="button"
              aria-pressed={adding === "load"}
              onClick={() => setAdding("load")}
            >
              本机负载监控（管理员）
            </button>
          </div>
          <SourceProposal
            key={adding}
            suggestion={makeSuggestion(adding)}
            done={(_id, s) => {
              setAdding(null);
              window.dispatchEvent(new Event("wb-sources"));
              void load();
              setMessage({ kind: "ok", text: `已保存数据连接「${s.label}」` });
            }}
            cancel={() => setAdding(null)}
          />
        </div>
      )}

      {message && (
        <div
          role={message.kind === "err" ? "alert" : "status"}
          className={
            message.kind === "err" ? "wb-error wbc-banner" : "wbc-ok-banner"
          }
        >
          <span>{message.text}</span>
          <button
            type="button"
            aria-label="关闭提示"
            onClick={() => setMessage(null)}
          >
            <X size={14} />
          </button>
        </div>
      )}

      {items.length > 0 && (
        <div className="wbc-toolbar">
          <label className="wbc-search">
            <Search size={14} />
            <input
              type="search"
              placeholder="按连接名称或字段名筛选…"
              value={query}
              onChange={(e) => setQuery(e.target.value)}
            />
          </label>
          <div className="wbc-filters" role="tablist" aria-label="按类型筛选">
            {(
              [
                ["all", "全部"],
                ["bash", "Bash 脚本"],
                ["file", "导入文件"],
                ["api", "外部 API"],
                ["mcp", "MCP / 技能"],
              ] as const
            )
              .filter(([k]) => k === "all" || counts[k] > 0)
              .map(([k, text]) => (
                <button
                  key={k}
                  type="button"
                  role="tab"
                  aria-selected={filter === k}
                  onClick={() => setFilter(k)}
                >
                  {text}
                  <small>{counts[k]}</small>
                </button>
              ))}
          </div>
        </div>
      )}

      {loading ? (
        <div className="wbc-list">
          {[0, 1, 2].map((k) => (
            <div key={k} className="wbc-card">
              <div className="wb-skel wb-skel-line short" />
              <div className="wb-skel wb-skel-line" />
            </div>
          ))}
        </div>
      ) : items.length === 0 ? (
        <div className="wbc-empty">
          <Upload size={22} />
          <strong>还没有外部数据连接</strong>
          <p>
            拖入 CSV / XLSX 表格、点击上方「新增 API /
            采集器」，或在对话中让智能体帮你创建只读 Bash 业务数据源。
          </p>
        </div>
      ) : filtered.length === 0 ? (
        <div className="wbc-empty">
          <strong>没有匹配的数据连接</strong>
          <p>试试清除关键词或切换类型筛选。</p>
        </div>
      ) : (
        <div className="wbc-list">
          {filtered.map((item) => {
            const meta = TYPE_META[item.type] ?? {
              label: item.skill || item.type,
              group: "mcp",
            };
            const usedBy = usageMap.get(item.id) ?? [];
            const editable = item.type === "file" || !!item.managed;
            const isRenaming = renaming?.id === item.id;
            const drawer = openDrawer[item.id];
            const preview = previews[item.id];
            const detail = details[item.id];
            const busyKind = cardBusy[item.id];
            const err = cardError[item.id];
            const showAllCols =
              expandedFields[item.id] || item.columns.length <= 8;
            const visibleCols = showAllCols
              ? item.columns
              : item.columns.slice(0, 8);

            return (
              <article key={item.id} className="wbc-card">
                <div className="wbc-card-head">
                  <div className="wbc-card-title">
                    <span className="wbc-type-icon" aria-hidden>
                      <TypeIcon type={item.type} />
                    </span>
                    {isRenaming ? (
                      <form
                        className="wbc-rename"
                        onSubmit={(e) => {
                          e.preventDefault();
                          void saveRename();
                        }}
                      >
                        <input
                          autoFocus
                          maxLength={80}
                          value={renaming.label}
                          onChange={(e) =>
                            setRenaming({ ...renaming, label: e.target.value })
                          }
                        />
                        <button
                          type="submit"
                          className="wb-primary"
                          disabled={!!busyKind || !renaming.label.trim()}
                        >
                          <Check size={13} />
                        </button>
                        <button
                          type="button"
                          onClick={() => setRenaming(null)}
                        >
                          <X size={13} />
                        </button>
                      </form>
                    ) : (
                      <>
                        <strong>{item.label}</strong>
                        <span className="wbc-badge">{meta.label}</span>
                        <span
                          className={
                            "wbc-status " +
                            (item.online ? "is-online" : "is-offline")
                          }
                        >
                          {item.online ? "可用" : "不可用"}
                        </span>
                      </>
                    )}
                  </div>
                  <div className="wbc-card-actions">
                    <button
                      type="button"
                      className={drawer === "preview" ? "is-active" : ""}
                      disabled={!item.online || !!busyKind}
                      onClick={() => void handlePreview(item)}
                      title="试读数据源并预览前 10 条记录"
                    >
                      {busyKind === "preview" ? (
                        <Loader2 size={13} className="wb-spin" />
                      ) : (
                        <Play size={13} />
                      )}
                      <span>
                        {drawer === "preview" ? "收起预览" : "预览数据"}
                      </span>
                    </button>
                    <button
                      type="button"
                      className={drawer === "detail" ? "is-active" : ""}
                      disabled={!!busyKind}
                      onClick={() => void handleDetail(item)}
                      title="查看数据源配置与脚本"
                    >
                      {busyKind === "detail" ? (
                        <Loader2 size={13} className="wb-spin" />
                      ) : (
                        <Code2 size={13} />
                      )}
                      <span>{drawer === "detail" ? "收起详情" : "详情"}</span>
                    </button>
                    {editable && !isRenaming && (
                      <button
                        type="button"
                        disabled={!!busyKind}
                        onClick={() =>
                          setRenaming({ id: item.id, label: item.label })
                        }
                        title="重命名数据源"
                        aria-label={`重命名 ${item.label}`}
                      >
                        <Pencil size={13} />
                      </button>
                    )}
                    {editable && (
                      <button
                        type="button"
                        className="wb-danger"
                        disabled={!!busyKind}
                        onClick={() => void handleDelete(item)}
                        title="删除数据源"
                        aria-label={`删除 ${item.label}`}
                      >
                        <Trash2 size={13} />
                      </button>
                    )}
                  </div>
                </div>

                {usedBy.length > 0 && (
                  <div className="wbc-used">
                    <span>已用于看板：</span>
                    {usedBy.map((u) => (
                      <button
                        key={u.id}
                        type="button"
                        className="wbc-used-chip"
                        onClick={() => onOpenApp?.(u.id)}
                      >
                        {u.title}
                        <ExternalLink size={11} />
                      </button>
                    ))}
                  </div>
                )}

                <div className="wbc-cols">
                  <span className="wbc-cols-label">
                    字段 ({item.columns.length})
                  </span>
                  {visibleCols.map((col) => (
                    <code key={col} className="wbc-col-pill">
                      {col}
                    </code>
                  ))}
                  {item.columns.length > 8 && (
                    <button
                      type="button"
                      className="wbc-cols-toggle"
                      onClick={() =>
                        setExpandedFields((prev) => ({
                          ...prev,
                          [item.id]: !prev[item.id],
                        }))
                      }
                    >
                      {showAllCols
                        ? "收起"
                        : `+${item.columns.length - 8} 展开`}
                    </button>
                  )}
                </div>

                {err && (
                  <p role="alert" className="wb-error wbc-card-error">
                    {err}
                  </p>
                )}

                {drawer === "detail" && detail && (
                  <div className="wbc-drawer">
                    <div className="wbc-drawer-head">
                      <span>连接详情 · ID: {item.id}</span>
                      {detail.script && (
                        <button
                          type="button"
                          onClick={() => {
                            void navigator.clipboard?.writeText(
                              detail.script || "",
                            );
                            setCopiedId(item.id);
                            setTimeout(() => setCopiedId(""), 1500);
                          }}
                        >
                          {copiedId === item.id ? (
                            <>
                              <Check size={12} /> 已复制
                            </>
                          ) : (
                            <>
                              <Copy size={12} /> 复制脚本
                            </>
                          )}
                        </button>
                      )}
                    </div>
                    <dl className="wbc-meta-grid">
                      {detail.url && (
                        <>
                          <dt>接口地址</dt>
                          <dd>{detail.url}</dd>
                        </>
                      )}
                      {detail.path && detail.path.length > 0 && (
                        <>
                          <dt>JSON 路径</dt>
                          <dd>{detail.path.join(" . ")}</dd>
                        </>
                      )}
                      {detail.server && (
                        <>
                          <dt>MCP 工具</dt>
                          <dd>
                            {detail.server} / {detail.tool}
                          </dd>
                        </>
                      )}
                      {typeof detail.total === "number" && (
                        <>
                          <dt>已保存记录</dt>
                          <dd>{detail.total} 行</dd>
                        </>
                      )}
                    </dl>
                    {detail.script && (
                      <pre className="wbc-script">{detail.script}</pre>
                    )}
                    {!detail.script &&
                      !detail.url &&
                      !detail.server &&
                      typeof detail.total !== "number" && (
                        <small>
                          该连接为管理员预置或仅限管理员查看脚本文本。
                        </small>
                      )}
                  </div>
                )}

                {drawer === "preview" && preview && (
                  <div className="wbc-drawer">
                    <div className="wbc-drawer-head">
                      <span>
                        试读结果：共 {preview.total} 条记录（展示前{" "}
                        {preview.rows.length} 条）
                      </span>
                      <button
                        type="button"
                        disabled={!!busyKind}
                        onClick={() => void handlePreview(item, true)}
                      >
                        重新试读
                      </button>
                    </div>
                    {preview.rows.length === 0 ? (
                      <small>数据源当前返回 0 条记录。</small>
                    ) : (
                      <div className="wbc-table-wrap">
                        <table>
                          <thead>
                            <tr>
                              {preview.columns.map((c) => (
                                <th key={c}>{c}</th>
                              ))}
                            </tr>
                          </thead>
                          <tbody>
                            {preview.rows.map((row, idx) => (
                              <tr key={idx}>
                                {preview.columns.map((c) => (
                                  <td key={c}>
                                    {row[c] === null || row[c] === undefined
                                      ? "—"
                                      : String(row[c])}
                                  </td>
                                ))}
                              </tr>
                            ))}
                          </tbody>
                        </table>
                      </div>
                    )}
                  </div>
                )}
              </article>
            );
          })}
        </div>
      )}
    </section>
  );
}
