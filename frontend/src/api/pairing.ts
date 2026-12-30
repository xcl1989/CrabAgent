import { api } from "./client";

export interface LinkConfig {
  /** Primary address (Tailscale when available). */
  server_url: string;
  /** Additional addresses the phone may try, e.g. the LAN IP. */
  extra_urls: string[];
  default_workspace: string;
  /** Explicit whitelist of workspaces mobile may see and hand off to. Empty = auto. */
  allowed_workspaces: string[];
}

export interface PairResponse {
  code: string;
  qr_svg: string;
  expires_in: number;
  server_url: string;
  server_urls: string[];
}

export interface DeviceInfo {
  id: number;
  name: string;
  kind: string;
  created_at: string;
  last_used_at: string | null;
}

export function getLinkConfig(): Promise<LinkConfig> {
  return api.get("/pairing/config");
}

export function updateLinkConfig(config: LinkConfig): Promise<LinkConfig> {
  return api.put("/pairing/config", config);
}

export function createPairingCode(): Promise<PairResponse> {
  return api.post("/pairing/code", {});
}

export function listDevices(): Promise<DeviceInfo[]> {
  return api.get("/pairing/devices");
}

export function revokeDevice(id: number): Promise<{ status: string }> {
  return api.del(`/pairing/devices/${id}`);
}

export interface TailnetInfo {
  installed: boolean;
  logged_in: boolean;
  server_url: string;
  dns_name: string;
  magic_dns_suffix: string;
  serve_configured: boolean;
  serve_target: string;
  http_url?: string;
  tailscale_ip_url?: string;
  lan_url: string;
  hint: string;
}

export function getTailnetStatus(): Promise<TailnetInfo> {
  return api.get("/tailscale/status");
}

export interface EnableServeResult {
  /** "ok" when enabled; "needs_consent" when the user must approve in the browser. */
  status: "ok" | "needs_consent";
  command: string;
  output: string;
}

export function enableServe(): Promise<EnableServeResult> {
  return api.post("/tailscale/enable-serve", {});
}
