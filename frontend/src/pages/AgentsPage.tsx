import { ListSearch } from "./ListSearch";
import { useTranslation } from "react-i18next";
import { lazy, Suspense, useRef, useState, useEffect } from "react";
import {
  Plus,
  Pencil,
  Trash2,
  Loader2,
  ToggleLeft,
  ToggleRight,
  Bot,
  Activity,
  Check,
  X,
  Circle,
  Clock,
  ArrowLeft,
} from "lucide-react";
import {
  AgentProfile,
  listAgentProfiles,
  createAgentProfile,
  updateAgentProfile,
  deleteAgentProfile,
  listLearningAgents,
  listAgentMemory,
  deleteAgentMemory,
  getAgentStats,
  getAgentGrowth,
  listAgentRuns,
  AgentMemoryItem,
  AgentTaskStats,
  AgentRunSummary,
  GrowthPoint,
  ToolInfo,
  listTools,
  getDefaultToolPermissions,
  setDefaultToolPermissions,
  checkAcpAgent,
} from "../api/agents";
import { Button, Input, Textarea, ConfirmDialog, EmptyState } from "../components/ui";
import { toast } from "../components/ui/Toast";
import { cn } from "../lib/cn";

const AgentGrowthChart = lazy(() => import("../components/AgentGrowthChart"));


const ICON_OPTIONS = [
  "🔍", "📊", "💻", "📝", "🤖", "🧠", "🎨", "🔧", "📡", "🛡️",
  "⚙️", "🗂️", "📈", "🔬", "💡", "🎯", "🧪", "🏗️", "🌍", "🎭",
];

const AVAILABLE_TOOLS = [
  "bash",
  "read",
  "write",
  "edit",
  "glob",
  "grep",
  "web_search",
  "web_scrape",
  "browser",
  "sandbox",
  "shared_get",
  "shared_put",
  "shared_list",
];

type Permission = "auto" | "confirm" | "deny";

type FormState = {
  display_name: string;
  role: string;
  goal: string;
  backstory: string;
  model: string;
  icon: string;
  tool_permissions: Record<string, Permission>;
  /** "acp" for external agents; those ignore tool_permissions and use the two fields below. */
  runtime: string;
  default_model: string;
  thinking_level: string;
  /** How much the external agent does without asking (agy session mode). */
  session_mode: string;
  /** Custom external agents only: absolute executable path + args. */
  acp_command: string;
  acp_args: string;
};

const emptyForm: FormState = {
  display_name: "",
  role: "",
  goal: "",
  backstory: "",
  model: "",
  icon: "🤖",
  tool_permissions: {},
  runtime: "llm",
  default_model: "",
  thinking_level: "",
  session_mode: "default",
  acp_command: "",
  acp_args: "",
};

const SESSION_MODES = ["default", "accept-edits", "auto"] as const;

const ACP_THINKING_LEVELS = ["", "low", "medium", "high", "xhigh"] as const;

const PERM_LABELS: Record<Permission, string> = { auto: "Auto", confirm: "Confirm", deny: "Deny" };
const PERM_COLORS: Record<Permission, string> = {
  auto: "bg-emerald-500/15 text-emerald-400 border-emerald-500/30",
  confirm: "bg-amber-500/15 text-amber-400 border-amber-500/30",
  deny: "bg-red-500/15 text-red-400 border-red-500/30",
};
const PERM_COLORS_ACTIVE: Record<Permission, string> = {
  auto: "bg-emerald-500 text-white border-emerald-500",
  confirm: "bg-amber-500 text-white border-amber-500",
  deny: "bg-red-500 text-white border-red-500",
};
const DEFAULT_KEY = "__default__";

export default function AgentsPage({ initialAgent }: { initialAgent?: string } = {}) {
  const { t: tr } = useTranslation();
  const [query, setQuery] = useState("");
  const [status, setStatus] = useState("allStatus");
  const learnVersion = useRef(0);
  const [agents, setAgents] = useState<AgentProfile[]>([]);
  const [selectedName, setSelectedName] = useState<string | null>(initialAgent ?? null);
  const [editing, setEditing] = useState(false);
  const [showCreate, setShowCreate] = useState(false);
  const [createName, setCreateName] = useState("");
  const [form, setForm] = useState<FormState>(emptyForm);
  const [error, setError] = useState("");
  const [saving, setSaving] = useState(false);
  const [deleteTarget, setDeleteTarget] = useState<AgentProfile | null>(null);

  const [learningAgents, setLearningAgents] = useState<string[]>([]);
  const [agentStats, setAgentStats] = useState<AgentTaskStats | null>(null);
  const [agentMemories, setAgentMemories] = useState<AgentMemoryItem[]>([]);
  const [loadingLearn, setLoadingLearn] = useState(false);
  const [initialLoading, setInitialLoading] = useState(true);
  const [toolInfoList, setToolInfoList] = useState<ToolInfo[]>([]);
  const [defaultPerms, setDefaultPerms] = useState<Record<string, Permission>>({});
  const [editingDefault, setEditingDefault] = useState(false);
  const [defaultForm, setDefaultForm] = useState<Record<string, Permission>>({});

  // New: stats + recent runs
  const [growthData, setGrowthData] = useState<GrowthPoint[]>([]);
  const [recentRuns, setRecentRuns] = useState<AgentRunSummary[]>([]);
  const [loadingRuns, setLoadingRuns] = useState(false);

  const fetchAgents = async () => {
    try {
      setAgents(await listAgentProfiles());
    } catch {}
  };

  useEffect(() => {
    fetchAgents().then(() => setInitialLoading(false));
    listLearningAgents().then(setLearningAgents).catch(() => {});
    listTools().then(setToolInfoList).catch(() => {});
    getDefaultToolPermissions().then((r) => setDefaultPerms((r.tool_permissions || {}) as Record<string, Permission>)).catch(() => {});
  }, []);

  const selected = agents.find((a) => a.name === selectedName) || null;

  useEffect(() => {
    ++learnVersion.current;
    if (selected && learningAgents.includes(selected.name)) {
      loadLearning(selected.name);
    } else {
      setAgentStats(null);
      setAgentMemories([]);
      setGrowthData([]);
      setRecentRuns([]);
    }
  }, [selected?.name, learningAgents]);

  const loadLearning = async (agentName: string) => {
    const version = ++learnVersion.current;
    setAgentStats(null); setAgentMemories([]); setGrowthData([]); setRecentRuns([]);
    setLoadingLearn(true);
    setLoadingRuns(true);
    try {
      const [stats, memories, growth, runs] = await Promise.all([
        getAgentStats(agentName),
        listAgentMemory(agentName, 20),
        getAgentGrowth(agentName, 30).catch(() => []),
        listAgentRuns({ agent_name: agentName, limit: 10 }),
      ]);
      if (version !== learnVersion.current) return;
      setAgentStats(stats);
      setAgentMemories(memories);
      setGrowthData(growth);
      setRecentRuns(runs);
    } catch {
      if (version !== learnVersion.current) return;
      setAgentStats(null);
      setAgentMemories([]);
      setGrowthData([]);
      setRecentRuns([]);
    } finally {
      if (version === learnVersion.current) { setLoadingLearn(false); setLoadingRuns(false); }
    }
  };

  const handleDeleteMemory = async (key: string) => {
    try {
      await deleteAgentMemory(key);
      setAgentMemories((prev) => prev.filter((m) => m.key !== key));
    } catch {}
  };

  const startEdit = () => {
    if (!selected) return;
    const rc = (selected.runtime_config || {}) as Record<string, string>;
    const isAcp = selected.runtime === "acp";
    setForm({
      display_name: selected.display_name,
      role: selected.role,
      goal: selected.goal,
      backstory: selected.backstory || "",
      model: selected.model || "",
      icon: selected.icon || "🤖",
      tool_permissions: (selected.tool_permissions || {}) as Record<string, Permission>,
      runtime: isAcp ? "acp" : "llm",
      // For ACP agents the default model lives in runtime_config (profile.model is the fallback).
      default_model: isAcp ? rc.default_model || selected.model || "" : "",
      thinking_level: isAcp ? rc.thinking_level || "" : "",
      session_mode: isAcp ? rc.session_mode || "default" : "default",
      acp_command: "",
      acp_args: "",
    });
    setEditing(true);
    setError("");
  };

  const startCreate = () => {
    setShowCreate(true);
    setCreateName("");
    setForm(emptyForm);
    setError("");
    setSelectedName(null);
  };

  const handleSave = async () => {
    if (!selected) return;
    setSaving(true);
    setError("");
    try {
      const { runtime: _runtime, default_model, thinking_level, session_mode: _sm, acp_command: _ac, acp_args: _aa, ...base } = form;
      const payload: Parameters<typeof updateAgentProfile>[1] = { ...base };
      if (selected.runtime === "acp") {
        // External agent: model/thinking level go through runtime_config; the agent's own
        // tools are not governed by tool_permissions, so do not send that block.
        delete payload.tool_permissions;
        // Keep profile.model in sync so list_agents / run metadata show the effective default.
        payload.model = default_model;
        payload.runtime_config = { default_model, thinking_level, session_mode: form.session_mode };
      }
      await updateAgentProfile(selected.name, payload);
      toast.success(tr("agents.saved"));
      await fetchAgents();
      setEditing(false);
    } catch (e: any) {
      setError(e?.message || tr("agents.saveFailed"));
    } finally {
      setSaving(false);
    }
  };

  const handleCreate = async () => {
    if (
      !createName.trim() ||
      !form.display_name.trim() ||
      !form.role.trim() ||
      !form.goal.trim()
    ) {
      setError(tr("agents.allFieldsRequired"));
      return;
    }
    setSaving(true);
    setError("");
    try {
      const created = await createAgentProfile({
        name: createName.trim().toLowerCase().replace(/\s+/g, "_"),
        display_name: form.display_name,
        role: form.role,
        goal: form.goal,
        backstory: form.backstory,
        model: form.model,
        icon: form.icon,
        tool_permissions: form.tool_permissions,
        allow_delegation: true,
        ...(form.runtime === "acp"
          ? {
              runtime: "acp",
              runtime_config: {
                command: form.acp_command.trim(),
                args: form.acp_args.trim() ? form.acp_args.trim().split(/\s+/) : [],
              },
            }
          : {}),
      });
      toast.success(tr("agents.created"));
      await fetchAgents();
      setShowCreate(false);
      setQuery(""); setStatus("allStatus");
      setSelectedName(created.name);
    } catch (e: any) {
      setError(e?.message || tr("agents.createFailed"));
    } finally {
      setSaving(false);
    }
  };

  const handleDelete = async () => {
    if (!deleteTarget) return;
    try {
      await deleteAgentProfile(deleteTarget.name);
      toast.success(tr("agents.deleted"));
      if (selectedName === deleteTarget.name) setSelectedName(null);
      await fetchAgents();
    } catch (e: any) {
      toast.error(e?.message || tr("agents.deleteFailed"));
    } finally {
      setDeleteTarget(null);
    }
  };

  const handleToggle = async (a: AgentProfile) => {
    try {
      await updateAgentProfile(a.name, { enabled: !a.enabled });
      await fetchAgents();
    } catch {}
  };

  // ── External agents: explicit connection check ──────────────────────────
  const [checking, setChecking] = useState<string | null>(null);
  const [checkError, setCheckError] = useState("");
  const [accountCheck, setAccountCheck] = useState<{
    name: string;
    identity: string | null;
    verificationUrl: string | null;
    unavailable: boolean;
  } | null>(null);
  const selectedAccountCheck = accountCheck && selected?.name === accountCheck.name &&
    selected.launch?.identity === accountCheck.identity ? accountCheck : null;

  const handleCheck = async (a: AgentProfile) => {
    setChecking(a.name);
    setCheckError("");
    setAccountCheck(null);
    try {
      // Send the fingerprint the UI saw so a config edited elsewhere is never
      // confirmed under stale details.
      const updated = await checkAcpAgent(a.name, a.launch?.identity ?? null);
      const { verification_url, account_check, ...profile } = updated;
      setAgents((prev) => prev.map((x) => (x.name === a.name ? profile : x)));
      setAccountCheck({
        name: a.name,
        identity: profile.launch?.identity ?? null,
        verificationUrl: verification_url,
        unavailable: account_check === "unavailable",
      });
    } catch (e: any) {
      setCheckError(e?.message || tr("agentsPage.checkFailed"));
    } finally {
      setChecking(null);
    }
  };

  const AVAILABILITY: Record<string, { label: string; dot: string }> = {
    ready: { label: "agentsPage.availReady", dot: "bg-[var(--success)]" },
    disabled: { label: "agentsPage.availDisabled", dot: "bg-[var(--text-tertiary)]" },
    missing_binary: { label: "agentsPage.availMissingBinary", dot: "bg-[var(--danger)]" },
    unchecked: { label: "agentsPage.availUnchecked", dot: "bg-amber-500" },
    auth_required: { label: "agentsPage.availAuthRequired", dot: "bg-amber-500" },
    verification_required: { label: "agentsPage.availVerificationRequired", dot: "bg-amber-500" },
    check_failed: { label: "agentsPage.availCheckFailed", dot: "bg-[var(--danger)]" },
  };

  const term = query.trim().toLocaleLowerCase();
  const matches = agents.filter(a => (status === "allStatus" || a.enabled === (status === "enabledOnly")) &&
    [a.name, a.display_name, a.model].some(value => value?.toLocaleLowerCase().includes(term)));
  const external = matches.filter((a) => a.runtime === "acp");
  const own = matches.filter((a) => a.runtime !== "acp");

  const cancelForm = () => {
    setEditing(false);
    setShowCreate(false);
    setEditingDefault(false);
    setError("");
  };

  const startEditDefault = () => {
    setDefaultForm({ ...defaultPerms });
    setEditingDefault(true);
    setSelectedName(null);
    setEditing(false);
    setShowCreate(false);
    setError("");
  };

  const handleSaveDefault = async () => {
    setSaving(true);
    setError("");
    try {
      await setDefaultToolPermissions(defaultForm);
      setDefaultPerms({ ...defaultForm });
      toast.success(tr("agents.permsSaved"));
      setEditingDefault(false);
    } catch (e: any) {
      setError(e?.message || tr("agents.saveFailed"));
    } finally {
      setSaving(false);
    }
  };

  const renderForm = () => (
    <div className="space-y-3">
      {showCreate && (
        <Input
          label={tr("agentForm.agentId")}
          value={createName}
          onChange={(e) => setCreateName(e.target.value)}
          placeholder={tr("agentForm.agentIdPlaceholder")}
        />
      )}
      <div className="flex gap-3 items-end">
        <div className="flex-1">
          <Input
            label={tr("agentForm.displayName")}
            value={form.display_name}
            onChange={(e) => setForm({ ...form, display_name: e.target.value })}
          />
        </div>
        <div>
          <label className="block text-[11px] font-medium text-[var(--text-secondary)] mb-1.5">
            {tr("agentForm.icon")}
          </label>
          <div className="flex flex-wrap gap-0.5 p-1.5 rounded-lg bg-[var(--bg-tertiary)] border border-[var(--border)] max-w-[200px]">
            {ICON_OPTIONS.map((ic) => (
              <button
                key={ic}
                type="button"
                onClick={() => setForm({ ...form, icon: ic })}
                className={cn(
                  "w-6 h-6 rounded text-sm flex items-center justify-center transition-all",
                  form.icon === ic
                    ? "bg-[var(--brand)] scale-110"
                    : "hover:bg-[var(--bg-elevated)]",
                )}
              >
                {ic}
              </button>
            ))}
          </div>
        </div>
      </div>
      <Input
        label={tr("agentForm.role")}
        value={form.role}
        onChange={(e) => setForm({ ...form, role: e.target.value })}
      />
      <Textarea
        label={tr("agentForm.goal")}
        value={form.goal}
        onChange={(e) => setForm({ ...form, goal: e.target.value })}
        rows={2}
      />
      <Textarea
        label={tr("agentForm.backstory")}
        value={form.backstory}
        onChange={(e) => setForm({ ...form, backstory: e.target.value })}
        rows={2}
        placeholder={tr("agentForm.backstoryPlaceholder")}
      />
      <Input
        label={tr("agentForm.modelOverride")}
        value={form.model}
        onChange={(e) => setForm({ ...form, model: e.target.value })}
        placeholder={tr("agentForm.modelPlaceholder")}
        disabled={form.runtime === "acp"}
      />
      {form.runtime === "acp" ? (
        <div className="rounded-lg border border-[var(--border)] bg-[var(--bg-secondary)] p-3 space-y-3">
          <p className="text-[11px] text-[var(--text-secondary)] leading-relaxed">{tr("agentForm.acpAgentHint")}</p>
          <Input
            label={tr("agentForm.acpDefaultModel")}
            value={form.default_model}
            onChange={(e) => setForm({ ...form, default_model: e.target.value })}
            placeholder={tr("agentForm.acpDefaultModelPlaceholder")}
          />
          <div>
            <label className="block text-[11px] font-medium text-[var(--text-secondary)] mb-1.5">
              {tr("agentForm.acpThinkingLevel")}
            </label>
            <div className="flex flex-wrap gap-1">
              {ACP_THINKING_LEVELS.map((lv) => (
                <button
                  key={lv || "default"}
                  type="button"
                  onClick={() => setForm({ ...form, thinking_level: lv })}
                  className={cn(
                    "text-[10px] px-2 py-0.5 rounded font-medium border transition-colors",
                    form.thinking_level === lv
                      ? "bg-blue-500/15 text-blue-400 border-blue-500/40"
                      : "border-[var(--border)] text-[var(--text-tertiary)] hover:text-[var(--text-secondary)]"
                  )}
                >
                  {lv || tr("agentForm.acpThinkingLevelAgent")}
                </button>
              ))}
            </div>
          </div>
        </div>
      ) : (
      <div>
        <label className="block text-[11px] font-medium text-[var(--text-secondary)] mb-1.5">
          {tr("agentForm.toolPermissions")}
        </label>
        <div className="space-y-1">
          {(toolInfoList.length > 0 ? toolInfoList : AVAILABLE_TOOLS.map((t) => ({ name: t, description: "", default_permission: "auto" as const }))).map((ti) => {
            const perm = form.tool_permissions[ti.name];
            const resolved: Permission = perm || (ti.default_permission as Permission);
            const isExplicit = !!perm;
            return (
              <div key={ti.name} className="flex items-center gap-2">
                <span className={cn(
                  "text-[10px] font-mono w-24 shrink-0 truncate",
                  resolved === "deny" ? "text-[var(--text-tertiary)] line-through" : "text-[var(--text-secondary)]",
                )}>
                  {ti.name}
                </span>
                <div className="flex gap-0.5">
                  {(["auto", "confirm", "deny"] as Permission[]).map((p) => (
                    <button
                      key={p}
                      type="button"
                      onClick={() => {
                        const tp = { ...form.tool_permissions, [ti.name]: p };
                        setForm({ ...form, tool_permissions: tp });
                      }}
                      className={cn(
                        "text-[9px] px-1.5 py-0.5 rounded font-medium border transition-colors",
                        resolved === p
                          ? PERM_COLORS_ACTIVE[p]
                          : PERM_COLORS[p],
                        !isExplicit && resolved === p && "opacity-60",
                      )}
                      title={!isExplicit && resolved === p ? tr("agentForm.defaultOverride") : tr(`agents.permission${p.charAt(0).toUpperCase() + p.slice(1)}`)}
                    >
                      {tr(`agents.permission${p.charAt(0).toUpperCase() + p.slice(1)}`)}
                    </button>
                  ))}
                </div>
              </div>
            );
          })}
        </div>
      </div>
      )}
      <div className="flex gap-2 pt-1">
        <Button
          variant="brand"
          loading={saving}
          onClick={showCreate ? handleCreate : handleSave}
        >
          {showCreate ? tr("common.create") : tr("common.save")}
        </Button>
        <Button variant="ghost" onClick={cancelForm}>
          {tr("agentForm.cancel")}
        </Button>
      </div>
    </div>
  );

  const mobileDetail = !!selected || showCreate || editingDefault;
  const activeCount = agents.filter((a) => a.enabled).length;

  return (
    <div className="flex flex-col h-full">
      {/* Header */}
      <header className="flex items-center justify-between gap-2 px-3 sm:px-6 h-12 border-b border-[var(--border)] bg-[var(--bg-secondary)] shrink-0">
        <div className="flex items-center gap-3">
          <h1 className="text-sm font-semibold text-[var(--text-primary)]">
            {tr("agentsPage.title")}
          </h1>
          <span className="text-[10px] px-1.5 py-0.5 rounded-full font-medium bg-[var(--bg-tertiary)] text-[var(--text-secondary)]">
            {tr("agentsPage.activeCount", { active: activeCount, total: agents.length })}
          </span>
        </div>
        {!showCreate && !editing && (
          <Button variant="brand" size="sm" onClick={startCreate}>
            <Plus size={14} /> {tr("agentsPage.newAgent")}
          </Button>
        )}
      </header>

      {/* Body: left-right split */}
      <div className="flex-1 flex overflow-hidden">
        {/* Left: agent list */}
        <div className={cn("w-full md:w-64 lg:w-72 shrink-0 border-r border-[var(--border)] flex-col bg-[var(--bg-secondary)]", mobileDetail ? "hidden md:flex" : "flex")}>
          <div className="space-y-2 border-b border-[var(--border)] p-3">
            <ListSearch label={tr("agentsPage.find")} value={query} onChange={setQuery} />
            <div className="flex rounded-lg bg-[var(--bg-tertiary)] p-1">
              {["allStatus", "enabledOnly", "disabledOnly"].map(key => <button key={key} aria-pressed={status === key}
                onClick={() => setStatus(key)} className="flex-1 rounded-md py-1 text-xs text-[var(--text-secondary)] hover:text-[var(--brand)] aria-pressed:bg-[var(--bg-primary)] aria-pressed:text-[var(--brand)] aria-pressed:shadow-sm">{tr(`agentsPage.${key}`)}</button>)}
            </div>
          </div>
          <div className="flex-1 overflow-y-auto p-2">
            {!initialLoading && agents.length > 0 && !matches.length && <div role="status" className="py-6 text-center text-xs text-[var(--text-secondary)]">
              {tr("agentsPage.none")}<button className="block mx-auto mt-2 text-[var(--brand)]" onClick={() => { setQuery(""); setStatus("allStatus"); }}>{tr("common.resetView")}</button>
            </div>}
            {initialLoading && (
              <div className="flex items-center justify-center py-8 text-xs text-[var(--text-tertiary)]">
                <Loader2 size={14} className="animate-spin mr-2" /> {tr("agentsPage.loading")}
              </div>
            )}
            {!initialLoading && agents.length === 0 && (
              <div className="px-2 py-8">
                <EmptyState
                  icon={<Bot size={24} className="text-[var(--text-tertiary)]" />}
                  title={tr("agentsPage.noAgents")}
                  description={tr("agentsPage.createFirstAgent")}
                />
              </div>
            )}
            {!initialLoading && (
            <div className="space-y-3">
              {[
                { title: "agentsPage.groupOwn", list: own },
                { title: "agentsPage.groupExternal", list: external },
              ].filter(group => group.list.length).map((group) => (
                <div key={group.title}>
                  <div className="px-3 pb-1 text-[10px] font-semibold uppercase tracking-wider text-[var(--text-tertiary)]">
                    {tr(group.title)}
                    <span className="ml-1.5 font-mono normal-case tracking-normal">
                      {group.list.length}
                    </span>
                  </div>
                  <div className="space-y-0.5">
              {group.list.map((a) => (
                <button
                  key={a.id}
                  aria-pressed={selectedName === a.name}
                  onClick={() => {
                    setSelectedName(a.name);
                    setEditing(false);
                    setShowCreate(false);
                    setEditingDefault(false);
                  }}
                  className={cn(
                    "w-full flex items-center gap-2.5 px-3 py-2.5 rounded-lg text-left transition-all",
                    selectedName === a.name
                      ? "bg-[var(--bg-tertiary)] ring-1 ring-[var(--border-strong)]"
                      : "hover:bg-[var(--bg-tertiary)]/60",
                    !a.enabled && "opacity-50",
                  )}
                >
                  <span className="text-lg w-8 h-8 rounded-lg flex items-center justify-center shrink-0 bg-[var(--bg-elevated)]">
                    {a.icon || "🤖"}
                  </span>
                  <div className="flex-1 min-w-0">
                    <div className="text-[13px] font-medium text-[var(--text-primary)] truncate">
                      {a.display_name}
                    </div>
                    <div className="text-[10px] font-mono text-[var(--text-tertiary)] truncate">
                      {a.name}
                      {a.model && (
                        <span className="ml-1 text-[var(--accent)]">
                          {a.model}
                        </span>
                      )}
                    </div>
                  </div>
                  <div
                    className={cn(
                      "w-2 h-2 rounded-full shrink-0",
                      a.runtime === "acp"
                        ? AVAILABILITY[a.availability || "unchecked"].dot
                        : a.enabled
                          ? "bg-[var(--success)]"
                          : "bg-[var(--text-tertiary)]",
                    )}
                    title={a.runtime === "acp" ? tr(AVAILABILITY[a.availability || "unchecked"].label) : undefined}
                  />
                </button>
              ))}
                  </div>
                </div>
              ))}
            </div>
            )}
            {!initialLoading && (
              <div className="mt-3 pt-3 border-t border-[var(--border)]">
                <button
                  onClick={startEditDefault}
                  className={cn(
                    "w-full flex items-center gap-2.5 px-3 py-2.5 rounded-lg text-left transition-all",
                    editingDefault
                      ? "bg-[var(--bg-tertiary)] ring-1 ring-[var(--border-strong)]"
                      : "hover:bg-[var(--bg-tertiary)]/60",
                  )}
                >
                  <span className="text-lg w-8 h-8 rounded-lg flex items-center justify-center shrink-0 bg-[var(--bg-elevated)]">
                    ⚙️
                  </span>
                  <div className="flex-1 min-w-0">
                    <div className="text-[13px] font-medium text-[var(--text-primary)]">
                      Default
                    </div>
                    <div className="text-[10px] text-[var(--text-tertiary)]">
                      Default tool permissions
                    </div>
                  </div>
                </button>
              </div>
            )}
          </div>
        </div>

        {/* Right: detail panel */}
        <div className={cn("min-w-0 flex-1 overflow-y-auto bg-[var(--bg-primary)]", mobileDetail ? "block" : "hidden md:block")}>
          {mobileDetail && (
            <button type="button" onClick={() => { setSelectedName(null); cancelForm(); }} className="md:hidden flex items-center gap-1 px-4 pt-4 text-sm text-[var(--text-secondary)]">
              <ArrowLeft size={16} /> {tr("agentsPage.title")}
            </button>
          )}
          {editingDefault && (
            <div className="max-w-2xl mx-auto p-4 sm:p-6">
              <h2 className="text-lg font-semibold text-[var(--text-primary)] mb-4">
                {tr("agentsPage.defaultPermissions")}
              </h2>
              <p className="text-xs text-[var(--text-tertiary)] mb-4">
                {tr("agentsPage.defaultPermissionsDesc")}
              </p>
              <div className="space-y-1">
                {(toolInfoList.length > 0 ? toolInfoList : AVAILABLE_TOOLS.map((t) => ({ name: t, description: "", default_permission: "auto" as Permission }))).map((ti) => {
                  const perm = defaultForm[ti.name];
                  const resolved: Permission = perm || (ti.default_permission as Permission) || "auto";
                  return (
                    <div key={ti.name} className="flex items-center gap-2">
                      <span className="text-[10px] font-mono w-28 shrink-0 truncate text-[var(--text-secondary)]">
                        {ti.name}
                      </span>
                      {(["auto", "confirm", "deny"] as Permission[]).map((p) => (
                        <button
                          key={p}
                          type="button"
                          onClick={() => setDefaultForm({ ...defaultForm, [ti.name]: p })}
                          className={cn(
                            "text-[9px] px-1.5 py-0.5 rounded font-medium border transition-colors",
                            resolved === p ? PERM_COLORS_ACTIVE[p] : PERM_COLORS[p],
                          )}
                        >
                          {PERM_LABELS[p]}
                        </button>
                      ))}
                    </div>
                  );
                })}
              </div>
              <div className="flex gap-2 pt-4">
                <Button variant="brand" loading={saving} onClick={handleSaveDefault}>
                  {tr("agentForm.save")}
                </Button>
                <Button variant="ghost" onClick={cancelForm}>
                  {tr("agentForm.cancel")}
                </Button>
              </div>
              {error && <p className="mt-2 text-xs text-red-400">{error}</p>}
            </div>
          )}
          {!selected && !showCreate && !editingDefault && (
            <div className="flex items-center justify-center h-full">
              <EmptyState
                icon={
                  <span className="text-3xl">
                    {agents.length > 0 ? "👈" : "🤖"}
                  </span>
                }
                title={agents.length > 0 ? tr("agentsPage.selectAgent") : tr("agentsPage.noAgents")}
                description={
                  agents.length > 0
                    ? tr("agentsPage.selectAgentDesc")
                    : tr("agentsPage.createFirstAgent")
                }
                action={
                  agents.length === 0 ? (
                    <Button variant="brand" size="sm" onClick={startCreate}>
                      <Plus size={14} /> {tr("agentsPage.createNew")}
                    </Button>
                  ) : undefined
                }
              />
            </div>
          )}

          {showCreate && (
            <div className="max-w-lg mx-auto p-4 sm:p-6">
              <h2 className="text-sm font-semibold text-[var(--text-primary)] mb-4">
                {tr("agentsPage.createNew")}
              </h2>
              {error && (
                <div className="mb-3 px-3 py-2 rounded-lg bg-[var(--danger-bg)] border border-[var(--danger-border)] text-xs text-[var(--danger)]">
                  {error}
                </div>
              )}
              {renderForm()}
            </div>
          )}

          {selected && !showCreate && (
            <div className="p-4 sm:p-6">
              {error && (
                <div className="mb-3 px-3 py-2 rounded-lg bg-[var(--danger-bg)] border border-[var(--danger-border)] text-xs text-[var(--danger)]">
                  {error}
                </div>
              )}

              {editing ? (
                <>
                  <h2 className="text-sm font-semibold text-[var(--text-primary)] mb-4">
                    {tr("agentsPage.editAgent", { name: selected.display_name })}
                  </h2>
                  {renderForm()}
                </>
              ) : (
                <>
                  {/* Agent header */}
                  <div className="flex flex-wrap items-start gap-3 sm:gap-4 mb-5">
                    <span className="text-3xl w-14 h-14 rounded-xl flex items-center justify-center shrink-0 bg-[var(--bg-tertiary)] border border-[var(--border)]">
                      {selected.icon || "🤖"}
                    </span>
                    <div className="flex-1 min-w-0">
                      <h2 className="text-lg font-semibold text-[var(--text-primary)]">
                        {selected.display_name}
                      </h2>
                      <div className="flex items-center gap-2 mt-1 flex-wrap">
                        <code className="text-[11px] font-mono text-[var(--text-tertiary)] bg-[var(--bg-tertiary)] px-1.5 py-0.5 rounded">
                          {selected.name}
                        </code>
                        {selected.runtime === "acp" && (
                          <span className="text-[10px] px-1.5 py-0.5 rounded font-medium bg-violet-500/15 text-violet-400 border border-violet-500/30">
                            {tr("agentForm.acpBadges")}
                          </span>
                        )}
                        {selected.model && (
                          <span className="text-[10px] px-1.5 py-0.5 rounded font-mono bg-[var(--accent-bg)] text-[var(--accent)]">
                            {selected.model}
                          </span>
                        )}
                      </div>
                    </div>
                    <div className="flex items-center gap-1.5 shrink-0">
                      <Button
                        size="xs"
                        variant="ghost"
                        title={tr("common.edit", "Edit")}
                        aria-label={tr("common.edit", "Edit")}
                        onClick={() => startEdit()}
                      >
                        <Pencil size={12} />
                      </Button>
                      <button
                        onClick={() => handleToggle(selected)}
                        title={selected.enabled ? tr("agentsPage.disable") : tr("agentsPage.enable")}
                        className={cn(
                          "flex items-center gap-1 h-7 px-2.5 rounded-md text-[11px] font-medium border transition-colors",
                          selected.enabled
                            ? "bg-[var(--success-bg)] text-[var(--success)] border-[var(--success-border)] hover:bg-[var(--success)] hover:text-white"
                            : "bg-[var(--bg-elevated)] text-[var(--text-tertiary)] border-[var(--border)] hover:text-[var(--text-secondary)]",
                        )}
                      >
                        {selected.enabled ? (
                          <ToggleRight size={14} />
                        ) : (
                          <ToggleLeft size={14} />
                        )}
                        {selected.enabled ? tr("agentsPage.on") : tr("agentsPage.off")}
                      </button>
                      {!selected.is_default && (
                        <Button
                          size="xs"
                          variant="ghost"
                          title={tr("common.delete", "Delete")}
                          aria-label={tr("common.delete", "Delete")}
                          onClick={() => setDeleteTarget(selected)}
                          className="text-[var(--danger)] hover:text-[var(--danger)] hover:bg-[var(--danger-bg)]"
                        >
                          <Trash2 size={12} />
                        </Button>
                      )}
                    </div>
                  </div>

                  {/* Details */}
                  <div className="space-y-4">
                    {selected.runtime === "acp" && (
                      <div className="rounded-lg border border-[var(--border)] bg-[var(--bg-secondary)] p-3 space-y-3">
                        <div className="flex items-start justify-between gap-3">
                          <div className="min-w-0">
                            <div className="text-[11px] font-semibold text-[var(--text-primary)]">
                              {tr("agentsPage.connectionTitle")}
                            </div>
                            <div className="mt-0.5 text-[11px] text-[var(--text-secondary)] leading-relaxed">
                              {tr(AVAILABILITY[selected.availability || "unchecked"].label)}
                            </div>
                          </div>
                          <Button
                            size="xs"
                            variant="brand"
                            disabled={!selected.enabled || checking !== null}
                            onClick={() => handleCheck(selected)}
                          >
                            {checking === selected.name
                              ? tr("agentsPage.checking")
                              : tr(selected.availability === "verification_required" ? "agentsPage.recheckConnection" : "agentsPage.checkConnection")}
                          </Button>
                        </div>

                        {checkError && (
                          <p className="text-[11px] text-[var(--danger)]">{checkError}</p>
                        )}

                        {!selected.enabled && (
                          <p className="text-[11px] text-[var(--text-tertiary)]">
                            {tr("agentsPage.enableBeforeCheck")}
                          </p>
                        )}
                        {selected.availability === "auth_required" && (
                          <p className="text-[11px] text-[var(--text-secondary)]">
                            {tr("agentsPage.loginHint")}
                          </p>
                        )}

                        {selectedAccountCheck?.unavailable && selected.enabled && (
                          <p className="text-[11px] text-[var(--text-secondary)]">{tr("agentsPage.accountCheckUnavailable")}</p>
                        )}
                        {selected.availability === "verification_required" && (
                          <div className="space-y-2 text-[11px] text-[var(--text-secondary)]">
                            {selectedAccountCheck?.verificationUrl ? (
                              <>
                                <p>{tr("agentsPage.verificationHint")}</p>
                                <a
                                  href={selectedAccountCheck.verificationUrl}
                                  target="_blank"
                                  rel="noopener noreferrer"
                                  className="inline-block rounded-md border border-[var(--brand)] px-2 py-1 font-medium text-[var(--brand)] hover:bg-[var(--brand)]/10"
                                >
                                  {tr("agentsPage.verifyGoogleAccount")}
                                </a>
                              </>
                            ) : (
                              <p>{tr(selectedAccountCheck && !selectedAccountCheck.unavailable
                                ? "agentsPage.verificationLinkUnavailable" : "agentsPage.verificationRecheckHint")}</p>
                            )}
                          </div>
                        )}

                        {/* Launch details the user is trusting when they enable this agent */}
                        <div className="rounded-md bg-[var(--bg-tertiary)] border border-[var(--border)] p-2.5">
                          <div className="text-[10px] font-semibold uppercase tracking-wider text-[var(--text-tertiary)] mb-1.5">
                            {tr("agentsPage.launchTitle")}
                          </div>
                          <code className="block text-[11px] font-mono text-[var(--text-primary)] break-all">
                            {(selected.launch?.argv || []).join(" ") || tr("agentsPage.launchUnavailable")}
                          </code>
                          <div className="mt-1.5 text-[10px] text-[var(--text-tertiary)]">
                            {tr("agentsPage.launchCwdHint")}
                          </div>
                        </div>

                        {/* Session mode: how much the agent does without asking */}
                        {!editing && (
                          <div>
                            <div className="text-[10px] font-semibold uppercase tracking-wider text-[var(--text-tertiary)] mb-1.5">
                              {tr("agentsPage.sessionMode")}
                            </div>
                            <div className="flex flex-wrap gap-1">
                              {SESSION_MODES.map((m) => (
                                <button
                                  key={m}
                                  type="button"
                                  disabled={saving}
                                  onClick={async () => {
                                    setSaving(true);
                                    try {
                                      const updated = await updateAgentProfile(selected.name, {
                                        runtime_config: { session_mode: m },
                                      });
                                      setAgents((prev) => prev.map((x) => (x.name === updated.name ? updated : x)));
                                    } catch (e: any) {
                                      setCheckError(e?.message || tr("agents.saveFailed"));
                                    } finally {
                                      setSaving(false);
                                    }
                                  }}
                                  className={cn(
                                    "text-[10px] px-2 py-1 rounded font-medium border transition-colors disabled:opacity-50",
                                    (selected.launch?.session_mode || "default") === m
                                      ? "bg-blue-500/15 text-blue-400 border-blue-500/40"
                                      : "border-[var(--border)] text-[var(--text-tertiary)] hover:text-[var(--text-secondary)]",
                                  )}
                                >
                                  {tr(`agentsPage.mode_${m.replace("-", "_")}`)}
                                </button>
                              ))}
                            </div>
                            <p className="mt-1.5 text-[10px] text-[var(--text-tertiary)] leading-relaxed">
                              {tr("agentsPage.sessionModeHint")}
                            </p>
                          </div>
                        )}
                      </div>
                    )}
                    <div>
                      <label className="text-[10px] font-semibold uppercase tracking-wider text-[var(--text-tertiary)]">
                        {tr("agentsPage.detailRole")}
                      </label>
                      <p className="text-sm text-[var(--text-primary)] mt-1">
                        {selected.role}
                      </p>
                    </div>
                    <div>
                      <label className="text-[10px] font-semibold uppercase tracking-wider text-[var(--text-tertiary)]">
                        {tr("agentsPage.detailGoal")}
                      </label>
                      <p className="text-sm text-[var(--text-secondary)] mt-1 whitespace-pre-wrap leading-relaxed">
                        {selected.goal}
                      </p>
                    </div>
                    {selected.backstory && (
                      <div>
                        <label className="text-[10px] font-semibold uppercase tracking-wider text-[var(--text-tertiary)]">
                          {tr("agentsPage.detailBackstory")}
                        </label>
                        <p className="text-sm text-[var(--text-secondary)] mt-1 whitespace-pre-wrap leading-relaxed">
                          {selected.backstory}
                        </p>
                      </div>
                    )}
                    {(() => {
                      const perms = selected.tool_permissions || {};
                      const auto = Object.entries(perms).filter(([, v]) => v === "auto");
                      const confirmed = Object.entries(perms).filter(([, v]) => v === "confirm");
                      if (!auto.length && !confirmed.length) return null;
                      return (
                        <div>
                          <label className="text-[10px] font-semibold uppercase tracking-wider text-[var(--text-tertiary)]">
                            {tr("agentsPage.detailPermissions")}
                          </label>
                          <div className="flex flex-wrap gap-1 mt-1.5">
                            {auto.map(([t]) => (
                              <span key={t} className="text-[10px] px-1.5 py-0.5 rounded font-mono bg-emerald-500/15 text-emerald-400 border border-emerald-500/30">
                                {t}
                              </span>
                            ))}
                            {confirmed.map(([t]) => (
                              <span key={t} className="text-[10px] px-1.5 py-0.5 rounded font-mono bg-amber-500/15 text-amber-400 border border-amber-500/30">
                                {t} ({tr("agentsPage.permissionConfirm").trim()})
                              </span>
                            ))}
                          </div>
                        </div>
                      );
                    })()}

                    {/* Stats + Growth Chart */}
                    {learningAgents.includes(selected.name) && (
                      <div className="mt-2 pt-4 border-t border-[var(--border)]">
                        <div className="flex items-center gap-2 mb-3">
                          <Activity size={13} className="text-[var(--text-tertiary)]" />
                          <span className="text-[11px] font-semibold uppercase tracking-wider text-[var(--text-secondary)]">
                            {tr("agentsPage.statistics")}
                          </span>
                        </div>
                        {loadingLearn && (
                          <div className="flex items-center gap-2 py-2 text-xs text-[var(--text-tertiary)]">
                            <Loader2 size={12} className="animate-spin" /> {tr("agentsPage.loading")}
                          </div>
                        )}
                        {agentStats && !loadingLearn && (
                          <div className="flex flex-col lg:flex-row gap-4">
                            {/* Stats grid */}
                            <div className="grid grid-cols-2 gap-2 min-w-[200px]">
                              <div className="rounded-lg bg-[var(--bg-tertiary)] border border-[var(--border)] px-3 py-2 text-center">
                                <div className="text-lg font-semibold text-[var(--text-primary)]">
                                  {agentStats.total}
                                </div>
                                <div className="text-[10px] text-[var(--text-tertiary)]">{tr("agentsPage.statTasks")}</div>
                              </div>
                              <div className="rounded-lg bg-[var(--bg-tertiary)] border border-[var(--border)] px-3 py-2 text-center">
                                <div className="text-lg font-semibold text-[var(--success)]">
                                  {agentStats.success_rate}%
                                </div>
                                <div className="text-[10px] text-[var(--text-tertiary)]">{tr("agentsPage.statSuccess")}</div>
                              </div>
                              <div className="rounded-lg bg-[var(--bg-tertiary)] border border-[var(--border)] px-3 py-2 text-center">
                                <div className="text-lg font-semibold text-[var(--text-primary)]">
                                  {agentStats.avg_elapsed}s
                                </div>
                                <div className="text-[10px] text-[var(--text-tertiary)]">{tr("agentsPage.statAvgTime")}</div>
                              </div>
                              <div className="rounded-lg bg-[var(--bg-tertiary)] border border-[var(--border)] px-3 py-2 text-center">
                                <div className="text-lg font-semibold text-[var(--text-primary)]">
                                  {agentStats.avg_tokens}
                                </div>
                                <div className="text-[10px] text-[var(--text-tertiary)]">{tr("agentsPage.statAvgTokens")}</div>
                              </div>
                            </div>
                            {/* Growth chart */}
                            {growthData.length > 0 && (
                              <div className="flex-1 min-w-0">
                                <Suspense fallback={<div className="h-32 animate-pulse" />}>
                                  <AgentGrowthChart agentName={selected.name} displayName={selected.display_name} />
                                </Suspense>
                              </div>
                            )}
                          </div>
                        )}
                        {!agentStats && !loadingLearn && (
                          <p className="text-[11px] text-[var(--text-tertiary)]">{tr("agentsPage.noData")}</p>
                        )}
                      </div>
                    )}

                    {/* Recent Runs */}
                    {learningAgents.includes(selected.name) && (
                      <div className="mt-2 pt-4 border-t border-[var(--border)]">
                        <div className="flex items-center gap-2 mb-3">
                          <Clock size={13} className="text-[var(--text-tertiary)]" />
                          <span className="text-[11px] font-semibold uppercase tracking-wider text-[var(--text-secondary)]">
                            {tr("agentsPage.recentRuns")}
                          </span>
                        </div>
                        {loadingRuns && (
                          <div className="flex items-center gap-2 py-2 text-xs text-[var(--text-tertiary)]">
                            <Loader2 size={12} className="animate-spin" /> {tr("agentsPage.loading")}
                          </div>
                        )}
                        {!loadingRuns && recentRuns.length === 0 && (
                          <p className="text-[11px] text-[var(--text-tertiary)]">{tr("agentsPage.noRuns")}</p>
                        )}
                        {!loadingRuns && recentRuns.length > 0 && (
                          <div className="space-y-1">
                            {recentRuns.map((run) => (
                              <div
                                key={run.id}
                                className="flex items-center gap-3 px-3 py-2 rounded-lg bg-[var(--bg-tertiary)]"
                              >
                                {run.status === "completed" ? (
                                  <Check size={12} className="shrink-0 text-[var(--success)]" />
                                ) : run.status === "failed" || run.status === "interrupted" ? (
                                  <X size={12} className="shrink-0 text-[var(--danger)]" />
                                ) : (
                                  <Circle size={8} className="shrink-0 text-[var(--text-tertiary)]" />
                                )}
                                <span className="text-xs flex-1 truncate text-[var(--text-secondary)]">
                                  {run.task_summary || tr("agentsPage.noSummary")}
                                </span>
                                <span className="text-[10px] font-mono tabular-nums text-[var(--text-tertiary)] shrink-0">
                                  {run.elapsed?.toFixed(1)}s
                                </span>
                              </div>
                            ))}
                          </div>
                        )}
                      </div>
                    )}
                  </div>
                </>
              )}
            </div>
          )}
        </div>
      </div>

      <ConfirmDialog
        open={!!deleteTarget}
        onOpenChange={(o) => !o && setDeleteTarget(null)}
        title={tr("agentsPage.deleteConfirm", { name: deleteTarget?.display_name || "" })}
        description={tr("agentsPage.deleteDesc")}
        confirmText={tr("common.delete")}
        tone="danger"
        onConfirm={handleDelete}
      />
    </div>
  );
}
