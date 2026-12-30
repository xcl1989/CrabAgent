import { api } from "./client";

// ── DeepSeek (legacy summary) ──

export interface DeepSeekBalanceInfo {
  currency: string;
  total: string;
  granted: string;
  topped_up: string;
}

export interface DeepSeekQuota {
  is_available: boolean;
  balances: DeepSeekBalanceInfo[];
}

// ── Zhipu (legacy summary) ──

export interface ZhipuTokenLimit {
  percentage: number;
  unit: number;
  number: number;
  nextResetTime?: number;
  label: string;
}

export interface ZhipuTimeLimit {
  percentage: number;
  usage: number;
  currentValue: number;
  remaining: number;
  nextResetTime?: number;
  usageDetails?: { code: string; usage: number }[];
}

export interface ZhipuQuota {
  level: string;
  token_limits: ZhipuTokenLimit[];
  time_limit: ZhipuTimeLimit | null;
}

export interface OpenCodeGoWindow {
  status: string;
  percent: number;
  resetsAt: string | null;
}

export interface OpenCodeGoQuota {
  rolling: OpenCodeGoWindow;
  weekly: OpenCodeGoWindow;
  monthly: OpenCodeGoWindow;
}

// ── Normalized (remaining-first quota vs monetary balance) ──

export interface NormalizedQuotaWindow {
  id: string;
  label: string;
  group?: string;
  remaining_percent: number;
  used_percent: number;
  remaining_value?: number | null;
  limit_value?: number | null;
  unit?: string;
  reset_at?: string | null;
  reset_after_seconds?: number | null;
}

export interface NormalizedCredits {
  unlimited: boolean;
  has_credits: boolean;
  balance: string;
}

export interface NormalizedBankedResetCredit {
  id?: string;
  reset_type?: string;
  expires_at?: string;
}

export interface NormalizedBankedResets {
  available_count?: number;
  credits?: NormalizedBankedResetCredit[];
}

export interface NormalizedProviderQuota {
  kind: "quota" | "balance";
  provider_name: string;
  display_name: string;
  provider_type: "deepseek" | "zhipu" | "opencode-go" | "chatgpt" | "acp" | string;
  status: "ok" | "warning" | "critical" | "exhausted" | "unavailable";
  status_label: string;
  plan: string;
  account: string;
  windows: NormalizedQuotaWindow[];
  balances: DeepSeekBalanceInfo[];
  credits?: NormalizedCredits | null;
  banked_resets?: NormalizedBankedResets | null;
  error?: string | null;
  updated_at?: string;
}

// ── Unified ──

export interface ProviderQuota {
  provider_type: "deepseek" | "zhipu" | "opencode-go" | "chatgpt";
  raw: Record<string, unknown>;
  summary: DeepSeekQuota | ZhipuQuota | OpenCodeGoQuota | Record<string, unknown>;
  normalized?: NormalizedProviderQuota;
}

export interface BatchQuotaError {
  provider_name: string;
  display_name: string;
  provider_type: string;
  error: string;
}

export interface BatchProviderQuotas {
  items: NormalizedProviderQuota[];
  errors: BatchQuotaError[];
}

export function getProviderQuota(name: string): Promise<ProviderQuota> {
  return api.get("/providers/quota", { name });
}

export function listProviderQuotas(includeAcp = true): Promise<BatchProviderQuotas> {
  return api.get("/providers/quotas", { include_acp: includeAcp ? "true" : "false" });
}
