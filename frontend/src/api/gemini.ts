import { api } from "./client";

export interface GeminiAuthStatus {
  authenticated: boolean;
  email?: string;
  expires_at?: number | null;
  error?: string | null;
}

export interface GeminiStartAuth {
  auth_url: string;
  state: string;
  expires_in: number;
  /** True when the server can capture Google's loopback redirect itself. */
  loopback: boolean;
  redirect_uri: string;
}

export interface GeminiQuotaBucket {
  model_id: string;
  token_type: string;
  remaining_fraction: number | null;
  remaining_amount: string;
  reset_time: string;
}

/** One window of the official `retrieveUserQuotaSummary` (weekly / 5h). */
export interface GeminiSummaryBucket {
  id: string;
  name: string;
  /** "weekly" | "5h" */
  window: string;
  remaining_fraction: number | null;
  /** Empty when the window has not started (nothing consumed yet). */
  reset_time: string;
  description: string;
}

export interface GeminiSummaryGroup {
  id: string;
  name: string;
  description: string;
  buckets: GeminiSummaryBucket[];
}

export interface GeminiQuotaSummary {
  groups: GeminiSummaryGroup[];
  description: string;
}

/** Rows for the usage bars: one per (group, window) from the official summary,
 *  or the 5-hour pools folded from fine-grained buckets on older backends. */
export interface GeminiQuotaGroup {
  id: string;
  name: string;
  models: string[];
  model_count: number;
  /** Minimum remaining fraction across the family (first bucket to run dry). */
  remaining_fraction: number | null;
  reset_time: string;
  /** "weekly" | "5h" | "" (legacy folded pool) */
  window?: string;
  description?: string;
}

export interface GeminiAccountInfo {
  email: string;
  name: string;
  tier: string;
  tier_name: string;
  project: string;
  quota: GeminiQuotaBucket[];
  groups: GeminiQuotaGroup[];
  /** Official summary with weekly + 5h per model group (null if RPC unavailable). */
  summary?: GeminiQuotaSummary | null;
  /** Earliest five-hour reset ≈ when the current sprint window rolls. */
  window_reset_time: string;
  error?: string | null;
}

export function getAuthStatus(): Promise<GeminiAuthStatus> {
  return api.get("/gemini/auth/status");
}

export function startAuth(): Promise<GeminiStartAuth> {
  return api.post("/gemini/auth/start", {});
}

/** Long-poll one slice (~110 s) for Google's loopback redirect. */
export function waitAuth(state: string, timeout = 110): Promise<GeminiAuthStatus> {
  return api.post("/gemini/auth/wait", { state, timeout });
}

export function exchangeAuth(state: string, code: string): Promise<GeminiAuthStatus> {
  return api.post("/gemini/auth/exchange", { state, code });
}

export function logout(): Promise<void> {
  return api.post("/gemini/auth/logout", {});
}

export function getAccountInfo(): Promise<GeminiAccountInfo> {
  return api.get("/gemini/account");
}

export function listModels(): Promise<{ id: string; owned_by: string }[]> {
  return api.get("/gemini/models");
}
