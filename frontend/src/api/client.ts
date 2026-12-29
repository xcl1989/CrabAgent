const API_BASE = "/api";

export class ApiError extends Error {
  status: number;
  data: any;
  constructor(message: string, status: number, data: any) {
    super(message);
    this.status = status;
    this.data = data;
  }
}

function normalizeStoredToken(raw: string | null): string | null {
  if (!raw) return null;
  const trimmed = raw.trim();
  if (!trimmed || trimmed === "undefined" || trimmed === "null") {
    return null;
  }
  return trimmed;
}

function readStoredToken(): string | null {
  try {
    const raw = localStorage.getItem("crab_token");
    const valid = normalizeStoredToken(raw);
    if (raw !== null && valid === null) {
      localStorage.removeItem("crab_token");
    }
    return valid;
  } catch {
    return null;
  }
}

function isPetSurface(): boolean {
  try {
    return new URLSearchParams(window.location.search).get("surface") === "pet";
  } catch {
    return false;
  }
}

class ApiClient {
  private token: string | null = null;

  constructor() {
    this.token = readStoredToken();
  }

  setToken(token: string) {
    const valid = normalizeStoredToken(token);
    if (!valid) {
      this.clearToken();
      return;
    }
    this.token = valid;
    localStorage.setItem("crab_token", valid);
    if (typeof window !== "undefined") {
      window.dispatchEvent(new CustomEvent("crab_token_changed"));
    }
  }

  clearToken() {
    this.token = null;
    localStorage.removeItem("crab_token");
    if (typeof window !== "undefined") {
      window.dispatchEvent(new CustomEvent("crab_token_changed"));
    }
  }

  getToken(): string | null {
    const stored = readStoredToken();
    if (stored !== this.token) {
      this.token = stored;
    }
    return this.token;
  }

  private async request<T>(path: string, options: RequestInit = {}): Promise<T> {
    const isFormData = options.body instanceof FormData;
    const headers: Record<string, string> = {
      ...(options.headers as Record<string, string>),
    };
    if (!isFormData) {
      headers["Content-Type"] = "application/json";
    }
    const usedToken = this.getToken();
    if (usedToken) {
      headers["Authorization"] = `Bearer ${usedToken}`;
    }
    const res = await fetch(`${API_BASE}${path}`, { ...options, headers });
    if (res.status === 401) {
      // Another window (e.g. main window after login or password rotation) may
      // have already written a newer token to shared localStorage while this
      // request was in flight. Never clobber that newer token.
      const latestToken = readStoredToken();
      if (latestToken && latestToken !== usedToken) {
        this.token = latestToken;
        throw new Error("Unauthorized");
      }
      // The desktop pet window shares localStorage with the main window and has
      // no login UI of its own. Never trigger a reload loop there — let it fall
      // back cleanly until the main window signs in.
      if (isPetSurface()) {
        this.token = null;
        throw new Error("Unauthorized");
      }
      // Only reload when we actually had a token (session expired). Without a
      // token (login page) reloading would loop forever on 401 responses.
      const hadToken = !!usedToken;
      this.clearToken();
      if (hadToken) {
        window.location.reload();
      }
      throw new Error("Unauthorized");
    }
    if (res.status === 204) return undefined as T;
    const contentType = res.headers.get("content-type") || "";
    let data: any = null;
    if (contentType.includes("application/json")) {
      try {
        data = await res.json();
      } catch {
        data = null;
      }
    } else {
      const text = await res.text();
      if (text) {
        try {
          data = JSON.parse(text);
        } catch {
          data = { detail: text.slice(0, 300) };
        }
      }
    }
    if (!res.ok) {
      const detail = data?.detail || data?.message || `HTTP ${res.status} ${res.statusText || ""}`.trim();
      throw new ApiError(typeof detail === "string" ? detail : JSON.stringify(detail), res.status, data);
    }
    return data as T;
  }

  get<T>(path: string, params?: Record<string, string>, signal?: AbortSignal) {
    const qs = params ? `?${new URLSearchParams(params).toString()}` : "";
    return this.request<T>(`${path}${qs}`, { signal });
  }

  post<T>(path: string, body: unknown, signal?: AbortSignal) {
    if (body instanceof FormData) {
      return this.request<T>(path, { method: "POST", body, signal });
    }
    return this.request<T>(path, { method: "POST", body: JSON.stringify(body), signal });
  }

  patch<T>(path: string, body: unknown) {
    return this.request<T>(path, { method: "PATCH", body: JSON.stringify(body) });
  }

  put<T>(path: string, body: unknown) {
    return this.request<T>(path, { method: "PUT", body: JSON.stringify(body) });
  }

  del<T>(path: string, body?: unknown) {
    return this.request<T>(path, {
      method: "DELETE",
      body: body ? JSON.stringify(body) : undefined,
    });
  }
}

export const api = new ApiClient();