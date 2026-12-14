import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState } from "react";
import type { AttentionSummary } from "../api/work";
import { getAttentionSummary } from "../api/work";
import { connectGlobalSSE } from "../api/monitor";
import { api } from "../api/client";

/**
 * Global work-status provider (trusted work system §13).
 *
 * Single source of truth for persistent work state (waiting_user, failed,
 * partial, unread results). Loads via API, reconciles every 30s and on
 * window focus, so consumers (pet, switcher, bell, TaskPanel) stop
 * polling independently.
 */
interface WorkStatusValue {
  summary: AttentionSummary | null;
  loading: boolean;
  refresh: () => Promise<void>;
  unreadCount: number;
  waitingCount: number;
}

const WorkStatusContext = createContext<WorkStatusValue>({
  summary: null,
  loading: false,
  refresh: async () => {},
  unreadCount: 0,
  waitingCount: 0,
});

const RECONCILE_INTERVAL_MS = 30_000;

export function WorkStatusProvider({ children }: { children: React.ReactNode }) {
  const [summary, setSummary] = useState<AttentionSummary | null>(null);
  const [loading, setLoading] = useState(false);
  const busy = useRef(false);
  const hasLoadedRef = useRef(false);
  const lastSummaryJsonRef = useRef<string | null>(null);

  const refresh = useCallback(async () => {
    if (busy.current) return;
    if (!api.getToken()) return; // Not authenticated — skip polling to avoid 401 reload loops
    busy.current = true;
    const isInitial = !hasLoadedRef.current;
    if (isInitial) setLoading(true);
    try {
      const next = await getAttentionSummary();
      const serialized = JSON.stringify(next);
      if (serialized !== lastSummaryJsonRef.current) {
        lastSummaryJsonRef.current = serialized;
        setSummary(next);
      }
      hasLoadedRef.current = true;
    } catch {
      // keep last known state; SSE/next tick will reconcile
    } finally {
      busy.current = false;
      if (isInitial) setLoading(false);
    }
  }, []);

  useEffect(() => {
    refresh();
    const interval = setInterval(() => {
      if (document.visibilityState !== "hidden") void refresh();
    }, RECONCILE_INTERVAL_MS);
    const onFocus = () => refresh();
    window.addEventListener("focus", onFocus);

    // Live updates: single shared global SSE stream for task events & system notifications.
    let debounce: number | null = null;
    const es = connectGlobalSSE((event) => {
      window.dispatchEvent(new CustomEvent("crab:global-sse", { detail: event }));
      if (event.type !== "task_created" && event.type !== "task_updated") return;
      if (debounce !== null) window.clearTimeout(debounce);
      debounce = window.setTimeout(() => {
        debounce = null;
        refresh();
      }, 500);
    });

    return () => {
      clearInterval(interval);
      window.removeEventListener("focus", onFocus);
      es?.close();
      if (debounce !== null) window.clearTimeout(debounce);
    };
  }, [refresh]);

  const value = useMemo<WorkStatusValue>(() => {
    const groups = summary?.groups ?? {};
    const waitingCount = (groups["pending_requests"] ?? []).length;
    const unreadCount =
      (groups["unread_results"] ?? []).length +
      (groups["failed_tasks"] ?? []).length +
      (groups["partial_tasks"] ?? []).length;
    return { summary, loading, refresh, unreadCount, waitingCount };
  }, [summary, loading, refresh]);

  return (
    <WorkStatusContext.Provider value={value}>
      {children}
    </WorkStatusContext.Provider>
  );
}

export function useWorkStatus() {
  return useContext(WorkStatusContext);
}
