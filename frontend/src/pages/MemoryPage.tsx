import { useTranslation } from "react-i18next";
import { useState, useEffect, useCallback, useRef } from "react";
import {
  FolderOpen,
  Lightbulb,
  User,
  Search,
  Plus,
  Trash2,
  Pencil,
  X,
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

type MemoryTab = "project" | "agent_lesson" | "user_preference" | "review";

const TAB_KEYS: Record<MemoryTab, string> = {
  project: "memory.teamKnowledge",
  agent_lesson: "memory.lessons",
  user_preference: "memory.preferences",
  review: "memory.review",
};

const TAB_TYPES: Record<MemoryTab, string> = {
  project: "",
  agent_lesson: "agent_lesson,lesson",
  user_preference: "user_preference,user_profile",
  review: "",
};

const CREATE_TYPES: Record<MemoryTab, string> = {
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
  lesson_overflow: "经验超限",
};

function QualityRow({ finding, onDelete }: { finding: QualityFinding; onDelete: (entry: MemoryEntry) => void }) {
  return (
    <div className="rounded-lg border border-[var(--border)] p-3">
      <div className="flex items-start justify-between gap-3">
        <div className="min-w-0 flex-1">
          <div className="flex flex-wrap items-center gap-1.5">
            <span className="break-all text-xs font-semibold text-[var(--text-primary)]">{finding.key}</span>
            {finding.agent_name && <span className="text-[10px] text-[var(--text-tertiary)]">{finding.agent_name}</span>}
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
  const [tab, setTab] = useState<MemoryTab>("project");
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
  const [showArchives, setShowArchives] = useState(false);
  const [deleteTarget, setDeleteTarget] = useState<MemoryEntry | null>(null);
  const [quality, setQuality] = useState<MemoryQualityReport | null>(null);
  const [qualityLoading, setQualityLoading] = useState(false);
  const requestId = useRef(0);
  const [search, setSearch] = useState("");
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
  const [editingEntry, setEditingEntry] = useState<MemoryEntry | null>(null);
  const [editContent, setEditContent] = useState("");
  const [showCreate, setShowCreate] = useState(false);
  const [createForm, setCreateForm] = useState({ key: "", content: "", category: "" });

  const fetchEntries = useCallback(async () => {
    if (tab === "review") return;
    const id = ++requestId.current;
    setLoading(true);
    setLoadError(false);
    try {
      const type = TAB_TYPES[tab];
      const params: Record<string, string | number> = { limit: 500 };
      if (type) params.memory_type = type;
      if (tab === "project" && selectedWorkspace) params.workspace = selectedWorkspace;
      if (search) params.q = search;
      if (agentFilter && tab === "agent_lesson") params.agent_name = agentFilter;
      const items = await listMemories(params);
      if (id === requestId.current) setEntries(items);
    } catch {
      if (id === requestId.current) setLoadError(true);
    } finally {
      if (id === requestId.current) setLoading(false);
    }
  }, [tab, search, agentFilter, selectedWorkspace]);

  useEffect(() => {
    if (tab === "review") {
      setQualityLoading(true);
      getMemoryQualityReport()
        .then((report) => setQuality(report))
        .catch(() => toast.error("无法加载质量报告"))
        .finally(() => setQualityLoading(false));
      return;
    }
    const timer = setTimeout(fetchEntries, 250);
    return () => clearTimeout(timer);
  }, [fetchEntries, tab]);

  const loadQuality = useCallback(async () => {
    try { setQuality(await getMemoryQualityReport()); } catch { /* keep previous */ }
  }, []);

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
      await updateMemory(editingEntry.key, editContent, undefined, editingEntry.id);
      toast.success(t("memory.memoryUpdated"));
      setEditingEntry(null);
      fetchEntries();
    } catch {
      toast.error(t("memory.failedUpdate"));
    }
  };

  const handleCreate = async () => {
    if (!createForm.key || !createForm.content) {
      toast.error(t("memory.keyContentRequired"));
      return;
    }
    try {
      await createMemory({
        memory_type: CREATE_TYPES[tab] || "team",
        agent_name: tab === "user_preference" ? "" : agentFilter || "default",
        category: createForm.category || "general",
        key: createForm.key,
        content: createForm.content,
        importance: 0.5,
        scope: tab === "project" ? (selectedWorkspace ? "workspace" : "global") : tab === "agent_lesson" ? "agent" : "global",
        workspace_path: tab === "project" ? selectedWorkspace : "",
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

  return (
    <div className="h-full flex flex-col overflow-hidden bg-[var(--bg-primary)]">
      {/* Header */}
      <div className="flex items-center gap-4 px-6 h-12 border-b border-[var(--border)] bg-[var(--bg-secondary)]">
        <Brain size={15} className="text-[var(--text-tertiary)]" />
        <span className="text-sm font-semibold tracking-wide text-[var(--text-primary)] font-mono">
          {t("memory.title").toUpperCase()}
        </span>
        <div className="flex-1" />
        <span className="text-xs text-[var(--text-tertiary)]" role="status">
          {statusError ? "无法获取整理状态，将自动重试" : consolidation?.status === "running" ?
            `整理中：${({ starting: "准备", configuring: "配置", embedding: "分析记忆", matching: "匹配候选", deciding: "模型判断", merging: "保存结果" } as Record<string, string>)[consolidation.progress?.stage || ""] || "处理中"}${consolidation.progress?.total ? ` ${consolidation.progress.completed || 0}/${consolidation.progress.total}` : ""}（可切换页面）` :
            consolidation?.status === "completed" ? `上次整理：${consolidation.result?.candidates || 0} 组候选，合并 ${consolidation.result?.merged || 0} 组；范围为全部记忆${consolidation.result?.recall_incomplete ? "（候选扫描未覆盖全部记录）" : ""}` :
            consolidation?.status === "failed" ? `整理未完成：${consolidation.result?.reason || "未知错误"}` : "整理范围：全部记忆"}
        </span>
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
        <span className="text-xs text-[var(--text-tertiary)]">
          {t("memory.entries", { count: entries.length })}
        </span>
      </div>

      {/* Tabs */}
      <div className="px-5 pt-5">
        <div className="flex items-center gap-1 mb-4 border-b border-[var(--border)] pb-2">
          {(Object.keys(TAB_KEYS) as MemoryTab[]).map((tabId) => (
            <button
              key={tabId}
              onClick={() => setTab(tabId)}
              className={cn(
                "px-3 py-1.5 rounded-lg text-sm font-medium transition-all relative",
                tab === tabId
                  ? "text-[var(--text-primary)] bg-[var(--bg-tertiary)]"
                  : "text-[var(--text-secondary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)]/60",
              )}
            >
              {t(TAB_KEYS[tabId])}
              {tab === tabId && (
                <span className="absolute -bottom-[10px] left-1/2 -translate-x-1/2 w-1 h-1 rounded-full bg-[var(--brand)]" />
              )}
            </button>
          ))}
        </div>
      </div>

      {/* Project Memory Tab: Workspace selector + tech stack (fixed) */}
      {tab === "project" && (
        <div className="px-5 pb-3">
          {workspaces.length > 1 && (
            <div className="relative mb-3" ref={wsAnchorRef}>
              <button
                onClick={() => setWsOpen((o) => !o)}
                className="flex items-center gap-2 w-full max-w-xs px-3 py-1.5 rounded-lg text-xs text-left border border-[var(--border)] bg-[var(--bg-tertiary)] text-[var(--text-primary)] hover:border-[var(--border-strong)] transition-colors"
              >
                <FolderOpen size={12} className="text-[var(--text-tertiary)] shrink-0" />
                <span className="flex-1 truncate">
                  {selectedWorkspace
                    ? selectedWorkspace.split("/").slice(-2).join("/")
                    : t("workspaceSwitcher.directory")}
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
          {(projectMemory?.tech_stack?.length ?? 0) > 0 && (
            <div className="flex items-center gap-2 mb-2">
              <span className="text-xs text-[var(--text-tertiary)] font-medium">Tech Stack:</span>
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
              Last active: {projectMemory?.last_active}
            </div>
          )}
        </div>
      )}

      {tab !== "review" && <>
      {/* Search + Filter bar (fixed) */}
      <div className="flex items-center gap-2 px-5 pb-3">
        <div className="relative flex-1 max-w-sm">
          <Search size={13} className="absolute left-2.5 top-1/2 -translate-y-1/2 text-[var(--text-tertiary)]" />
          <input
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            placeholder={t("memory.searchPlaceholder")}
            className="w-full h-8 pl-8 pr-3 rounded-lg text-xs border border-[var(--border)] bg-[var(--bg-tertiary)] text-[var(--text-primary)] placeholder:text-[var(--text-tertiary)] outline-none focus:border-[var(--brand)] transition-colors"
          />
          {search && (
            <button
              onClick={() => setSearch("")}
              className="absolute right-2 top-1/2 -translate-y-1/2 text-[var(--text-tertiary)] hover:text-[var(--text-primary)]"
            >
              <X size={12} />
            </button>
          )}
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

        <Button variant="ghost" size="xs" onClick={() => setShowCreate(true)}>
          <Plus size={13} /> {t("memory.add")}
        </Button>
      </div>

      </>}

      {/* Memory list (scrollable) */}
      {tab !== "review" && <div className="flex-1 overflow-y-auto px-5 pb-5">

        {/* Memory list */}
        {loading ? (
          <div className="flex items-center justify-center py-16">
            <Loader2 size={20} className="animate-spin text-[var(--text-tertiary)]" />
          </div>
        ) : loadError ? (
          <div className="py-12 text-center text-sm text-[var(--text-secondary)]">加载失败 <button className="text-[var(--brand)] underline" onClick={fetchEntries}>重试</button></div>
        ) : entries.length === 0 ? (
          <EmptyState
            icon={<Brain size={28} className="text-[var(--text-tertiary)]" />}
            title={search ? t("memory.noMatching") : t("memory.noMemoriesYet")}
            description={
              search
                ? t("memory.tryDifferent")
                : tab === "project"
                  ? t("memory.startWorking")
                  : tab === "agent_lesson"
                    ? t("memory.agentLessonsAuto")
                    : t("memory.userPrefsLearned")
            }
          />
        ) : (
          <div className="space-y-1.5">
            {entries.map((entry) => (
              <div
                key={entry.id}
                className="flex items-start gap-3 px-4 py-3 rounded-xl border border-[var(--border)] bg-[var(--bg-secondary)] group hover:border-[var(--border-strong)] transition-colors"
              >
                {/* Category badge */}
                <span className={cn(
                  "text-[10px] px-1.5 py-0.5 rounded shrink-0 font-mono mt-0.5",
                  entry.memory_type === "user_preference"
                    ? "bg-purple-500/15 text-purple-400"
                    : entry.memory_type === "agent_lesson"
                      ? "bg-emerald-500/15 text-emerald-400"
                      : "bg-blue-500/15 text-blue-400",
                )}>
                  {entry.category}
                </span>

                {/* Content */}
                <div className="flex-1 min-w-0">
                  <div className="text-xs font-semibold text-[var(--text-primary)] break-all mb-1">{entry.key}</div>
                  <div className="text-xs leading-relaxed text-[var(--text-secondary)] whitespace-pre-wrap">
                    {entry.content}
                  </div>
                  <div className="flex items-center gap-2 mt-1">
                    {entry.agent_name && (
                      <span className="text-[10px] font-mono text-[var(--text-tertiary)]">
                        @{entry.agent_name}
                      </span>
                    )}
                    <span className="text-[10px] text-[var(--text-tertiary)]">
                      {formatDate(entry.updated_at)}
                    </span>
                    {entry.confidence > 0 && (
                      <span className="text-[10px] text-[var(--text-tertiary)]">
                        {Math.round(entry.confidence * 100)}%
                      </span>
                    )}
                  </div>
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
            ))}
          </div>
        )}
      </div>}

      {tab === "review" && (qualityLoading && !quality ? (
        <div className="flex-1 px-6 py-10 text-sm text-[var(--text-tertiary)]">正在扫描记忆…</div>
      ) : quality ? (
        <div className="flex-1 overflow-y-auto px-5 pb-6 pt-1 space-y-5">
          <p className="text-xs text-[var(--text-secondary)]">
            只读扫描，不会自动修改或删除。勾选前请自行判断；删除后不可撤销。
          </p>
          <div className="flex flex-wrap gap-2 text-xs">
            {([
              ["assistant_behaviour", "助手行为被记成偏好", quality.summary.assistant_behaviour],
              ["conditional_rule", "条件规则（习惯或单次指令）", quality.summary.conditional_rule],
              ["random_key", "随机 key（未经合并）", quality.summary.random_key],
              ["likely_duplicates", "疑似重复", quality.summary.likely_duplicates],
              ["lesson_overflow", "Agent 经验超限", quality.summary.lesson_overflow],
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

          {quality.lessons.length > 0 && (
            <section>
              <h3 className="mb-2 text-sm font-semibold text-[var(--text-primary)]">超出上限的 Agent 经验</h3>
              <p className="text-xs mb-2 text-[var(--text-secondary)]">同一 Agent 超过 40 条时按重要度截断，以下为末尾部分。</p>
              <div className="space-y-2">
                {quality.lessons.map((f) => <QualityRow key={f.id} finding={f} onDelete={(entry) => setDeleteTarget(entry)} />)}
              </div>
            </section>
          )}
        </div>
      ) : null)}

      <Modal open={!!deleteTarget} onOpenChange={(open) => !open && setDeleteTarget(null)}
        title={t("memory.delete")} size="md" footer={<div className="flex gap-2">
          <Button variant="ghost" onClick={() => setDeleteTarget(null)}>{t("memory.cancel")}</Button>
          <Button variant="danger" onClick={() => deleteTarget && handleDelete(deleteTarget)}>{t("memory.delete")}</Button>
        </div>}>
        <p className="text-sm text-[var(--text-secondary)]">确认删除这条记忆？此操作无法撤销。</p>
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
            <Button variant="brand" onClick={handleEdit}>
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
