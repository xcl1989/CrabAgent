import { ManagementHeader } from "./ManagementHeader";
import { ListSearch } from "./ListSearch";
import MemoryHealth from "../components/MemoryHealth";
import MemoryHistory from "../components/MemoryHistory";
import { ApiError } from "../api/client";
import MemoryPreview from "../components/MemoryPreview";
import { memoryGroup } from "../lib/memoryKind";
import { useTranslation } from "react-i18next";
import { useState, useEffect, useCallback, useRef } from "react";
import {
  Library, ShieldCheck,
  FolderOpen,
  Lightbulb,
  User,
  Plus,
  Trash2,
  Pencil,
  Check,
  Brain,
  Loader2,
  ChevronDown,
  AlertTriangle,
} from "lucide-react";
import {
  listMemories,
  listMemoryArchives,
  getMemoryQualityReport,
  type MemoryQualityReport,
  type QualityFinding,
  consolidateMemories,
  getMemoryConsolidationStatus,
  type MemoryConsolidationStatus,
  listArchivedMemories,
  restoreArchivedMemory,
  createMemory,
  updateMemory,
  reviseMemory,
  setAutomaticRecall,
  deleteMemoryEntry,
  getProjectMemory,
  listAgentProfiles,
  type MemoryEntry,
  type ProjectMemoryData,
} from "../api/agents";
import { listWorkspaces, type WorkspaceInfo } from "../api/sessions";
import { Button, Input, Modal, EmptyState, toast } from "../components/ui";
import { cn } from "../lib/cn";
import FloatingMenu from "../components/ui/FloatingMenu";

type MemoryTab = "all" | "project" | "agent_lesson" | "user_preference" | "review";

const TAB_ICONS = { all: Library, project: FolderOpen, agent_lesson: Lightbulb, user_preference: User, review: ShieldCheck };

const TAB_KEYS: Record<MemoryTab, string> = {
  all: "全部记忆",
  project: "memory.teamKnowledge",
  agent_lesson: "memory.lessons",
  user_preference: "memory.preferences",
  review: "memory.review",
};

const CREATE_TYPES: Record<MemoryTab, string> = {
  all: "team",
  project: "team",
  agent_lesson: "agent_lesson",
  user_preference: "user_preference",
  review: "team",
};

function formatDate(iso: string): string {
  if (!iso) return "";
  try {
    const d = new Date(iso);
    const mm = String(d.getMonth() + 1).padStart(2, "0");
    const dd = String(d.getDate()).padStart(2, "0");
    return `${mm}-${dd}`;
  } catch {
    return iso.slice(5, 10);
  }
}

const ISSUE_LABELS: Record<string, string> = {
  assistant_behaviour: "助手行为",
  conditional_rule: "条件规则",
  random_key: "随机 key",
  lesson_overflow: "报告阈值外",
};

function QualityRow({ finding, onDelete }: { finding: QualityFinding; onDelete: (entry: MemoryEntry) => void }) {
  return (
    <div className="rounded-lg border border-[var(--border)] p-3">
      <div className="flex items-start justify-between gap-3">
        <div className="min-w-0 flex-1">
          <div className="flex flex-wrap items-center gap-1.5">
            <span className="break-all text-xs font-semibold text-[var(--text-primary)]">{finding.key}</span>
            {finding.agent_name && <span className="text-[10px] text-[var(--text-tertiary)]">{finding.agent_name}</span>}
            {finding.paused && <span className="text-xs text-[var(--text-secondary)]">已暂停</span>}
            {finding.issues.map((issue) => (
              <span key={issue} className="rounded bg-[var(--bg-tertiary)] px-1.5 py-0.5 text-[10px] text-[var(--text-secondary)]">
                {ISSUE_LABELS[issue] || issue}
              </span>
            ))}
          </div>
          <p className="mt-1.5 whitespace-pre-wrap text-xs text-[var(--text-secondary)]">{finding.content}</p>
          {finding.nearest && (
            <p className="mt-1.5 text-[11px] text-[var(--text-tertiary)]">
              近似：{finding.nearest.key}（相似度 {finding.nearest.similarity}{finding.nearest.duplicate ? "，疑似重复" : ""}）
            </p>
          )}
        </div>
        <Button variant="ghost" size="xs" onClick={() => onDelete({
          id: finding.id, key: finding.key, content: finding.content, memory_type: "", agent_name: finding.agent_name || "",
          category: finding.category, importance: finding.importance, confidence: 1, access_count: 0, updated_at: finding.created_at,
        })}>
          <Trash2 size={13} />
        </Button>
      </div>
    </div>
  );
}

export default function MemoryPage() {
  const { t } = useTranslation();
  const [tab, setTab] = useState<MemoryTab>("all");
  const review = tab === "review";
  const [pageSize, setPageSize] = useState(60);
  const [pausedOnly, setPausedOnly] = useState(false);
  const [changing, setChanging] = useState<number | null>(null);
  const [entries, setEntries] = useState<MemoryEntry[]>([]);
  const [loading, setLoading] = useState(false);
  const [loadError, setLoadError] = useState(false);
  const [archives, setArchives] = useState<{ name: string; count: number }[]>([]);
  const [archiveName, setArchiveName] = useState("");
  const [archiveEntries, setArchiveEntries] = useState<{ id: number; key: string; content: string }[]>([]);
  const [consolidation, setConsolidation] = useState<MemoryConsolidationStatus | null>(null);
  const [starting, setStarting] = useState(false);
  const [statusError, setStatusError] = useState(false);
  const previousStatus = useRef<string | undefined>(undefined);
  const [preview, setPreview] = useState(false);
  const [showArchives, setShowArchives] = useState(false);
  const [deleteTarget, setDeleteTarget] = useState<MemoryEntry | null>(null);
  const [quality, setQuality] = useState<MemoryQualityReport | null>(null);
  const [qualityLoading, setQualityLoading] = useState(false);
  const requestId = useRef(0);
  const [search, setSearch] = useState(() => new URLSearchParams(window.location.hash.split("?")[1] || window.location.search).get("key") || "");
  const [scopeFilter, setScopeFilter] = useState("");
  const [sortBy, setSortBy] = useState("updated");
  const [expanded, setExpanded] = useState<Set<number>>(new Set());
  const [agentFilter, setAgentFilter] = useState("");

  // Project memory specific
  const [workspaces, setWorkspaces] = useState<WorkspaceInfo[]>([]);
  const [selectedWorkspace, setSelectedWorkspace] = useState("");
  const [projectMemory, setProjectMemory] = useState<ProjectMemoryData | null>(null);
  const [wsOpen, setWsOpen] = useState(false);
  const wsAnchorRef = useRef<HTMLDivElement>(null);
  const wsPanelRef = useRef<HTMLDivElement>(null);
  // 工作区下拉通过 portal 渲染，外点关闭需同时排除锚点和浮层。
  useEffect(() => {
    if (!wsOpen) return;
    const onDown = (e: PointerEvent) => {
      const target = e.target as Node;
      if (!wsAnchorRef.current?.contains(target) && !wsPanelRef.current?.contains(target)) {
        setWsOpen(false);
      }
    };
    document.addEventListener("pointerdown", onDown, true);
    return () => document.removeEventListener("pointerdown", onDown, true);
  }, [wsOpen]);

  // Agent filter
  const [allAgentNames, setAllAgentNames] = useState<string[]>([]);

  // CRUD modals
  const [historyEntry, setHistoryEntry] = useState<MemoryEntry | null>(null);
  const [editingEntry, setEditingEntry] = useState<MemoryEntry | null>(null);
  const [editContent, setEditContent] = useState("");
  const [showCreate, setShowCreate] = useState(false);
  const [createForm, setCreateForm] = useState({ key: "", content: "", category: "" });

  const fetchEntries = useCallback(async () => {
    if (review) return;
    const id = ++requestId.current;
    setLoading(true);
    setLoadError(false);
    try {
      // Fetch every page so counts, filtering and sorting cover the complete library.
      const items: MemoryEntry[] = [];
      for (let offset = 0; ; offset += 500) {
        const page = await listMemories({ limit: 500, offset });
        if (id !== requestId.current) return;
        if (offset && page.length && items[0]?.id === page[0].id) break; // legacy server without offset
        items.push(...page);
        if (page.length < 500) break;
      }
      if (id === requestId.current) setEntries([...new Map(items.map(item => [item.id, item])).values()]);
    } catch {
      if (id === requestId.current) setLoadError(true);
    } finally {
      if (id === requestId.current) setLoading(false);
    }
  }, [review]);

  const qualityId = useRef(0);
  const loadQuality = useCallback(async () => {
    const id = ++qualityId.current;
    setQualityLoading(true);
    try {
      const report = await getMemoryQualityReport();
      if (id === qualityId.current) setQuality(report);
    } catch {
      if (id === qualityId.current) toast.error("无法加载质量报告");
    } finally {
      if (id === qualityId.current) setQualityLoading(false);
    }
  }, []);

  useEffect(() => {
    if (review) {
      ++requestId.current;
      void loadQuality();
      return () => { ++qualityId.current; };
    }
    const timer = setTimeout(fetchEntries, 250);
    return () => { clearTimeout(timer); ++requestId.current; };
  }, [fetchEntries, review, loadQuality]);

  const fetchEntriesRef = useRef(fetchEntries);
  fetchEntriesRef.current = fetchEntries;

  useEffect(() => {
    let stopped = false;
    let timer: ReturnType<typeof setTimeout> | undefined;
    const poll = async () => {
      if (stopped) return;
      if (document.visibilityState === "hidden") {
        timer = setTimeout(poll, 10000);
        return;
      }
      let nextDelay = 15000;
      try {
        const next = await getMemoryConsolidationStatus();
        if (stopped) return;
        if (previousStatus.current === "running" && next.status === "completed") {
          void fetchEntriesRef.current();
        }
        previousStatus.current = next.status;
        setConsolidation(next);
        setStatusError(false);
        nextDelay = next.status === "running" ? 2000 : 30000;
      } catch {
        if (!stopped) setStatusError(true);
        nextDelay = 15000;
      }
      if (!stopped) timer = setTimeout(poll, nextDelay);
    };
    void poll();
    return () => { stopped = true; if (timer) clearTimeout(timer); };
  }, []);

  // Load workspaces, project memory, and agent names
  useEffect(() => {
    (async () => {
      try {
        const [wsList, profiles] = await Promise.all([
          listWorkspaces(),
          listAgentProfiles().catch(() => []),
        ]);
        setAllAgentNames(profiles.map((p) => p.name).filter(Boolean));

        setWorkspaces(wsList);
        if (wsList.length > 0) {
          const sorted = [...wsList].sort((a, b) => {
            if (!a.last_active) return 1;
            if (!b.last_active) return -1;
            return b.last_active.localeCompare(a.last_active);
          });
          setSelectedWorkspace(sorted[0].workspace);
          const pm = await getProjectMemory(sorted[0].workspace);
          if (pm) setProjectMemory(pm);
        }
      } catch {}
    })();
  }, []);

  const handleSwitchWorkspace = async (ws: string) => {
    setSelectedWorkspace(ws);
    setWsOpen(false);
    setProjectMemory(null);
    if (!ws) return;
    try {
      const pm = await getProjectMemory(ws);
      if (pm) setProjectMemory(pm);
    } catch {}
  };

  const handleDelete = async (entry: MemoryEntry) => {
    try {
      await deleteMemoryEntry(entry.key, entry.id);
      setDeleteTarget(null);
      toast.success(t("memory.deleted"));
      if (tab === "review") loadQuality(); else fetchEntries();
    } catch {
      toast.error(t("memory.deleteFailed"));
    }
  };

  const handleEdit = async () => {
    if (!editingEntry) return;
    try {
      if (editingEntry.memory_uid) await reviseMemory(editingEntry, { content: editContent });
      else await updateMemory(editingEntry.key, editContent, undefined, editingEntry.id);
      toast.success(t("memory.memoryUpdated"));
      setEditingEntry(null);
      fetchEntries();
    } catch (err) {
      if (err instanceof ApiError && err.status === 409) {
        toast.error("记忆已变化，请复制草稿并重新打开编辑。未覆盖新版本。");
        void fetchEntries();
        return;
      }
      toast.error(t("memory.failedUpdate"));
    }
  };

  const handleCreate = async () => {
    if (tab === "agent_lesson" && !selectedWorkspace) { toast.error("请先在团队知识页选择工作区"); return; }
    if (!createForm.key || !createForm.content) {
      toast.error(t("memory.keyContentRequired"));
      return;
    }
    try {
      await createMemory({
        memory_type: CREATE_TYPES[tab] || "team",
        agent_name: tab === "user_preference" ? "" : (tab === "agent_lesson" && agentFilter) || "default",
        category: createForm.category || "general",
        key: createForm.key,
        content: createForm.content,
        importance: 0.5,
        scope: tab === "project" ? (selectedWorkspace ? "workspace" : "global") : tab === "agent_lesson" ? "agent" : "global",
        workspace_path: tab === "project" || tab === "agent_lesson" ? selectedWorkspace : "",
        recall_policy: "query_only",
      });
      toast.success(t("memory.memoryCreated"));
      setShowCreate(false);
      setCreateForm({ key: "", content: "", category: "" });
      fetchEntries();
    } catch {
      toast.error(t("memory.failedCreate"));
    }
  };

  // Agent names for filter (from agent profiles, not from current results)
  const displayAgentNames = allAgentNames;
  const query = search.trim().toLocaleLowerCase();
  const scopeOf = (e: MemoryEntry) => e.scope || (e.workspace_path ? "workspace" : "global");
  const filtered = entries.filter(e => (!pausedOnly || e.recall_policy === "manual") && (!scopeFilter || scopeOf(e) === scopeFilter) &&
    (!query || [e.key, e.category, e.summary, e.content, e.agent_name].some(v => v?.toLocaleLowerCase().includes(query))));
  const lists = {
    all: filtered,
    project: filtered.filter(e => memoryGroup(e) === "project" && (!selectedWorkspace || e.workspace_path === selectedWorkspace)),
    agent_lesson: filtered.filter(e => memoryGroup(e) === "agent_lesson" && (!agentFilter || e.agent_name === agentFilter)),
    user_preference: filtered.filter(e => memoryGroup(e) === "user_preference"),
    review: [],
  };
  const visibleEntries = lists[tab].sort((a, b) => {
    if (query) {
      const exact = Number(b.key.toLocaleLowerCase() === query) - Number(a.key.toLocaleLowerCase() === query);
      if (exact) return exact;
    }
    if (sortBy === "importance") return b.importance - a.importance;
    if (sortBy === "access") return b.access_count - a.access_count;
    return (b.updated_at || "").localeCompare(a.updated_at || "");
  });
  useEffect(() => setPageSize(60), [pausedOnly, query, tab, scopeFilter, selectedWorkspace, sortBy, agentFilter]);

  const shown = visibleEntries.slice(0, pageSize);
  const unfolded = shown.every(entry => expanded.has(entry.id));
  const filteredView = query || scopeFilter || pausedOnly || (tab === "agent_lesson" && agentFilter);
  const resetView = () => {
    setSearch(""); setAgentFilter(""); setPausedOnly(false); setScopeFilter(""); setSortBy("updated");
  };

  async function toggleRecall(entry: MemoryEntry) {
    const enable = entry.recall_policy === "manual";
    setChanging(entry.id);
    try {
      await setAutomaticRecall(entry, enable);
      await fetchEntries();
      toast.success(enable ? "已恢复自动召回" : "已暂停自动召回，记忆仍保留在库中");
    } catch { toast.error("无法修改召回设置"); }
    finally { setChanging(null); }
  }

  return (
    <div className="h-full flex flex-col overflow-auto bg-[var(--bg-primary)] text-[var(--text-primary)]">
      {/* Header */}
      <ManagementHeader title={t("memory.title")} icon={<Brain size={18} />}>
        <span className="text-xs text-[var(--text-tertiary)]" role="status">
          {statusError ? "无法获取整理状态，将自动重试" : consolidation?.status === "running" ?
            `整理中：${({ starting: "准备", configuring: "配置", embedding: "分析记忆", matching: "匹配候选", deciding: "模型判断", merging: "保存结果" } as Record<string, string>)[consolidation.progress?.stage || ""] || "处理中"}${consolidation.progress?.total ? ` ${consolidation.progress.completed || 0}/${consolidation.progress.total}` : ""}（可切换页面）` :
            consolidation?.status === "completed" ? `上次整理：${consolidation.result?.candidates || 0} 组候选，合并 ${consolidation.result?.merged || 0} 组；范围为全部记忆${consolidation.result?.recall_incomplete ? "（候选扫描未覆盖全部记录）" : ""}` :
            consolidation?.status === "failed" ? `整理未完成：${consolidation.result?.reason || "未知错误"}` : "整理范围：全部记忆"}
        </span>
        <Button variant="brand" size="xs" onClick={() => setPreview(true)}>召回试查</Button>
        <Button variant="ghost" size="xs" disabled={!consolidation || statusError || starting || consolidation.status === "running"} onClick={async () => {
          setStarting(true);
          try {
            const job = await consolidateMemories();
            previousStatus.current = job.status;
            setConsolidation(job);
          } catch { toast.error("启动语义整理失败，请重试"); }
          finally { setStarting(false); }
        }}>{consolidation?.status === "running" ? "正在语义整理…" : "语义整理"}</Button>
        <Button variant="ghost" size="xs" onClick={async () => {
          try { setArchives(await listMemoryArchives()); setArchiveName(""); setArchiveEntries([]); setShowArchives(true); }
          catch { toast.error("无法加载记忆归档"); }
        }}>归档与恢复</Button>
      </ManagementHeader>

      {historyEntry && <MemoryHistory entry={historyEntry} entries={entries} close={() => setHistoryEntry(null)} refresh={() => void fetchEntries()} />}
      {preview && <MemoryPreview agents={allAgentNames} workspaces={workspaces.map(w => w.workspace)}
        initialWorkspace={selectedWorkspace} close={() => setPreview(false)} inspect={(item) => {
          setPreview(false);
          setTab("all");
          setScopeFilter("");
          setPausedOnly(false);
          setExpanded(new Set([item.id]));
          setSearch(item.key);
        }} />}

      <div className="flex flex-1 flex-col lg:min-h-0 lg:flex-row">
        <nav aria-label="记忆分类" className="flex shrink-0 gap-1 overflow-x-auto border-[var(--border-subtle)] bg-[var(--bg-secondary)] p-3 lg:w-56 lg:flex-col lg:border-r lg:pt-4">
          {(Object.keys(TAB_KEYS) as MemoryTab[]).map(tabId => {
            const Icon = TAB_ICONS[tabId];
            return <button key={tabId} aria-pressed={tab === tabId} onClick={() => setTab(tabId)}
              className="flex shrink-0 items-center gap-2 rounded-lg border border-transparent px-3 py-2 text-left text-sm text-[var(--text-secondary)] hover:bg-[var(--bg-tertiary)]/70 aria-pressed:border-[var(--border-subtle)] aria-pressed:bg-[var(--bg-elevated)] aria-pressed:font-medium aria-pressed:text-[var(--text-primary)] aria-pressed:shadow-[var(--shadow-sm)] transition-all">
              <Icon size={15} className="shrink-0" />{tabId === "all" ? "全部记忆" : t(TAB_KEYS[tabId])}
              {tabId !== "review" && <span className="ml-auto text-xs tabular-nums text-[var(--text-tertiary)]">{lists[tabId].length}</span>}
            </button>;
          })}
          <div className="mt-auto hidden border-t border-[var(--border)] px-3 py-4 text-xs text-[var(--text-secondary)] lg:block">
            全库 {entries.length} 条 · 暂停 {entries.filter(e => e.recall_policy === "manual").length} 条
          </div>
        </nav>
        <main className="flex min-w-0 flex-1 flex-col pt-4 lg:overflow-auto">
      {/* Project Memory Tab: Workspace selector + tech stack (fixed) */}
      {tab === "project" && (
        <div className="px-5 pb-3">
          {workspaces.length > 0 && (
            <div className="relative mb-3" ref={wsAnchorRef}>
              <button
                onClick={() => setWsOpen((o) => !o)}
                className="flex items-center gap-2 w-full max-w-xs px-3 py-1.5 rounded-lg text-xs text-left border border-[var(--border)] bg-[var(--bg-tertiary)] text-[var(--text-primary)] hover:border-[var(--border-strong)] transition-colors"
              >
                <FolderOpen size={12} className="text-[var(--text-tertiary)] shrink-0" />
                <span className="flex-1 truncate">
                  {selectedWorkspace
                    ? selectedWorkspace.split("/").slice(-2).join("/")
                    : "所有工作区"}
                </span>
                <ChevronDown
                  size={12}
                  className={cn("text-[var(--text-tertiary)] transition-transform", wsOpen && "rotate-180")}
                />
              </button>
              {wsOpen && (
                <FloatingMenu
                  open={wsOpen}
                  anchorRef={wsAnchorRef}
                  menuRef={wsPanelRef}
                  placement="bottom-start"
                  gap={4}
                  className="rounded-lg border border-[var(--border)] bg-[var(--bg-secondary)] shadow-[var(--shadow-lg)] max-h-48 overflow-auto max-w-xs"
                >
                  <button onClick={() => handleSwitchWorkspace("")} className="w-full px-3 py-2 text-left text-xs text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)]">所有工作区</button>
                  {workspaces.map((ws) => (
                    <button
                      key={ws.workspace}
                      onClick={() => handleSwitchWorkspace(ws.workspace)}
                      className={cn(
                        "w-full flex items-center gap-2 px-3 py-2 text-xs text-left transition-colors",
                        ws.workspace === selectedWorkspace
                          ? "bg-[var(--brand-bg)] text-[var(--brand)]"
                          : "text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)]",
                      )}
                    >
                      <span className="flex-1 truncate">
                        {ws.workspace.split("/").slice(-2).join("/")}
                      </span>
                    </button>
                  ))}
                </FloatingMenu>
              )}
            </div>
          )}
          {projectMemory && selectedWorkspace && <details className="text-xs text-[var(--text-tertiary)]">
          <summary className="cursor-pointer mb-2">项目资料</summary>
          {(projectMemory?.tech_stack?.length ?? 0) > 0 && (
            <div className="flex items-center gap-2 mb-2">
              <span className="text-xs text-[var(--text-tertiary)] font-medium">技术栈：</span>
              <div className="flex flex-wrap gap-1.5">
                {projectMemory?.tech_stack!.map((t) => (
                  <span key={t} className="px-2 py-0.5 rounded-md text-[11px] font-mono font-medium bg-[var(--bg-tertiary)] text-[var(--text-secondary)]">
                    {t}
                  </span>
                ))}
              </div>
            </div>
          )}
          {projectMemory?.last_active && (
            <div className="text-xs text-[var(--text-tertiary)] mb-2">
              最后活跃： {projectMemory?.last_active}
            </div>
          )}
          </details>}
        </div>
      )}

      {tab !== "review" && <>
      {/* Search + Filter bar (fixed) */}
      <div className="flex flex-wrap items-center gap-2 px-5 pb-3">
        <div className="flex-1 min-w-[12rem] max-w-xl">
          <ListSearch label="搜索记忆内容、键、分类或 Agent" placeholder={t("memory.searchPlaceholder")} value={search} onChange={setSearch} />
        </div>

        {tab === "agent_lesson" && displayAgentNames.length > 0 && (
          <select
            value={agentFilter}
            onChange={(e) => setAgentFilter(e.target.value)}
            className="h-8 px-2 rounded-lg text-xs border border-[var(--border)] bg-[var(--bg-tertiary)] text-[var(--text-primary)] outline-none focus:border-[var(--brand)]"
          >
            <option value="">{t("memory.allAgents")}</option>
            {displayAgentNames.map((name) => (
              <option key={name} value={name}>{name}</option>
            ))}
          </select>
        )}

        <select aria-label="记忆范围" value={scopeFilter} onChange={(e) => setScopeFilter(e.target.value)} className="h-8 rounded-lg border border-[var(--border)] bg-[var(--bg-tertiary)] px-2 text-xs text-[var(--text-primary)]">
          <option value="">全部范围</option><option value="global">全局</option><option value="workspace">工作区</option><option value="agent">Agent</option>
        </select>
        <select aria-label="排序" value={sortBy} onChange={(e) => setSortBy(e.target.value)} className="h-8 rounded-lg border border-[var(--border)] bg-[var(--bg-tertiary)] px-2 text-xs text-[var(--text-primary)]">
          <option value="updated">最近更新</option><option value="importance">重要程度</option><option value="access">访问次数</option>
        </select>
        <label className="flex items-center gap-1.5 text-xs text-[var(--text-secondary)]">
          <input type="checkbox" checked={pausedOnly} onChange={e => setPausedOnly(e.target.checked)} className="accent-[var(--brand)]" />仅看已暂停
        </label>
        <Button variant="ghost" size="xs" onClick={() => setShowCreate(true)}>
          <Plus size={13} /> {t("memory.add")}
        </Button>
      </div>

      {!loading && !loadError && <div className="flex flex-wrap items-center gap-3 px-5 pb-2 text-xs text-[var(--text-secondary)]">
        <span role="status" className="tabular-nums">{t("memory.matches", { count: visibleEntries.length })}</span>
        {(filteredView || sortBy !== "updated") && <button className="text-[var(--brand)] hover:underline" onClick={resetView}>{t("common.resetView")}</button>}
        {shown.length > 0 && <button className="ml-auto hover:text-[var(--brand)]" onClick={() => setExpanded(old => {
          const next = new Set(old);
          for (const item of shown) { if (unfolded) next.delete(item.id); else next.add(item.id); }
          return next;
        })}>{t(unfolded ? "memory.fold" : "memory.unfold")}</button>}
      </div>}
      </>}

      {/* Memory list (scrollable) */}
      {tab !== "review" && <div key={[tab, search, pausedOnly, scopeFilter, selectedWorkspace, sortBy, agentFilter].join(":")} className="flex-1 min-h-52 overflow-y-auto px-3 sm:px-5 pb-5">

        {/* Memory list */}
        {loading ? (
          <div className="flex items-center justify-center py-16">
            <Loader2 size={20} className="animate-spin text-[var(--text-tertiary)]" />
          </div>
        ) : loadError ? (
          <div className="py-12 text-center text-sm text-[var(--text-secondary)]">加载失败 <button className="text-[var(--brand)] underline" onClick={fetchEntries}>重试</button></div>
        ) : visibleEntries.length === 0 ? (
          <EmptyState
            icon={<Brain size={28} className="text-[var(--text-tertiary)]" />}
            title={filteredView ? t("memory.noMatching") : t("memory.noMemoriesYet")}
            description={
              filteredView
                ? t("memory.tryDifferent")
                : tab === "project"
                  ? t("memory.startWorking")
                  : tab === "agent_lesson"
                    ? t("memory.agentLessonsAuto")
                    : t("memory.userPrefsLearned")
            }
          />
        ) : (
          <div className="mx-auto max-w-6xl divide-y divide-[var(--border)] rounded-xl border border-[var(--border)] bg-[var(--bg-secondary)]">
            {shown.map((entry) => {
              const open = expanded.has(entry.id);
              const paused = entry.recall_policy === "manual";
              const label = { user_preference: t("chat.memoryKind.preference"), agent_lesson: t("chat.memoryKind.lesson"), project: t("chat.memoryKind.knowledge") }[memoryGroup(entry)];
              const scope = scopeOf(entry);
              return (
              <div key={entry.id} className={cn("flex items-start gap-2 sm:gap-4 px-3 sm:px-5 py-4", open ? "bg-[var(--brand-bg)]" : "hover:bg-[var(--bg-tertiary)]/40")}>
                <div className="flex-1 min-w-0">
                  <button type="button" aria-expanded={open} onClick={() => setExpanded(old => {
                    const next = new Set(old);
                    if (open) next.delete(entry.id); else next.add(entry.id);
                    return next;
                  })} className="flex w-full items-start gap-2 text-left text-sm leading-relaxed text-[var(--text-primary)]">
                    <ChevronDown size={14} className={cn("mt-1 shrink-0 text-[var(--text-tertiary)] transition-transform", !open && "-rotate-90")} />
                    <span className="line-clamp-2 break-words [overflow-wrap:anywhere]">{entry.summary?.trim() || entry.content}</span>
                  </button>
                  <div className="ml-[22px] mt-1.5 flex flex-wrap items-center gap-x-3 gap-y-1 text-[11px] text-[var(--text-tertiary)]">
                    <span className="font-medium text-[var(--brand)]">{label}</span>
                    <span title={entry.workspace_path} className="truncate max-w-52">{scope === "workspace" ? entry.workspace_path?.split("/").pop() || "工作区" : scope === "agent" ? "Agent" : "全局"}</span>
                    {entry.agent_name && <span>@{entry.agent_name}</span>}
                    <span>{formatDate(entry.updated_at)}</span>
                    <span>访问 {entry.access_count || 0} 次</span>
                    {Number.isFinite(entry.importance) && <span className="inline-flex items-center gap-1.5 tabular-nums" title="记忆重要度">
                      <span className="h-1 w-10 overflow-hidden rounded-full bg-[var(--border-strong)]"><span className="block h-full bg-[var(--brand)]" style={{width: `${Math.min(100, Math.max(0, entry.importance * 100))}%`}} /></span>
                      重要度 {entry.importance.toFixed(2)}
                    </span>}
                    {paused && <span className="text-amber-600">已暂停召回</span>}
                  </div>
                  {open && <div className="ml-[22px] mt-3 rounded-lg border border-[var(--border)] bg-[var(--bg-primary)] p-3 text-xs leading-relaxed text-[var(--text-secondary)] [overflow-wrap:anywhere]">
                    <p className="whitespace-pre-wrap text-sm leading-6 text-[var(--text-primary)]">{entry.content}</p>
                    <p className="my-2 font-mono text-[11px] text-[var(--text-tertiary)]">{[entry.key, entry.category, entry.memory_type, entry.workspace_path].filter(Boolean).join(" · ")}</p>
                    {entry.memory_uid && <button className="mr-4 text-[var(--brand)] hover:underline" onClick={() => setHistoryEntry(entry)}>版本与冲突 · v{entry.revision}</button>}
                    <button disabled={changing !== null} onClick={() => toggleRecall(entry)} className="text-[var(--brand)] hover:underline disabled:opacity-50">
                      {paused ? "恢复自动召回" : "暂停自动召回"}
                    </button>
                  </div>}
                </div>

                {/* Actions */}
                <div className="flex items-center gap-1 shrink-0 opacity-100 transition-opacity">
                  <button
                    onClick={() => {
                      setEditingEntry(entry);
                      setEditContent(entry.content);
                    }}
                    className="p-1 rounded text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)]"
                    title={t("memory.edit")}
                  >
                    <Pencil size={12} />
                  </button>
                  <button
                    onClick={() => setDeleteTarget(entry)}
                    className="p-1 rounded text-[var(--danger)] hover:bg-[var(--danger-bg)]"
                    title={t("memory.delete")}
                  >
                    <Trash2 size={12} />
                  </button>
                </div>
              </div>
              );
            })}
            {visibleEntries.length > pageSize && <button onClick={() => setPageSize(n => n + 60)} className="w-full py-3 text-xs text-[var(--brand)]">加载更多 · 剩余 {visibleEntries.length - pageSize} 条</button>}
          </div>
        )}
      </div>}

      {tab === "review" && (qualityLoading && !quality ? (
        <div className="flex-1 px-6 py-10 text-sm text-[var(--text-tertiary)]">正在扫描记忆…</div>
      ) : quality ? (
        <div className="flex-1 overflow-y-auto px-5 pb-6 pt-1 space-y-5">
          <MemoryHealth report={quality} refresh={loadQuality} busy={qualityLoading} />
          <p className="text-xs text-[var(--text-secondary)]">
            以下是账户级文本检查，不随上方范围切换。删除前请核对，删除不可撤销。
          </p>
          <div className="flex flex-wrap gap-2 text-xs">
            {([
              ["assistant_behaviour", "助手行为被记成偏好", quality.summary.assistant_behaviour],
              ["conditional_rule", "条件规则（习惯或单次指令）", quality.summary.conditional_rule],
              ["random_key", "随机 key（未经合并）", quality.summary.random_key],
              ["likely_duplicates", "偏好疑似重复", quality.summary.likely_duplicates],
            ] as const).map(([issue, label, count]) => (
              <span key={issue} className={cn("rounded-full border px-2.5 py-1",
                count ? "border-amber-500/40 bg-amber-500/10 text-[var(--text-primary)]" : "border-[var(--border)] text-[var(--text-tertiary)]")}>
                {label} · {count}
              </span>
            ))}
          </div>

          {quality.summary.assistant_behaviour + quality.summary.likely_duplicates > 0 && (
            <section>
              <h3 className="mb-2 flex items-center gap-1.5 text-sm font-semibold text-[var(--text-primary)]">
            <AlertTriangle size={14} className="text-amber-500" />建议优先处理
          </h3>
              <div className="space-y-2">
                {quality.preferences
                  .filter((f) => f.issues.includes("assistant_behaviour") || f.nearest?.duplicate)
                  .map((f) => <QualityRow key={f.id} finding={f} onDelete={(entry) => setDeleteTarget(entry)} />)}
              </div>
            </section>
          )}

          <section>
            <h3 className="mb-2 text-sm font-semibold text-[var(--text-primary)]">全部待核对偏好</h3>
            {quality.preferences.length ? (
              <div className="space-y-2">
                {quality.preferences.map((f) => <QualityRow key={f.id} finding={f} onDelete={(entry) => setDeleteTarget(entry)} />)}
              </div>
            ) : <p className="text-xs text-[var(--text-tertiary)]">没有发现问题的偏好。</p>}
          </section>

          {quality.lesson_writes && (
            <section className="space-y-2">
              <h3 className="text-sm font-semibold text-[var(--text-primary)]">自动经验写入 · 本次服务启动以来</h3>
              <dl className="grid grid-cols-2 gap-2 sm:grid-cols-5">
                {([['added', '新键写入'], ['distinct', '同键差异保留'], ['duplicate', '重复跳过'],
                  ['invalid', '无效拦截'], ['protected', '保护跳过']] as const).map(([key, label]) => (
                  <div key={key} className="rounded-lg bg-[var(--bg-tertiary)] px-3 py-2">
                    <dt className="text-xs text-[var(--text-secondary)]">{label}</dt>
                    <dd className="mt-1 text-lg font-semibold tabular-nums text-[var(--text-primary)]">{quality.lesson_writes![key]}</dd>
                  </div>
                ))}
              </dl>
              <p className="text-xs leading-5 text-[var(--text-secondary)]">本账户当前进程累计，重启清零。前两项相加为实际新增；同键差异不一定是条件变化。保护跳过包括已暂停、替代关系和键冲突。未提取到经验及手动编辑不计入。</p>
            </section>
          )}
          {!!quality.lesson_stats?.length && (
            <section className="space-y-2">
              <h3 className="text-sm font-semibold text-[var(--text-primary)]">自动经验 · 按角色统计</h3>
              <div className="overflow-x-auto rounded-lg border border-[var(--border)]">
                <table className="w-full whitespace-nowrap text-right text-xs tabular-nums text-[var(--text-primary)]">
                  <thead className="bg-[var(--bg-tertiary)] text-[var(--text-secondary)]">
                    <tr>{["角色", "总量", "未暂停", "已暂停", "重复风险", "超出阈值"].map(label =>
                      <th key={label} scope="col" className="px-3 py-2 font-medium first:text-left">{label}</th>)}</tr>
                  </thead>
                  <tbody>{quality.lesson_stats.map(row => (
                    <tr key={row.agent} className="border-t border-[var(--border)]">
                      <th scope="row" className="px-3 py-2 text-left font-medium">{row.agent || "未指定"}</th>
                      {(["total", "active", "paused", "repeats", "overflow"] as const).map(k =>
                        <td key={k} className="px-3 py-2">{row[k]}</td>)}
                    </tr>
                  ))}</tbody>
                </table>
              </div>
              <p className="text-xs leading-5 text-[var(--text-secondary)]">重复风险只统计同范围未暂停经验中，正文规范化后除首条外的重复条数，不等于向量相似对数。每个角色按总量（含暂停）计算超出 {quality.lesson_threshold ?? 40} 条的部分，仅供核对，不是待删除数量。</p>
            </section>
          )}
          {quality.lessons.length > 0 && (
            <section>
              <h3 className="mb-2 text-sm font-semibold text-[var(--text-primary)]">报告阈值外的经验 · {quality.summary.lesson_overflow} 条</h3>
              <p className="text-xs mb-2 text-[var(--text-secondary)]">按角色分组，重要度从高到低排列，同分按记录 ID 排序。</p>
              <div className="space-y-2">
                {quality.lessons.map((f) => <QualityRow key={f.id} finding={f} onDelete={(entry) => setDeleteTarget(entry)} />)}
              </div>
            </section>
          )}
        </div>
      ) : <button className="m-5 text-sm" onClick={loadQuality}>重试加载质量报告</button>)}

        </main>
      </div>

      <Modal open={!!deleteTarget} onOpenChange={(open) => !open && setDeleteTarget(null)}
        title={t("memory.delete")} size="md" footer={<div className="flex gap-2">
          <Button variant="ghost" onClick={() => setDeleteTarget(null)}>{t("memory.cancel")}</Button>
          <Button variant="danger" onClick={() => deleteTarget && handleDelete(deleteTarget)}>{t("memory.delete")}</Button>
        </div>}>
        <p className="text-sm text-[var(--text-secondary)]">确认删除这条记忆及其正文历史？此操作无法撤销。</p>
        <p className="mt-3 break-all text-xs text-[var(--text-primary)]">{deleteTarget?.key}</p>
      </Modal>

      <Modal open={showArchives} onOpenChange={setShowArchives} title="记忆归档与恢复" size="md">
        <div className="space-y-3">
          <p className="text-xs text-[var(--text-secondary)]">包含自动整理和历史清理归档；恢复不会覆盖现有记忆。</p>
          <select value={archiveName} onChange={async (event) => {
            const name = event.target.value; setArchiveName(name); setArchiveEntries([]);
            if (name) try { setArchiveEntries(await listArchivedMemories(name)); } catch { toast.error("无法读取归档"); }
          }} className="w-full rounded-lg border border-[var(--border)] bg-[var(--bg-tertiary)] p-2 text-sm text-[var(--text-primary)]">
            <option value="">{archives.length ? "选择归档" : "暂无归档"}</option>
            {archives.map((archive) => <option key={archive.name} value={archive.name}>{archive.name} · {archive.count} 条</option>)}
          </select>
          <div className="max-h-80 space-y-2 overflow-y-auto">
            {archiveEntries.map((entry) => <div key={entry.id} className="rounded-lg border border-[var(--border)] p-3">
              <div className="break-all text-xs font-semibold text-[var(--text-primary)]">{entry.key}</div>
              <p className="mt-1 whitespace-pre-wrap text-xs text-[var(--text-secondary)]">{entry.content}</p>
              <Button variant="ghost" size="xs" onClick={async () => {
                try { const result = await restoreArchivedMemory(archiveName, entry.id);
                  toast.success(result.status === "exists" ? "活跃记忆中已有同名记录" : "已恢复"); fetchEntries();
                } catch { toast.error("恢复失败"); }
              }}>恢复</Button>
            </div>)}
          </div>
        </div>
      </Modal>

      {/* Edit modal */}
      <Modal
        open={!!editingEntry}
        onOpenChange={(o) => !o && setEditingEntry(null)}
        title={t("memory.editTitle")}
        size="md"
        footer={
          <div className="flex gap-2">
            <Button variant="brand" disabled={!editContent.trim() || editContent === editingEntry?.content} onClick={handleEdit}>
              <Check size={13} /> {t("memory.save")}
            </Button>
            <Button variant="ghost" onClick={() => setEditingEntry(null)}>
              {t("memory.cancel")}
            </Button>
          </div>
        }
      >
        {editingEntry && (
          <div className="space-y-3">
            <div className="text-xs text-[var(--text-tertiary)]">
              <span className="font-medium">{t("memory.keyLabel")}</span> {editingEntry.key}
            </div>
            <textarea
              value={editContent}
              onChange={(e) => setEditContent(e.target.value)}
              className="w-full min-h-[120px] p-3 rounded-lg text-xs border border-[var(--border)] bg-[var(--bg-tertiary)] text-[var(--text-primary)] outline-none focus:border-[var(--brand)] resize-y transition-colors font-mono leading-relaxed"
            />
          </div>
        )}
      </Modal>

      {/* Create modal */}
      <Modal
        open={showCreate}
        onOpenChange={(o) => !o && setShowCreate(false)}
        title={t("memory.addMemory")}
        size="md"
        footer={
          <div className="flex gap-2">
            <Button variant="brand" onClick={handleCreate}>
              <Plus size={13} /> {t("memory.create")}
            </Button>
            <Button variant="ghost" onClick={() => setShowCreate(false)}>
              {t("memory.cancel")}
            </Button>
          </div>
        }
      >
        <div className="space-y-3">
          {tab === "agent_lesson" && <p className="text-xs text-[var(--text-secondary)]">Agent：{agentFilter || "default"} · 工作区：{selectedWorkspace || "未选择"}</p>}
          {tab === "all" && <p className="text-xs text-[var(--text-secondary)]">将在全局添加团队知识。要限定工作区，请从团队知识页添加。</p>}
          <Input
            label={t("memory.key")}
            value={createForm.key}
            onChange={(e) => setCreateForm({ ...createForm, key: e.target.value })}
            placeholder={t("memory.keyPlaceholder")}
          />
          <div>
            <label className="block text-[10px] font-semibold uppercase tracking-wider text-[var(--text-tertiary)] mb-1">
              {t("memory.category")}
            </label>
            <input
              value={createForm.category}
              onChange={(e) => setCreateForm({ ...createForm, category: e.target.value })}
              placeholder={t("memory.categoryPlaceholder") || "e.g. tech_stack, architecture"}
              className="w-full h-8 px-3 rounded-lg text-xs border border-[var(--border)] bg-[var(--bg-tertiary)] text-[var(--text-primary)] placeholder:text-[var(--text-tertiary)] outline-none focus:border-[var(--brand)] transition-colors"
            />
          </div>
          <div>
            <label className="block text-[10px] font-semibold uppercase tracking-wider text-[var(--text-tertiary)] mb-1">
              {t("memory.content")}
            </label>
            <textarea
              value={createForm.content}
              onChange={(e) => setCreateForm({ ...createForm, content: e.target.value })}
              className="w-full min-h-[100px] p-3 rounded-lg text-xs border border-[var(--border)] bg-[var(--bg-tertiary)] text-[var(--text-primary)] outline-none focus:border-[var(--brand)] resize-y transition-colors font-mono leading-relaxed"
              placeholder={t("memory.contentPlaceholder")}
            />
          </div>
        </div>
      </Modal>
    </div>
  );
}
