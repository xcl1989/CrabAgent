import { api } from "./client";

export interface AgentMonitorInfo {
  session_id: string;
  model: string;
  status: string;
  started_at: number;
  elapsed: number;
  workspace?: string;
  title?: string;
}

export async function getAgentMonitor(signal?: AbortSignal): Promise<AgentMonitorInfo[]> {
  return api.get<AgentMonitorInfo[]>("/agents/monitor", undefined, signal);
}

export type AgentSummaryStatus = "idle" | "thinking" | "working" | "waiting" | "error" | "completed";

export interface AgentMonitorSummary {
  status: AgentSummaryStatus;
  priority: number;
  count: number;
  message: string;
  target: {
    session_id: string;
    title: string;
    request_type: "confirm" | "input" | null;
    tool_name?: string;
  } | null;
  updated_at: number;
}

export async function getAgentMonitorSummary(): Promise<AgentMonitorSummary> {
  return api.get<AgentMonitorSummary>("/agents/monitor/summary");
}

export interface GlobalSSEEvent {
  type: string;
  data: Record<string, unknown>;
  timestamp: number;
}

export interface PipelineStartData {
  total_steps: number;
  step_ids: string[];
  step_agents: Record<string, string>;
  step_tasks: Record<string, string>;
  pipeline_run_id?: number;
}

export interface PipelineStepData {
  step_id: string;
  agent_name: string;
  task?: string;
  result?: string;
  elapsed?: number;
}

export interface PipelineEndData {
  completed: string[];
  failed: string[];
  total: number;
  total_elapsed?: number;
  success_count?: number;
  fail_count?: number;
}

export type PipelineSSEEvent =
  | { type: "pipeline_start"; data: PipelineStartData; timestamp: number }
  | { type: "pipeline_step_start"; data: PipelineStepData; timestamp: number }
  | { type: "pipeline_step_end"; data: PipelineStepData; timestamp: number }
  | { type: "pipeline_end"; data: PipelineEndData; timestamp: number };

export interface GlobalSSEHandle {
  close: () => void;
}

type GlobalSSEListener = (event: GlobalSSEEvent) => void;

let sharedGlobalES: EventSource | null = null;
let sharedGlobalToken: string | null = null;
let tokenSyncInstalled = false;
const globalListeners = new Set<GlobalSSEListener>();

function readValidToken(): string | null {
  const raw = localStorage.getItem("crab_token");
  if (!raw) return null;
  const trimmed = raw.trim();
  if (!trimmed || trimmed === "undefined" || trimmed === "null") return null;
  return trimmed;
}

function closeSharedGlobalES() {
  if (sharedGlobalES) {
    sharedGlobalES.close();
    sharedGlobalES = null;
    sharedGlobalToken = null;
  }
}

function syncSharedGlobalESToken() {
  if (globalListeners.size === 0) return;
  const nextToken = readValidToken();
  if (!nextToken) {
    closeSharedGlobalES();
  } else if (nextToken !== sharedGlobalToken) {
    ensureSharedGlobalES(nextToken);
  }
}

function ensureTokenSync() {
  if (tokenSyncInstalled || typeof window === "undefined") return;
  tokenSyncInstalled = true;
  window.addEventListener("storage", (event) => {
    if (event.key === "crab_token") syncSharedGlobalESToken();
  });
  window.addEventListener("crab_token_changed", syncSharedGlobalESToken);
}

function ensureSharedGlobalES(token: string): EventSource {
  if (
    sharedGlobalES &&
    sharedGlobalToken === token &&
    sharedGlobalES.readyState !== EventSource.CLOSED
  ) {
    return sharedGlobalES;
  }
  closeSharedGlobalES();
  const url = `/api/events/global?token=${encodeURIComponent(token)}`;
  const es = new EventSource(url);
  es.onmessage = (e) => {
    let event: GlobalSSEEvent;
    try {
      event = JSON.parse(e.data) as GlobalSSEEvent;
    } catch {
      return; // ignore non-JSON (keepalive, etc.)
    }
    for (const listener of Array.from(globalListeners)) {
      try {
        listener(event);
      } catch {
        // Isolate subscriber errors so other listeners continue receiving events.
      }
    }
  };
  sharedGlobalES = es;
  sharedGlobalToken = token;
  return es;
}

/**
 * Subscribe to the per-window shared `/api/events/global` EventSource.
 * Multiple consumers in the same window share one underlying HTTP connection
 * to avoid exhausting Chromium's 6-connections-per-origin HTTP/1.1 pool.
 */
export function connectGlobalSSE(onEvent: GlobalSSEListener): GlobalSSEHandle | null {
  const token = readValidToken();
  if (!token) return null; // Not authenticated — don't hammer the API with 401s
  ensureTokenSync();
  globalListeners.add(onEvent);
  ensureSharedGlobalES(token);
  let closed = false;
  return {
    close() {
      if (closed) return;
      closed = true;
      globalListeners.delete(onEvent);
      if (globalListeners.size === 0) {
        closeSharedGlobalES();
      }
    },
  };
}
