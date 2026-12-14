import { useState, useEffect, useCallback } from "react";
import { api } from "./api/client";
import LoginPage from "./pages/LoginPage";
import ChatPage from "./pages/ChatPage";
import AgentsPage from "./pages/AgentsPage";
import MemoryPage from "./pages/MemoryPage";
import SettingsPage from "./pages/SettingsPage";
import UsagePage from "./pages/UsagePage";
import CalendarPage from "./pages/CalendarPage";
import CollaborationPage from "./pages/CollaborationPage";
import { NavBar } from "./components/NavBar";
import { cn } from "./lib/cn";
import { WorkStatusProvider } from "./hooks/useWorkStatus";
import { toast } from "./components/ui/Toast";
import { FtsStatusBar } from "./components/FtsStatusBar";
import { DesktopPet } from "./components/DesktopPet";
import { BackgroundTasks } from "./components/BackgroundTasks";
import { MobileConsole } from "./pages/mobile/MobileConsole";

export type PageId = "chat" | "browser" | "agents" | "memory" | "usage" | "calendar" | "collaboration" | "settings";

const pageIds: readonly PageId[] = ["chat", "browser", "agents", "memory", "usage", "calendar", "collaboration", "settings"];

function pageFromHash(): PageId | null {
  const page = window.location.hash.replace(/^#\/?/, "").split("/")[0];
  return pageIds.includes(page as PageId) ? page as PageId : null;
}

interface FtsRebuild {
  in_progress: boolean;
  total: number;
  done: number;
}

function AuthenticatedApp({ onLogout }: { onLogout: () => void }) {
  const [page, setPage] = useState<PageId>(() => {
    const initial = pageFromHash();
    return initial === "browser" ? "chat" : (initial ?? "chat");
  });
  const [browserTabActive, setBrowserTabActive] = useState(() => pageFromHash() === "browser");
  const [agentToOpen, setAgentToOpen] = useState<string>();
  const [activeSessionId, setActiveSessionId] = useState<string | null>(null);
  const [collaborationEnabled, setCollaborationEnabled] = useState(false);
  const [activeBranch, setActiveBranch] = useState<string | undefined>();
  const [enterBrowser, setEnterBrowser] = useState(() => (pageFromHash() === "browser" ? 1 : 0));
  const [ftsStatus, setFtsStatus] = useState<FtsRebuild | null>(null);

  // Lightweight health poll — only for FTS progress, never blocks the UI.
  // Stops polling once startup grace window has elapsed and FTS is idle so we
  // don't keep polling or re-rendering the entire app tree every 3 seconds.
  useEffect(() => {
    let active = true;
    let timer: ReturnType<typeof setTimeout> | null = null;
    const startedAt = Date.now();
    // Backend delays initial FTS sync by 10s on startup; keep checking for 30s
    // before assuming no rebuild is pending.
    const STARTUP_GRACE_MS = 30_000;

    const scheduleNext = (delayMs: number) => {
      if (!active) return;
      timer = setTimeout(() => {
        void poll();
      }, delayMs);
    };

    const poll = async () => {
      if (!active) return;
      if (document.visibilityState === "hidden") {
        scheduleNext(5000);
        return;
      }
      let inProgress = false;
      let gotResponse = false;
      try {
        const res = await fetch("/health");
        if (res.ok && active) {
          gotResponse = true;
          const data = await res.json();
          const next = (data.fts_rebuild as FtsRebuild | undefined) ?? null;
          inProgress = Boolean(next?.in_progress);
          setFtsStatus((prev) => {
            if (prev === next) return prev;
            if (
              prev &&
              next &&
              prev.in_progress === next.in_progress &&
              prev.total === next.total &&
              prev.done === next.done
            ) {
              return prev;
            }
            return next;
          });
        }
      } catch {
        // ignore — backend might still be starting
      }
      if (!active) return;
      if (inProgress || !gotResponse || Date.now() - startedAt < STARTUP_GRACE_MS) {
        scheduleNext(3000);
      }
    };

    void poll();
    return () => {
      active = false;
      if (timer !== null) clearTimeout(timer);
    };
  }, []);

  const handleNavigate = useCallback((target: PageId) => {
    setAgentToOpen(undefined);
    const nextHash = target === "chat" ? "#/chat" : `#/${target}`;
    if (window.location.hash !== nextHash) {
      window.location.hash = nextHash;
    }
    if (target === "browser") {
      setPage("chat");
      setBrowserTabActive(true);
      setEnterBrowser((n) => n + 1);
    } else {
      setBrowserTabActive(false);
      setPage(target);
    }
  }, []);
  useEffect(() => {
    return window.electronAPI?.onOpenSession?.(() => {
      setBrowserTabActive(false);
      setPage("chat");
    });
  }, []);
  useEffect(() => {
    const handleHashChange = () => {
      const targetPage = pageFromHash();
      if (!targetPage) return;
      if (targetPage === "browser") {
        setPage("chat");
        setBrowserTabActive(true);
        setEnterBrowser((n) => n + 1);
      } else {
        setBrowserTabActive(false);
        setPage(targetPage);
      }
    };
    window.addEventListener("hashchange", handleHashChange);
    return () => window.removeEventListener("hashchange", handleHashChange);
  }, []);

  // Notify when FTS completes
  const ftsInProgress = ftsStatus?.in_progress;
  useEffect(() => {
    if (ftsStatus && !ftsStatus.in_progress && ftsStatus.total > 0) {
      toast.success("搜索引擎索引完成");
    }
  }, [ftsStatus?.in_progress]);

  // Poll only the active session's authorized project; event records remain the source of truth.
  useEffect(() => {
    if (!activeSessionId || !collaborationEnabled) return;
    let active = true;
    let pending = false;
    let cursor: number | null = null;
    let projectId: number | null = null;
    const poll = async () => {
      if (pending || document.visibilityState === "hidden") return;
      pending = true;
      try {
        const response = await api.get<{ project_id: number | null; cursor: number; entries: { id: number }[] }>(
          `/collaboration/sessions/${encodeURIComponent(activeSessionId)}/updates`,
          cursor === null ? undefined : { after: String(cursor) },
        );
        if (!active) return;
        if (response.project_id !== projectId) {
          cursor = null;
          projectId = response.project_id;
        }
        if (cursor !== null && response.entries.length) {
          toast.info("项目有其他对话的最新协作动态");
        }
        cursor = Math.max(cursor ?? 0, response.cursor);
        if (response.project_id !== null) window.dispatchEvent(new Event("project-collaboration-update"));
      } catch { /* Retry on the next poll. */ } finally { pending = false; }
    };
    poll();
    const timer = setInterval(poll, 10000);
    return () => { active = false; clearInterval(timer); };
  }, [activeSessionId, activeBranch, collaborationEnabled]);

  // Subscribe to system notifications via the single shared global SSE stream
  // (managed by WorkStatusProvider) so we do not open two global SSE connections.
  useEffect(() => {
    const handler = (e: Event) => {
      const event = (e as CustomEvent<{ type: string; data?: Record<string, string> }>).detail;
      if (event?.type === "notification") {
        const text = event.data?.text || "";
        if (text) toast.info(text);
      }
    };
    window.addEventListener("crab:global-sse", handler);
    return () => window.removeEventListener("crab:global-sse", handler);
  }, []);

  return (
    <WorkStatusProvider>
    <div className="flex flex-col h-dvh overflow-hidden">
      <NavBar currentPage={browserTabActive ? "browser" : page} onNavigate={handleNavigate} onLogout={onLogout} sessionId={activeSessionId} />
      {page === "chat" && activeSessionId && <BackgroundTasks key={`${activeSessionId}:${activeBranch}`} sessionId={activeSessionId} activeBranch={activeBranch} />}
      <div className="flex-1 relative overflow-hidden">
        <div className={cn("absolute inset-0", page !== "chat" && "hidden")}>
          <ChatPage
            onActiveSessionChange={setActiveSessionId}
            onCollaborationChange={setCollaborationEnabled}
            onActiveBranchChange={setActiveBranch}
            enterBrowserSignal={enterBrowser}
            onVerifyAntigravity={() => {
              setAgentToOpen("antigravity");
              setPage("agents");
            }}
          />
        </div>
        {page === "browser" && null}
        {page === "agents" && <div className="absolute inset-0"><AgentsPage initialAgent={agentToOpen} /></div>}
        {page === "memory" && <div className="absolute inset-0"><MemoryPage /></div>}
        {page === "usage" && <div className="absolute inset-0"><UsagePage /></div>}
        {page === "calendar" && <div className="absolute inset-0"><CalendarPage /></div>}
        {page === "collaboration" && <div className="absolute inset-0"><CollaborationPage sessionId={activeSessionId} onBindingChange={(enabled) => {
          setCollaborationEnabled(enabled);
          window.dispatchEvent(new CustomEvent("project-collaboration-binding", { detail: { sessionId: activeSessionId, enabled } }));
        }} /></div>}
        {page === "settings" && <div className="absolute inset-0"><SettingsPage /></div>}
      </div>

      {/* Non-blocking FTS indexing progress — bottom-right floating pill */}
      {ftsInProgress && ftsStatus && ftsStatus.total > 0 && (
        <FtsStatusBar done={ftsStatus.done} total={ftsStatus.total} />
      )}
    </div>
    </WorkStatusProvider>
  );
}

function MainApp() {
  const [isAuthenticated, setIsAuthenticated] = useState(!!api.getToken());

  const handleLogin = () => {
    setIsAuthenticated(true);
  };

  const handleLogout = () => {
    api.clearToken();
    setIsAuthenticated(false);
  };

  if (!isAuthenticated) {
    return <LoginPage onLogin={handleLogin} />;
  }

  return <AuthenticatedApp onLogout={handleLogout} />;
}

export default function App() {
  const [isMobileRoute, setIsMobileRoute] = useState(() => window.location.hash.startsWith("#/m"));
  useEffect(() => {
    const onHash = () => setIsMobileRoute(window.location.hash.startsWith("#/m"));
    window.addEventListener("hashchange", onHash);
    return () => window.removeEventListener("hashchange", onHash);
  }, []);

  // 移动控制台路由：#/m* 由 MobileConsole 独立接管（PWA standalone 入口）
  if (isMobileRoute) {
    // 延迟 import 会引入异步闪烁，/m 组件很轻，直接同步引入（见文件头部 import）
    return <MobileConsole />;
  }
  return new URLSearchParams(window.location.search).get("surface") === "pet"
    ? <DesktopPet />
    : <MainApp />;
}
