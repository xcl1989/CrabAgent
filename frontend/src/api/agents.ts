import { api } from "./client";

export interface AgentProfile {
  id: number;
  name: string;
  display_name: string;
  role: string;
  goal: string;
  backstory: string;
  model: string;
  allow_delegation: boolean;
  enabled: boolean;
  icon: string;
  is_default: boolean;
  tools: string[];
  tool_permissions: Record<string, string>;
  created_at: string;
  /** "llm" (default) | "acp" — external Agent Client Protocol agent (e.g. Antigravity). */
  runtime?: string;
  /** For ACP agents: { command, args, default_model?, thinking_level?, session_mode?, env? }. */
  runtime_config?: Record<string, unknown>;
  /** External agents only: why it can / cannot run right now. */
  availability?: "disabled" | "missing_binary" | "unchecked" | "ready" | "auth_required" | "verification_required" | "check_failed";
  /** The bundled Antigravity entry: cannot be deleted, its launch command is fixed. */
  is_preset?: boolean;
  /** External agents: resolved launch details for review, plus the check fingerprint. */
  launch?: {
    argv: string[] | null;
    identity: string | null;
    check_status: string | null;
    trusted: boolean;
    command: string;
    session_mode: string;
  } | null;
}

export interface CreateAgentRequest {
  name: string;
  display_name: string;
  role: string;
  goal: string;
  backstory?: string;
  model?: string;
  icon?: string;
  allow_delegation?: boolean;
  tool_permissions?: Record<string, string>;
  /** "llm" (default) | "acp" for a custom external agent (admin only). */
  runtime?: string;
  /** Custom external agents: { command: "/abs/path", args: [...] }. */
  runtime_config?: Record<string, unknown>;
}

export interface UpdateAgentRequest {
  display_name?: string;
  role?: string;
  goal?: string;
  backstory?: string;
  model?: string;
  icon?: string;
  allow_delegation?: boolean;
  enabled?: boolean;
  tool_permissions?: Record<string, string>;
  /** ACP agents only: partial merge of { default_model?, thinking_level?, session_mode?, env? }. */
  runtime_config?: Record<string, unknown>;
}

/** One quota window as printed by `agy usage` (weekly / five-hour pools). */
export interface AcpUsageWindow {
  pool: string;
  label: string;
  kind: "weekly" | "five_hour" | "other";
  remaining_percent: number;
  /** ISO timestamp of the next reset; null when none is scheduled. */
  resets_at: string | null;
}

export interface AcpModelCatalogue {
  available: boolean;
  models: Array<{ id: string; name: string }>;
  thinking_levels: string[];
  default_model: string;
  default_thinking_level: string;
  /** Remaining account quota (null when `agy usage` is unavailable). */
  usage: { windows: AcpUsageWindow[]; fetched_at: number } | null;
  verification_required?: boolean;
}

/** Models / thinking levels an external (ACP) agent may use for the signed-in account. */
export function getAcpModelCatalogue(agent = "antigravity"): Promise<AcpModelCatalogue> {
  return api.get(`/agents/acp/models?agent=${encodeURIComponent(agent)}`);
}

export function listAgentProfiles(): Promise<AgentProfile[]> {
  return api.get("/agents");
}

export function createAgentProfile(req: CreateAgentRequest): Promise<AgentProfile> {
  return api.post("/agents", req);
}

export function updateAgentProfile(name: string, req: UpdateAgentRequest): Promise<AgentProfile> {
  return api.patch(`/agents/${name}`, req);
}

export function deleteAgentProfile(name: string): Promise<void> {
  return api.del(`/agents/${name}`);
}

/**
 * Run one explicit connection check for an external agent. Launches its own binary
 * briefly (no prompt, no credentials handled here) and records the result bound to the
 * launch identity. Pass the `identity` from the profile so a config edited elsewhere
 * cannot be confirmed under stale details.
 */
export interface AcpCheckResult extends AgentProfile {
  verification_url: string | null;
  account_check: "verified" | "verification_required" | "unavailable" | null;
}

export function checkAcpAgent(name: string, identity?: string | null): Promise<AcpCheckResult> {
  return api.post(`/agents/${encodeURIComponent(name)}/acp/check`, { identity: identity ?? null });
}

export interface AgentMemoryItem {
  key: string;
  category: string;
  content: string;
  importance: number;
  source: string;
  task_category: string;
  access_count: number;
  created_at: string | null;
}

export interface AgentTaskStats {
  total: number;
  success_rate: number;
  avg_elapsed: number;
  avg_tokens: number;
}

export function listLearningAgents(): Promise<string[]> {
  return api.get("/agents/learning-agents");
}

export function listAgentMemory(agent_name: string, limit = 20): Promise<AgentMemoryItem[]> {
  return api.get(`/agents/memory?agent_name=${encodeURIComponent(agent_name)}&limit=${limit}`);
}

export function deleteAgentMemory(key: string): Promise<void> {
  return api.del(`/agents/memory/${encodeURIComponent(key)}`);
}

export function getAgentStats(agent_name: string): Promise<AgentTaskStats> {
  return api.get(`/agents/stats?agent_name=${encodeURIComponent(agent_name)}`);
}

export interface AgentRunSummary {
  id: number;
  user_id: number;
  session_id: string;
  parent_run_id: number | null;
  agent_name: string;
  model: string | null;
  task_summary: string;
  status: string;
  started_at: number;
  finished_at: number | null;
  elapsed: number;
  tokens_used: number;
  iterations: number;
  tool_calls_count: number;
  result_summary: string | null;
  error: string | null;
  metadata: Record<string, unknown> | null;
  created_at: string;
}

export interface ToolCallEntry {
  name: string;
  args: unknown;
  started_at: number;
  result_summary: string | null;
  elapsed: number;
}

export interface AgentRunDetail extends AgentRunSummary {
  tool_calls: ToolCallEntry[] | null;
}

export interface GrowthPoint {
  date: string;
  total: number;
  success_count: number;
  success_rate: number;
  avg_elapsed: number;
  avg_tokens: number;
}

export interface AgentRunsParams {
  agent_name?: string;
  status?: string;
  session_id?: string;
  limit?: number;
  offset?: number;
}

export function listAgentRuns(params?: AgentRunsParams): Promise<AgentRunSummary[]> {
  const search = new URLSearchParams();
  if (params?.agent_name) search.set("agent_name", params.agent_name);
  if (params?.status) search.set("status", params.status);
  if (params?.session_id) search.set("session_id", params.session_id);
  if (params?.limit !== undefined) search.set("limit", String(params.limit));
  if (params?.offset !== undefined) search.set("offset", String(params.offset));
  const qs = search.toString();
  return api.get(`/agents/runs${qs ? `?${qs}` : ""}`);
}

export function getAgentRun(runId: number): Promise<AgentRunDetail> {
  return api.get(`/agents/runs/${runId}`);
}

export function getAgentGrowth(agentName: string, days = 30): Promise<GrowthPoint[]> {
  return api.get(`/agents/${encodeURIComponent(agentName)}/growth?days=${days}`);
}

export interface PipelineHistoryItem extends AgentRunDetail {
  steps: AgentRunSummary[];
}

export function getPipelineHistory(limit = 10): Promise<PipelineHistoryItem[]> {
  return api.get(`/agents/pipelines/history?limit=${limit}`);
}

export interface ToolInfo {
  name: string;
  description: string;
  default_permission: "auto" | "confirm";
}

export function listTools(): Promise<ToolInfo[]> {
  return api.get("/agents/tools");
}

export function getDefaultToolPermissions(): Promise<{ tool_permissions: Record<string, string> }> {
  return api.get("/agents/default-tool-permissions");
}

export function setDefaultToolPermissions(tool_permissions: Record<string, string>): Promise<{ tool_permissions: Record<string, string> }> {
  return api.put("/agents/default-tool-permissions", { tool_permissions });
}

// ─── Project Memory ───

export interface ProjectMemoryData {
  workspace: string;
  tech_stack: string[];
  recent_lessons: string[];
  lesson_count: number;
  last_active: string;
}

export function getProjectMemory(workspace?: string): Promise<ProjectMemoryData> {
  const params = workspace ? `?workspace=${encodeURIComponent(workspace)}` : "";
  return api.get(`/sessions/project-memory${params}`);
}

export function getCurrentWorkspace(): Promise<{ workspace: string }> {
  return api.get("/sessions/current-workspace");
}

// ─── Memory Management (new API) ───

export interface MemoryEntry {
  memory_uid?: string;
  revision?: number;
  epoch?: number;
  summary?: string;
  id: number;
  memory_type: string;
  agent_name: string;
  category: string;
  key: string;
  content: string;
  importance: number;
  confidence: number;
  access_count: number;
  updated_at: string;
  scope?: string;
  workspace_path?: string;
  recall_policy?: string;
}

export function listMemories(params?: {
  memory_type?: string;
  category?: string;
  agent_name?: string;
  workspace?: string;
  q?: string;
  limit?: number;
  offset?: number;
}): Promise<MemoryEntry[]> {
  const search = new URLSearchParams();
  if (params?.memory_type) search.set("memory_type", params.memory_type);
  if (params?.category) search.set("category", params.category);
  if (params?.agent_name) search.set("agent_name", params.agent_name);
  if (params?.workspace) search.set("workspace", params.workspace);
  if (params?.q) search.set("q", params.q);
  if (params?.limit !== undefined) search.set("limit", String(params.limit));
  if (params?.offset !== undefined) search.set("offset", String(params.offset));
  const qs = search.toString();
  return api.get(`/memory${qs ? `?${qs}` : ""}`);
}

export function createMemory(req: {
  memory_type: string;
  agent_name: string;
  category: string;
  key: string;
  content: string;
  importance?: number;
  scope?: string;
  workspace_path?: string;
  recall_policy?: string;
}): Promise<{ status: string; key: string }> {
  return api.post("/memory", req);
}

export function setAutomaticRecall(entry: MemoryEntry, enabled: boolean): Promise<unknown> {
  const params = new URLSearchParams({ memory_id: String(entry.id), recall_policy: enabled ? "query_only" : "manual" });
  return api.patch(`/memory/${encodeURIComponent(entry.key)}?${params}`, {});
}

export function updateMemory(key: string, content: string, importance?: number, memoryId?: number): Promise<{ status: string; key: string }> {
  const params = new URLSearchParams({ content });
  if (importance !== undefined) params.set("importance", String(importance));
  if (memoryId !== undefined) params.set("memory_id", String(memoryId));
  return api.patch(`/memory/${encodeURIComponent(key)}?${params.toString()}`, {});
}

export function deleteMemoryEntry(key: string, memoryId: number): Promise<void> {
  return api.del(`/memory/${encodeURIComponent(key)}?memory_id=${memoryId}`);
}

export function listMemoryArchives(): Promise<{ name: string; count: number }[]> {
  return api.get("/memory/archives/list");
}

export function listArchivedMemories(name: string): Promise<{ id: number; key: string; content: string }[]> {
  return api.get(`/memory/archives/${encodeURIComponent(name)}/entries`);
}

export function restoreArchivedMemory(name: string, id: number): Promise<{ status: string }> {
  return api.post(`/memory/archives/${encodeURIComponent(name)}/restore/${id}`, {});
}

export interface MemoryConsolidationStatus {
  status: "idle" | "running" | "completed" | "failed";
  progress?: { stage: string; completed?: number; total?: number };
  result?: { merged: number; candidates?: number; reason?: string; recall_incomplete?: boolean } | null;
}
export function getMemoryConsolidationStatus(): Promise<MemoryConsolidationStatus> {
  return api.get("/memory/semantic-consolidate/status");
}
export function consolidateMemories(): Promise<MemoryConsolidationStatus> {
  return api.post("/memory/semantic-consolidate", {});
}

// ─── Memory quality report (read-only triage, P1 step 1) ───

export interface QualityFinding {
  paused?: boolean;
  id: number;
  key: string;
  category: string;
  content: string;
  importance: number;
  source_session?: string;
  agent_name?: string;
  access_count?: number;
  created_at: string;
  issues: string[];
  nearest?: { key: string; similarity: number; duplicate: boolean };
}

interface HealthCounts {
  total: number; valid: number; legacy: number; missing: number; invalid: number;
  pairs: number; partial: boolean; paused: number; replaced: number; temporary: number; mixed: number;
}

export interface MemoryQualityReport {
  health?: {
    runtime: {
      configured: string; loaded: string | null; loading: string | null;
      state: 'ready' | 'loading' | 'disabled' | 'dependency' | 'cooldown' | 'failed' | 'idle' | 'mismatch';
      failure: { at: number; model: string; type: string } | null;
    };
    dimension: number | null; pair_limit: number;
    account: HealthCounts; workspaces: (HealthCounts & { path: string })[];
  };
  generated_at: string;
  summary: {
    preferences_flagged: number;
    assistant_behaviour: number;
    conditional_rule: number;
    random_key: number;
    likely_duplicates: number;
    lesson_overflow: number;
  };
  preferences: QualityFinding[];
  lessons: QualityFinding[];
  lesson_writes?: {added: number; distinct: number; duplicate: number; invalid: number; protected: number};
  lesson_threshold?: number;
  lesson_stats?: {agent: string; total: number; active: number; paused: number; repeats: number; overflow: number}[];
}

export function getMemoryQualityReport(): Promise<MemoryQualityReport> {
  return api.get("/memory/quality");
}

export interface RecallPreview {
  enabled: boolean;
  items: { id: number; key: string; summary: string; exact: boolean; terms: string[]; similarity: number | null;
    lifecycle?: "preference" | "decision" | "experience" | "temporary";
    mixed_status?: boolean; age_days?: number | null; time_weight?: number;
  }[];
}

export function previewMemory(query: string, workspace: string, agent: string): Promise<RecallPreview> {
  return api.post("/memory/preview", { query, workspace, agent });
}

export type HistoricalBody = { revision: number; content: string; replaced_at: string };
export type MemoryTimeline = {
  current: MemoryEntry; history: HistoricalBody[];
  relations?: { id: number; key: string; direction: "successor" | "previous" }[];
  suggestions?: { entry: MemoryEntry; similarity: number | null }[];
};
const memoryStamp = (e: MemoryEntry) => ({ uid: e.memory_uid, revision: e.revision, epoch: e.epoch });
export function getMemoryHistory(e: MemoryEntry): Promise<MemoryTimeline> {
  return api.get(`/memory/history/${encodeURIComponent(e.memory_uid!)}`);
}
export function reviseMemory(e: MemoryEntry, change: { content: string } | { restore: number }) {
  return api.post('/memory/content', { ...memoryStamp(e), ...change });
}
export function resolveMemoryConflict(keep: MemoryEntry, pause: MemoryEntry) {
  return api.post('/memory/resolve-conflict', { keep: memoryStamp(keep), pause: memoryStamp(pause) });
}
