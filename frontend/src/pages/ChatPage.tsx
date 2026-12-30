import { workspacePanel } from "../lib/workspacePanel";
import { OpenWorkspaceFileContext } from "../components/rich-content/workspaceLink";
import { splitReferences, formatReferences, mergeReferences, normalizeReferences, WORKSPACE_PATHS_MIME, type WorkspaceReference } from "./workspaceReferences";
import { consumeDraftSnapshot, restoreFailedDraft } from "./chatDraft";
import { lazy, Suspense, useState, useEffect, useCallback, useRef, useLayoutEffect } from "react";
import { useTranslation } from "react-i18next";
import { useVoiceAssistant, useVoiceDestination } from "../components/VoiceAssistant";
import {
  Bot,
  PanelRightOpen,
  PanelRightClose,
  Sparkles,
  MessageSquare,
  Code,
  Compass,
  Menu,
  Loader2,
  LayoutPanelLeft,
  LayoutPanelTop,
  Archive,
  KeyRound,
} from "lucide-react";
import * as goalsApi from "../api/goals";
import { Goal as GoalData, GoalDraft } from "../types/Goal";
import { GoalCard } from "../components/GoalCard";
import { GoalComposer } from "../components/GoalComposer";
import { GoalTimeline } from "../components/GoalTimeline";
import * as sessionsApi from "../api/sessions";
import * as providersApi from "../api/providers";
import * as mcpServersApi from "../api/mcpServers";
import { McpServer, McpServerStatus } from "../api/mcpServers";
import { Session } from "../api/sessions";
import type { CommandPaletteAction } from "../components/CommandPalette";
import {
  AgentProfile as AgentProfileType,
  AcpModelCatalogue,
  getAcpModelCatalogue,
  listAgentProfiles,
} from "../api/agents";
import SessionList from "../components/SessionList";
import ConversationTimeline from "../components/ConversationTimeline";
import { ChatComposerBar } from "../components/ChatComposerBar";
import { WorkspaceCanvasHeader } from "../components/WorkspaceCanvasHeader";
import McpStatusBar from "../components/McpStatusBar";
import BranchSelector from "../components/BranchSelector";
import FileBrowser from "../components/FileBrowser";
import NotificationBell from "../components/NotificationBell";
import { AgentRunBoard } from "../components/AgentRunBoard";
import { DelegateModal } from "../components/DelegateModal";
import { ResultCompare } from "../components/ResultCompare";
import WorkspaceSwitcher from "../components/WorkspaceSwitcher";
import { resolveAcpModel } from "../lib/acpModel";
import { Modal, Button, toast } from "../components/ui";
import { useChatState } from "../hooks/useChatState";
import { useAgentRunBoard } from "../hooks/useAgentRunBoard";
import { useModelSelector } from "../hooks/useModelSelector";
import { cn } from "../lib/cn";
import { sendWithLocale } from "../lib/localeSend";
import { reasoningOptions, effectiveEffort } from "../lib/reasoningEffort";
import type { DocState } from "../components/DocumentPanel";
import { DocOpEvent } from "../components/DocumentTimeline";
import { SSEEvent } from "../api/events";
import * as documentsApi from "../api/documents";

const CodePanel = lazy(() => import("../components/CodePanel").then(m => ({ default: m.CodePanel })));
const PrototypePanel = lazy(() => import("../components/PrototypePanel").then(m => ({ default: m.PrototypePanel })));
const MeetingPanel = lazy(() => import("../components/MeetingPanel").then(m => ({ default: m.MeetingPanel })));
const MarkdownPanel = lazy(() => import("../components/MarkdownPanel").then(m => ({ default: m.MarkdownPanel })));
const BrowserPanel = lazy(() => import("../components/BrowserPanel"));
const ProviderPanel = lazy(() => import("../components/ProviderPanel"));
const McpServerPanel = lazy(() => import("../components/McpServerPanel"));
const ScheduledTaskPanel = lazy(() => import("../components/ScheduledTaskPanel").then(m => ({ default: m.ScheduledTaskPanel })));
const TaskPanel = lazy(() => import("../components/TaskPanel"));
const EmailPanel = lazy(() => import("../components/EmailPanel"));
const SkillsPanel = lazy(() => import("../components/SkillsPanel"));
const LazyDocumentPanel = lazy(() => import("../components/DocumentPanel").then(m => ({ default: m.DocumentPanel })));
function DocumentPanel(props: React.ComponentProps<typeof LazyDocumentPanel>) {
  return <Suspense fallback={<Loader2 className="m-auto animate-spin" />}><LazyDocumentPanel {...props} /></Suspense>;
}


interface Props {
}

type WorkspaceType = "document" | "code" | "prototype" | "meeting" | "markdown" | "browser";

function detectWorkspaceType(name: string): WorkspaceType {
  return workspacePanel(name) ?? "document";
}

const STARTER_PROMPTS = [
  { icon: <Code size={14} />, labelKey: "chat.debugLabel", promptKey: "chat.debugPrompt" },
  { icon: <Compass size={14} />, labelKey: "chat.explainLabel", promptKey: "chat.explainPrompt" },
  { icon: <Sparkles size={14} />, labelKey: "chat.brainstormLabel", promptKey: "chat.brainstormPrompt" },
  { icon: <MessageSquare size={14} />, labelKey: "chat.writeDocLabel", promptKey: "chat.writeDocPrompt" },
];

export default function ChatPage({ visible = true, onWorkspaceChange, onActiveSessionChange, onCollaborationChange, onActiveBranchChange, enterBrowserSignal, onVerifyAntigravity }: { visible?: boolean; onWorkspaceChange?: (workspace: string) => void; onActiveSessionChange?: (sessionId: string | null) => void; onCollaborationChange?: (enabled: boolean) => void; onActiveBranchChange?: (branch: string) => void; enterBrowserSignal?: number; onVerifyAntigravity?: () => void }) {
  const { t, i18n } = useTranslation();
  const [workspace, setWorkspace] = useState<string>("");
  useEffect(() => { onWorkspaceChange?.(workspace); }, [workspace, onWorkspaceChange]);
  const [goal, setGoal] = useState<GoalData | null>(null);
  const [goalComposerOpen, setGoalComposerOpen] = useState(false);
  const [goalTimelineOpen, setGoalTimelineOpen] = useState(false);
  const [goalSaving, setGoalSaving] = useState(false);
  const [selectedProvider, setSelectedProvider] = useState<string | null>(null);
  const [reasoningEffort, setReasoningEffort] = useState("medium");
  const [selectedAgent, setSelectedAgent] = useState("default");
  const { agentRunBoardRuns, handleAgentRunBoardEvent, clearAgentRunBoard } =
    useAgentRunBoard();

  const {
    providers,
    catalog,
    models,
    providerModels,
    providersLoading,
    modelsLoading,
    modelsError,
    selectedModel,
    setSelectedModel,
    setProviders,
    setProvidersLoading,
    refreshProviders,
  } = useModelSelector();

  const [agentProfiles, setAgentProfiles] = useState<AgentProfileType[]>([]);
  const acpAgent = agentProfiles.find((a) => a.name === selectedAgent && a.runtime === "acp") ?? null;
  const isAcp = selectedAgent === "antigravity" || acpAgent !== null;
  const [acpResult, setAcpResult] = useState<{ agent: string; catalogue: AcpModelCatalogue } | null>(null);
  const [acpChoices, setAcpChoices] = useState<Record<string, { model?: string; effort?: string }>>({});
  const acpCatalogue = acpResult?.agent === selectedAgent ? acpResult.catalogue : null;
  const acpChoice = acpChoices[selectedAgent];
  const acpModel = resolveAcpModel(acpCatalogue, acpChoice?.model);
  const promptModel = isAcp ? acpModel : selectedModel;
  const promptProvider = isAcp ? undefined : selectedProvider ?? undefined;
  const effortOptions = isAcp
    ? acpCatalogue?.thinking_levels ?? []
    : reasoningOptions(providerModels, providers, selectedProvider, selectedModel);
  const activeEffort = isAcp
    ? [acpChoice?.effort, acpCatalogue?.default_thinking_level].find((v) => v && effortOptions.includes(v)) ?? ""
    : effectiveEffort(reasoningEffort, effortOptions);

  // When an external (ACP) agent is selected it owns the whole turn, so the header's
  // model + effort pickers must offer *its* models rather than the litellm providers'.
  const [openMenu, setOpenMenu] = useState<"agent" | "model" | "effort" | null>(null);
  const agentOpen = openMenu === "agent";
  const effortOpen = openMenu === "effort";
  const handleSelectAgent = useCallback(async (name: string) => {
    setSelectedAgent(name);
    if (activeSessionRef.current) {
      try { await sessionsApi.switchAgent(activeSessionRef.current.session_id, name); } catch {}
    }
  }, []);
  const onAutoLoadSession = useCallback((session: Session) => {
    setSelectedAgent(session.agent || "default");
    if (session.workspace) setWorkspace(session.workspace);
  }, []);

  // ── Document panel state (must be before useChatState) ─────────
  const [docState, setDocState] = useState<DocState | null>(null);
  const [currentDocPath, setCurrentDocPath] = useState<string | null>(null);

  // ── Document panel width (resizable + persistent) ──────────────
  // Layout: [SessionList 256px] [Chat flex-1] [DocPanel]
  // We must keep chat area >= 380px so the drag handle is always reachable.
  const DOC_PANEL_MIN = 360;
  const DOC_PANEL_DEFAULT = 520;
  const DOC_PANEL_STORAGE_KEY = "crabagent_doc_panel_width";
  const SESSION_LIST_W = 256; // w-64 = 16rem = 256px
  const CHAT_MIN_W = 380;

  /** Dynamic max: viewport minus sidebar minus minimum chat width (clamped >= DOC_PANEL_MIN) */
  const docPanelMax = () => Math.max(DOC_PANEL_MIN, window.innerWidth - SESSION_LIST_W - CHAT_MIN_W);

  const [docPanelWidth, setDocPanelWidth] = useState<number>(() => {
    try {
      const saved = localStorage.getItem(DOC_PANEL_STORAGE_KEY);
      if (saved) {
        const w = parseInt(saved, 10);
        if (w >= DOC_PANEL_MIN && w <= docPanelMax()) return w;
      }
    } catch {}
    return Math.min(DOC_PANEL_DEFAULT, docPanelMax());
  });

  // Work mode left chat sidebar width (resizable + persistent)
  const WORK_CHAT_MIN = 280;
  const WORK_CHAT_MAX = 600;
  const WORK_CHAT_STORAGE_KEY = "crabagent_work_chat_width";
  const [workChatWidth, setWorkChatWidth] = useState<number>(() => {
    try {
      const saved = localStorage.getItem(WORK_CHAT_STORAGE_KEY);
      if (saved) {
        const w = parseInt(saved, 10);
        if (w >= WORK_CHAT_MIN && w <= WORK_CHAT_MAX) return w;
      }
    } catch {}
    return 350;
  });
  const workChatWidthRef = useRef(workChatWidth);
  workChatWidthRef.current = workChatWidth;

  const handleWorkChatResizeStart = useCallback((e: React.MouseEvent) => {
    e.preventDefault();
    const startX = e.clientX;
    const startWidth = workChatWidthRef.current;
    const overlay = document.createElement("div");
    overlay.style.cssText = "position:fixed;inset:0;z-index:9999;cursor:col-resize;";
    document.body.appendChild(overlay);
    const handleMove = (ev: MouseEvent) => {
      const maxW = Math.min(WORK_CHAT_MAX, Math.max(WORK_CHAT_MIN, window.innerWidth - 420));
      const next = Math.min(maxW, Math.max(WORK_CHAT_MIN, startWidth + (ev.clientX - startX)));
      setWorkChatWidth(next);
    };
    const handleUp = () => {
      document.removeEventListener("mousemove", handleMove);
      document.removeEventListener("mouseup", handleUp);
      overlay.remove();
      setWorkChatWidth((w) => {
        try { localStorage.setItem(WORK_CHAT_STORAGE_KEY, String(w)); } catch {}
        return w;
      });
    };
    document.addEventListener("mousemove", handleMove);
    document.addEventListener("mouseup", handleUp);
  }, []);

  useEffect(() => {
    const onResize = () => {
      setDocPanelWidth((w) => Math.min(docPanelMax(), Math.max(DOC_PANEL_MIN, w)));
    };
    window.addEventListener("resize", onResize);
    return () => window.removeEventListener("resize", onResize);
  }, []);

  const [docPanelMaximized, setDocPanelMaximized] = useState(false);

  // ── Work mode state ────────────────────────────────────────────
  type Mode = "chat" | "work";
  const [mode, setMode] = useState<Mode>(() => {
    try {
      const saved = localStorage.getItem("crabagent_mode");
      if (saved === "work" || saved === "chat") return saved;
    } catch {}
    return "chat";
  });
  const [mobileWorkChat, setMobileWorkChat] = useState(false);
  const [pendingHighlight, setPendingHighlight] = useState<{ path?: string; text?: string } | null>(null);
  const [workspaceType, setWorkspaceType] = useState<WorkspaceType>("document");
  const [meetingActive, setMeetingActive] = useState(false);
  const [fileTreeRefreshKey, setFileTreeRefreshKey] = useState(0);
  // 每次迭代结束 / 轮次结束（LLM 调用完成、token usage 落库）+1，驱动统计条刷新
  const [statsTick, setStatsTick] = useState(0);

  const handleStartMeeting = useCallback(() => {
    setBrowserMode(false);
    setMeetingActive(true);
    setWorkspaceType("meeting");
    setMode("work");
  }, []);

  const [browserMode, setBrowserMode] = useState(false);

  const handleEnterBrowserMode = useCallback(() => {
    setBrowserMode(true);
    setWorkspaceType("browser");
    setMeetingActive(false);
    setDocState(null);
    setCurrentDocPath(null);
    setMode("work");
  }, []);

  useEffect(() => {
    if (enterBrowserSignal && enterBrowserSignal > 0) {
      handleEnterBrowserMode();
    }
  }, [enterBrowserSignal, handleEnterBrowserMode]);

  useEffect(() => {
    localStorage.setItem("crabagent_mode", mode);
  }, [mode]);

  const docPanelWidthRef = useRef(docPanelWidth);
  docPanelWidthRef.current = docPanelWidth;

  const handleDocPanelResizeStart = useCallback((e: React.MouseEvent) => {
    e.preventDefault();
    const startX = e.clientX;
    const startWidth = docPanelWidthRef.current;

    // Full-screen overlay to capture all mouse events (prevents iframe from stealing them)
    const overlay = document.createElement("div");
    overlay.style.cssText =
      "position:fixed;inset:0;z-index:9999;cursor:col-resize;";
    document.body.appendChild(overlay);

    const handleMouseMove = (ev: MouseEvent) => {
      const delta = startX - ev.clientX; // drag left → wider panel
      const maxW = docPanelMax();
      const newWidth = Math.min(maxW, Math.max(DOC_PANEL_MIN, startWidth + delta));
      setDocPanelWidth(newWidth);
    };

    const handleMouseUp = () => {
      document.removeEventListener("mousemove", handleMouseMove);
      document.removeEventListener("mouseup", handleMouseUp);
      overlay.remove();
      setDocPanelWidth((w) => {
        localStorage.setItem(DOC_PANEL_STORAGE_KEY, String(w));
        return w;
      });
    };

    document.addEventListener("mousemove", handleMouseMove);
    document.addEventListener("mouseup", handleMouseUp);
  }, []);

  const handleDocEvent = useCallback((event: SSEEvent) => {
    const { type, data } = event;
    if (type === "doc_op_start") {
      const file = (data.file as string) || "unknown";
      setMeetingActive(false);
      setBrowserMode(false);
      setWorkspaceType("document");
      setCurrentDocPath(file);
      setDocState({
        fileName: file.split("/").pop() || file,
        filePath: file,
        busy: true,
        previewHtml: null,
        previewLoading: false,
        previewError: null,
        events: [{ message: `📄 ${data.operation as string} ${file}`, timestamp: Date.now(), status: "running" }],
      });
      // Auto-switch to work mode when AI starts working on a document
      setMode("work");
    } else if (type === "doc_op_delta") {
      setDocState((prev) => {
        if (!prev) return prev;
        return {
          ...prev,
          busy: true,
          events: [...prev.events, { message: data.message as string, timestamp: Date.now(), status: "running" }],
        };
      });
      // Track element_path for highlight
      if (data.element_path) {
        setPendingHighlight({ path: data.element_path as string });
      }
    } else if (type === "doc_op_preview") {
      setDocState((prev) => {
        if (!prev) return prev;
        return { ...prev, previewHtml: (data.html as string) || prev.previewHtml, previewLoading: false };
      });
    } else if (type === "doc_op_done") {
      setDocState((prev) => {
        if (!prev) return prev;
        const ok = data.status === "ok";
        // If we have a pending highlight from delta, keep it for the new preview
        return {
          ...prev,
          busy: false,
          previewLoading: false,
          events: [
            ...prev.events,
            { message: (data.message as string) || (ok ? "✅ Complete" : "❌ Failed"), timestamp: Date.now(), status: ok ? "done" : "error" },
          ],
        };
      });
      // Refresh file tree to show new/modified files
      setFileTreeRefreshKey((k) => k + 1);
    }
  }, []);

  const feedback = useVoiceAssistant()?.run;
  const wrappedOnEvent = useCallback((event: SSEEvent) => {
    if (
      event.type === "iteration_end" ||
      event.type === "sub_agent_end" ||
      event.type === "agent_end" ||
      event.type === "compress_end"
    ) {
      // 该次 LLM 调用 / 轮次的 token usage 刚落库，触发统计条防抖刷新
      setStatsTick((k) => k + 1);
    }
    if (event.type === "tool_result") {
      const toolName = String(event.data?.name || "");
      if (["write", "edit", "write_file", "edit_file", "bash", "office_edit", "office_create", "office_batch_edit"].includes(toolName)) {
        setFileTreeRefreshKey((k) => k + 1);
      }
    }
    if (event.type.startsWith("goal_")) {
      const snapshot = event.data.goal as GoalData | undefined;
      // Completed or archived goals should not continue occupying the chat header.
      if (snapshot) setGoal(["complete", "cleared"].includes(snapshot.status) ? null : snapshot);
    }
    if (event.type === "collaboration_activity" && typeof event.data.message === "string") {
      toast.info("当前文件有协作动态", { description: event.data.message });
    }
    if (event.type.startsWith("doc_op_")) {
      handleDocEvent(event);
    } else {
      handleAgentRunBoardEvent(event);
    }
  }, [handleAgentRunBoardEvent, handleDocEvent]);

  const {
    sessions,
    setSessions,
    activeSession,
    setActiveSession,
    messages,
    setMessages,
    sending,
    setSending,
    loadingMessages, hasOlder, loadingOlder, loadOlder, compressActive,
    connected,
    activeBranch,
    replaying,
    replayProgress,
    activeMonitors,
    selectSession,
    newSession,
    selectSessionById,
    prepareOpenSession,
    startReplay,
    handleSSEEvent,
    handleSwitchBranch,
    handleBranch,
    handleAbort,
    handleDeleteSession,
    getSubAgentContent,
    requestMessageImages,
  } = useChatState(wrappedOnEvent, workspace, onAutoLoadSession);

  // Restore saved model state only after the session's runtime is known.
  useEffect(() => {
    if (!activeSession) return;
    const name = activeSession.agent || "default";
    const profile = agentProfiles.find((agent) => agent.name === name);
    if (name === "antigravity" || profile?.runtime === "acp") {
      setAcpChoices((prev) => ({ ...prev, [name]: { model: activeSession.model || undefined } }));
    } else if (name === "default" || profile) {
      if (activeSession.model) setSelectedModel(activeSession.model);
      setSelectedProvider(activeSession.provider || null);
    }
    setOpenMenu(null);
  }, [activeSession?.session_id, agentProfiles, setSelectedModel]);

  // External open request (desktop pet click, notification deep link): jump to
  // the session's own workspace first, then select it. The workspace-load
  // effect in useChatState picks up the pending target recorded by
  // prepareOpenSession, so the switch lands on the requested conversation
  // instead of that workspace's latest session.
  const handleExternalOpenSession = useCallback(
    async (sessionId: string) => {
      const s = await prepareOpenSession(sessionId);
      if (s?.workspace && s.workspace !== workspace) {
        setWorkspace(s.workspace);
        return;
      }
      void selectSessionById(sessionId, selectedModel, models);
    },
    [prepareOpenSession, workspace, selectSessionById, selectedModel, models],
  );

  useEffect(() => {
    return window.electronAPI?.onOpenSession?.((sessionId) => {
      void handleExternalOpenSession(sessionId);
    });
  }, [handleExternalOpenSession]);

  // ── Open document / code / HTML / Markdown from file tree ──────
  const handleOpenDoc = useCallback(async (path: string, name: string) => {
    const ws = activeSession?.workspace || workspace || "";
    const detected = detectWorkspaceType(name);
    setMeetingActive(false);
    setBrowserMode(false);
    setWorkspaceType(detected);
    if (window.innerWidth < 768) {
      setMobileWorkChat(false);
      setShowWorkFiles(false);
    }
    // Code, HTML, and Markdown files open directly in their dedicated Work-mode panels
    if (detected === "code" || detected === "prototype" || detected === "markdown") {
      setCurrentDocPath(path);
      setDocState(null);
      setMode("work");
      return;
    }
    setDocState({
      fileName: name,
      filePath: path,
      busy: true,
      previewHtml: null,
      previewLoading: true,
      previewError: null,
      events: [{ message: `📄 Opening ${name}…`, timestamp: Date.now(), status: "running" }],
      workspace: ws || undefined,
    });
    setCurrentDocPath(path);
    setMode("work");
    let installTimer: ReturnType<typeof setTimeout> | null = null;
    try {
      const preview = await documentsApi.getPreview(path, ws, (status) => {
        // Show install progress in preview error area
        const pct = status.progress || 0;
        const msg = status.message || "Installing...";
        const progressMsg = `⏳ 正在自动安装 OfficeCLI... ${pct}%\n${msg}`;
        setDocState((prev) => prev ? { ...prev, previewError: progressMsg, previewLoading: true } : prev);
      });
      if (installTimer) clearTimeout(installTimer);
      setDocState((prev) => prev ? {
        ...prev,
        busy: false,
        previewLoading: false,
        previewHtml: preview.html,
        version: preview.version,
        previewError: null,
        events: [...prev.events, { message: `✅ Opened ${name}`, timestamp: Date.now(), status: "done" }],
      } : prev);
    } catch (e: any) {
      if (installTimer) clearTimeout(installTimer);
      // If it was an install failure, show a more helpful message
      const isInstallFail = e?.message?.includes("OfficeCLI");
      setDocState((prev) => prev ? {
        ...prev,
        busy: false,
        previewLoading: false,
        previewError: isInstallFail
          ? "❌ OfficeCLI 安装失败。请手动安装：\nwinget install HaiYing.OfficeCLI\n或访问 https://github.com/iOfficeAI/OfficeCLI/releases"
          : (e?.message || "Failed to open document"),
        events: [...prev.events, { message: `❌ Failed: ${e?.message || "Unknown error"}`, timestamp: Date.now(), status: "error" }],
      } : prev);
    }
  }, [activeSession?.workspace, workspace]);

  // Reset open workspace panels when switching workspaces so stale files don't linger
  const prevWorkspaceRef = useRef(workspace);
  useEffect(() => {
    if (prevWorkspaceRef.current === workspace) return;
    prevWorkspaceRef.current = workspace;
    setDocState(null);
    setCurrentDocPath(null);
    setMeetingActive(false);
    setBrowserMode(false);
    setWorkspaceType("document");
    clearAgentRunBoard();
  }, [workspace, clearAgentRunBoard]);

  // Sync active session ID to parent (for NavBar language switcher reset)
  const activeSessionRef = useRef(activeSession);
  activeSessionRef.current = activeSession;
  useEffect(() => {
    onActiveBranchChange?.(activeBranch);
  }, [activeBranch, onActiveBranchChange]);

  useEffect(() => {
    const onBindingChange = (event: Event) => {
      const { sessionId, enabled } = (event as CustomEvent<{ sessionId: string; enabled: boolean }>).detail;
      setActiveSession(session => session?.session_id === sessionId ? { ...session, collaboration_disabled: !enabled } : session);
      setSessions(sessions => sessions.map(session => session.session_id === sessionId
        ? { ...session, collaboration_disabled: !enabled } : session));
    };
    window.addEventListener("project-collaboration-binding", onBindingChange);
    return () => window.removeEventListener("project-collaboration-binding", onBindingChange);
  }, [setActiveSession, setSessions]);

  const collaborationEnabled = !!activeSession?.workspace && !activeSession?.collaboration_disabled;
  useEffect(() => {
    onCollaborationChange?.(collaborationEnabled);
  }, [collaborationEnabled, onCollaborationChange]);

  useEffect(() => {
    onActiveSessionChange?.(activeSession?.session_id || null);
  }, [activeSession?.session_id, onActiveSessionChange]);

  useEffect(() => {
    let cancelled = false;
    setGoalSaving(false);
    if (!activeSession) {
      setGoal(null);
      return;
    }
    goalsApi.getGoal(activeSession.session_id).then(({ goal }) => {
      if (!cancelled) setGoal(goal);
    }).catch(() => {
      if (!cancelled) setGoal(null);
    });
    return () => { cancelled = true; };
  }, [activeSession?.session_id]);

  const goalSessionRef = useRef(activeSession?.session_id);
  goalSessionRef.current = activeSession?.session_id;
  const saveGoal = useCallback(async (draft: GoalDraft) => {
    if (!activeSession) return;
    setGoalSaving(true);
    try {
      const selectedEntry = providerModels.find((item) =>
        item.provider.name === selectedProvider
        && item.models.some((model) => model.id === selectedModel),
      );
      const provider = selectedEntry?.provider.name ?? providerModels.find((item) =>
        item.models.some((model) => model.id === selectedModel),
      )?.provider.name;
      const execution = {
        execution_model: promptModel,
        execution_provider: isAcp ? "" : provider ?? "",
        execution_agent: selectedAgent,
        reasoning_effort: activeEffort,
      };
      const result = goal
        ? await goalsApi.updateGoal(activeSession.session_id, draft)
        : await goalsApi.createGoal(activeSession.session_id, { ...draft, ...execution });
      if (goalSessionRef.current === activeSession.session_id) setGoal(result.goal);
      if (!goal) {
        await sessionsApi.sendPrompt(
          activeSession.session_id,
          `我已创建当前会话目标：${result.goal.objective}\n请先检查现状，说明执行计划，然后开始推进。`,
          execution.execution_model,
          undefined,
          execution.execution_agent,
          execution.reasoning_effort,
          execution.execution_provider || undefined,
        );
      }
    } finally {
      if (goalSessionRef.current === activeSession.session_id) setGoalSaving(false);
    }
  }, [
    activeSession,
    goal,
    selectedModel,
    selectedProvider,
    providerModels,
    selectedAgent,
    activeEffort,
    isAcp,
    promptModel,
  ]);

  const setGoalStatus = useCallback(async (status: "active" | "paused") => {
    if (!activeSession) return;
    setGoalSaving(true);
    try {
      const { goal } = await goalsApi.updateGoal(activeSession.session_id, { status, stop_reason: status === "paused" ? "Paused by user" : "" });
      if (goalSessionRef.current === activeSession.session_id) setGoal(goal);
    } finally {
      if (goalSessionRef.current === activeSession.session_id) setGoalSaving(false);
    }
  }, [activeSession]);

  // Sync user-driven model/provider/effort changes into the active goal.
  // Without this, prompt.py keeps overriding context.model with the goal's
  // frozen execution_model, so switching the selector had no effect while a
  // goal was running.
  const syncGoalExecution = useCallback(
    async (patch: { execution_model?: string; execution_provider?: string; reasoning_effort?: string }) => {
      if (!activeSession || !goal) return;
      if (goal.status && ["complete", "cleared"].includes(goal.status)) return;
      const unchanged =
        (patch.execution_model === undefined || patch.execution_model === goal.execution_model)
        && (patch.execution_provider === undefined || patch.execution_provider === goal.execution_provider)
        && (patch.reasoning_effort === undefined || patch.reasoning_effort === goal.reasoning_effort);
      if (unchanged) return;
      try {
        const { goal: updated } = await goalsApi.updateGoal(activeSession.session_id, patch);
        setGoal(updated);
      } catch {
        // Non-fatal: goal update is best-effort; the run still uses the selector value via req.model.
      }
    },
    [activeSession, goal],
  );

  const handleModelChange = useCallback(
    (modelId: string, providerName: string | null) => {
      setSelectedModel(modelId);
      setSelectedProvider(providerName);
      void syncGoalExecution({ execution_model: modelId, execution_provider: providerName ?? "", reasoning_effort: effectiveEffort(reasoningEffort, reasoningOptions(providerModels, providers, providerName, modelId)) });
    },
    [syncGoalExecution, reasoningEffort, providerModels, providers],
  );

  const handleModelInput = useCallback(
    (modelId: string) => {
      setSelectedModel(modelId);
      void syncGoalExecution({ execution_model: modelId, reasoning_effort: effectiveEffort(reasoningEffort, reasoningOptions(providerModels, providers, selectedProvider, modelId)) });
    },
    [syncGoalExecution, reasoningEffort, providerModels, providers, selectedProvider],
  );

  const handleEffortChange = useCallback(
    (effort: string) => {
      if (isAcp) {
        setAcpChoices((prev) => ({ ...prev, [selectedAgent]: { ...prev[selectedAgent], effort } }));
      } else {
        setReasoningEffort(effort);
      }
      void syncGoalExecution({ reasoning_effort: effort });
    },
    [syncGoalExecution, isAcp, selectedAgent],
  );

  // ACP agents: the model is a bare id from the agent's own catalogue, not a litellm
  // provider model, so there is no provider to pair with it.
  const handleAcpModelChange = useCallback(
    (modelId: string) => {
      setAcpChoices((prev) => ({ ...prev, [selectedAgent]: { ...prev[selectedAgent], model: modelId } }));
      void syncGoalExecution({ execution_model: modelId, execution_provider: "" });
    },
    [selectedAgent, syncGoalExecution],
  );

  const [showProviders, setShowProviders] = useState(false);
  const [showCompression, setShowCompression] = useState(false);
  const [compressionModel, setCompressionModel] = useState("");
  const [compressionProvider, setCompressionProvider] = useState("");
  const [compressing, setCompressing] = useState(false);
  const [compressionError, setCompressionError] = useState("");
  const [showMcpServers, setShowMcpServers] = useState(false);
  const [showTasks, setShowTasks] = useState(false);
  const [showEmail, setShowEmail] = useState(false);

  useEffect(() => {
    if (!selectedModel || providerModels.length === 0) return;
    const providerMatchesModel = providerModels.some((item) =>
      item.provider.name === selectedProvider
      && item.models.some((model) => model.id === selectedModel),
    );
    if (providerMatchesModel) return;

    const matchingProvider = providerModels.find((item) =>
      item.models.some((model) => model.id === selectedModel),
    );
    setSelectedProvider(matchingProvider?.provider.name ?? null);
  }, [selectedModel, providerModels, selectedProvider]);
  const [showScheduledTasks, setShowScheduledTasks] = useState(false);
  const [showSkills, setShowSkills] = useState(false);
  const [viewingSubAgent, setViewingSubAgent] = useState<string | null>(null);
  useEffect(() => setViewingSubAgent(null), [activeSession?.session_id]);
  const [showDelegate, setShowDelegate] = useState(false);
  const [showResultCompare, setShowResultCompare] = useState(false);
  const [showFiles, setShowFiles] = useState(false);
  const [showWorkFiles, setShowWorkFiles] = useState(false);
  const [pendingImages, setPendingImages] = useState<string[]>([]);
  const [pendingFiles, setPendingFiles] = useState<{ name: string; path: string; size: number }[]>([]);
  const [pendingReferences, setPendingReferences] = useState<WorkspaceReference[]>([]);
  const [draftText, setDraftText] = useState("");
  const draftsBySessionRef = useRef<
    Map<string, { text: string; images: string[]; files: { name: string; path: string; size: number }[]; references: WorkspaceReference[] }>
  >(new Map());
  const prevDraftSessionRef = useRef<string | null>(null);
  const draftStateRef = useRef({ text: draftText, images: pendingImages, files: pendingFiles, references: pendingReferences });
  draftStateRef.current = { text: draftText, images: pendingImages, files: pendingFiles, references: pendingReferences };

  // Save/restore composer draft & attachments per session so switching sessions
  // never leaks drafts across conversations and toggling Chat↔Work never loses them.
  useLayoutEffect(() => {
    const nextSid = activeSession?.session_id ?? null;
    const prevSid = prevDraftSessionRef.current;
    if (prevSid === nextSid) return;
    if (prevSid) {
      const cur = draftStateRef.current;
      if (cur.text || cur.images.length > 0 || cur.files.length > 0 || cur.references.length > 0) {
        draftsBySessionRef.current.set(prevSid, {
          text: cur.text,
          images: [...cur.images],
          files: [...cur.files],
          references: [...cur.references],
        });
      } else {
        draftsBySessionRef.current.delete(prevSid);
      }
    }
    prevDraftSessionRef.current = nextSid;
    const restored = nextSid ? draftsBySessionRef.current.get(nextSid) : undefined;
    draftStateRef.current = restored ?? { text: "", images: [], files: [], references: [] };
    setDraftText(restored?.text ?? "");
    setPendingImages(restored?.images ?? []);
    setPendingFiles(restored?.files ?? []);
    setPendingReferences(restored?.references ?? []);
  }, [activeSession?.session_id]);
  const updateSessionDraft = (sid: string, update: (draft: typeof draftStateRef.current) => typeof draftStateRef.current) => {
    const current = prevDraftSessionRef.current === sid ? draftStateRef.current :
      draftsBySessionRef.current.get(sid) ?? { text: "", images: [], files: [], references: [] };
    const next = update(current);
    draftsBySessionRef.current.set(sid, next);
    if (prevDraftSessionRef.current === sid) {
      draftStateRef.current = next;
      setDraftText(next.text);
      setPendingImages(next.images);
      setPendingFiles(next.files);
      setPendingReferences(next.references);
    }
  };
  const consumeDraft = (sid: string, text: string, images: string[], files: typeof pendingFiles, references: WorkspaceReference[] = []) => {
    updateSessionDraft(sid, cur => ({ ...consumeDraftSnapshot(cur, { text, images, files, references }), references: cur.references.filter(ref => !references.includes(ref)) }));
  };
  // 工作模式侧栏与主聊天区各渲染一份 Agent/Effort 工具栏，分别持有锚点 ref；
  // FloatingMenu 经 portal 渲染到 body，portal 菜单 ref 用于外点关闭判断。
  const sidebarAgentRef = useRef<HTMLDivElement>(null);
  const mainAgentRef = useRef<HTMLDivElement>(null);
  const sidebarEffortRef = useRef<HTMLDivElement>(null);
  const mainEffortRef = useRef<HTMLDivElement>(null);
  const agentMenuRef = useRef<HTMLDivElement>(null);
  const effortMenuRef = useRef<HTMLDivElement>(null);
  const localeSendInProgress = useRef(false);
  const [localeMismatch, setLocaleMismatch] = useState<{ pendingText: string; pendingImages: string[]; pendingFiles: { name: string; path: string; size: number }[]; pendingReferences: WorkspaceReference[] } | null>(null);
  useEffect(() => { setLocaleMismatch(null); }, [activeSession?.session_id]);
  const [mcpServers, setMcpServers] = useState<McpServer[]>([]);
  const [mcpStatus, setMcpStatus] = useState<McpServerStatus[]>([]);
  const [mobileSidebarOpen, setMobileSidebarOpen] = useState(false);
  const [noProviderDismissed, setNoProviderDismissed] = useState(false);

  useEffect(() => {
    mcpServersApi.listMcpServers().then(setMcpServers);
    mcpServersApi.getMcpStatus().then(setMcpStatus);
    listAgentProfiles().then(setAgentProfiles).catch(() => {});
  }, []);

  // The server caches `agy usage` for a minute, so poll on the same cadence while an
  // external agent is selected — otherwise the quota shown goes stale for the whole
  // session until the user re-selects the agent.
  useEffect(() => {
    if (!isAcp) return;
    let cancelled = false;
    let inFlight = false;

    const load = () => {
      if (inFlight) return;
      inFlight = true;
      return getAcpModelCatalogue(selectedAgent)
        .then((catalogue) => {
          if (!cancelled) setAcpResult({ agent: selectedAgent, catalogue });
        })
        .catch(() => {
          if (!cancelled) setAcpResult({ agent: selectedAgent, catalogue: { available: false, models: [], thinking_levels: [], default_model: "", default_thinking_level: "", usage: null } });
        })
        .finally(() => {
          inFlight = false;
        });
    };

    load();
    const timer = window.setInterval(() => {
      if (document.visibilityState !== "hidden") load();
    }, 60_000);
    const onFocus = () => load();
    window.addEventListener("focus", onFocus);
    return () => {
      cancelled = true;
      window.clearInterval(timer);
      window.removeEventListener("focus", onFocus);
    };
  }, [isAcp, selectedAgent]);

  useEffect(() => {
    const interval = setInterval(() => {
      if (document.visibilityState === "hidden") return;
      mcpServersApi.getMcpStatus().then(setMcpStatus).catch(() => {});
    }, 60000);
    return () => clearInterval(interval);
  }, []);

  // Click outside to close agent/effort dropdowns
  useEffect(() => {
    const handler = (e: MouseEvent) => {
      const target = e.target as Node;
      const inAgent = [sidebarAgentRef.current, mainAgentRef.current, agentMenuRef.current]
        .some((el) => el?.contains(target));
      if (agentOpen && !inAgent) {
        setOpenMenu(null);
      }
      const inEffort = [sidebarEffortRef.current, mainEffortRef.current, effortMenuRef.current]
        .some((el) => el?.contains(target));
      if (effortOpen && !inEffort) {
        setOpenMenu(null);
      }
    };
    document.addEventListener("mousedown", handler);
    return () => document.removeEventListener("mousedown", handler);
  }, [agentOpen, effortOpen]);

  useEffect(() => {
    const handler = (e: KeyboardEvent) => {
      if (e.isComposing || e.keyCode === 229 || e.defaultPrevented || document.querySelector('[role="dialog"], [role="alertdialog"], dialog[open]')) return;
      if (visible && (openMenu === "agent" || openMenu === "effort") && e.key === "Escape") {
        e.preventDefault();
        e.stopImmediatePropagation();
        setOpenMenu(null);
      }
    };
    window.addEventListener("keydown", handler, true);
    return () => window.removeEventListener("keydown", handler, true);
  }, [visible, openMenu]);

  const onSelectSession = useCallback(
    async (session: Session) => {
      await selectSession(session, selectedModel, models);
      clearAgentRunBoard();
    },
    [selectSession, selectedModel, models, clearAgentRunBoard],
  );

  const onNewSession = useCallback(async () => {
    const model = await newSession(selectedModel, models);
    setSelectedModel(model);
    setSelectedAgent("default");
    clearAgentRunBoard();
  }, [newSession, selectedModel, models, setSelectedModel, clearAgentRunBoard]);

  // Keep the snapshot visible and editable. Never send or overwrite an existing draft.
  const [workbenchDraft, setWorkbenchDraft] = useState("");
  useEffect(() => {
    const receive = (event: Event) => setWorkbenchDraft((event as CustomEvent<string>).detail);
    window.addEventListener("workbench-draft", receive);
    return () => window.removeEventListener("workbench-draft", receive);
  }, []);
  const creatingForWorkbench = useRef(false);
  useEffect(() => {
    if (!visible || !workbenchDraft) return;
    if (!activeSession) {
      if (creatingForWorkbench.current) return;
      creatingForWorkbench.current = true;
      void onNewSession().catch(() => {
        setWorkbenchDraft("");
        toast.error("创建会话失败，请重试");
      }).finally(() => { creatingForWorkbench.current = false; });
      return;
    }
    setDraftText(prev => prev ? `${prev}\n\n${workbenchDraft}` : workbenchDraft);
    setWorkbenchDraft("");
    toast.info("已将工作台数据放入草稿，请确认后发送");
  }, [visible, workbenchDraft, activeSession, onNewSession]);

  // Global keyboard shortcuts: / focus input, Cmd+Shift+N new session (Cmd+K opens Command Palette)
  useEffect(() => {
    const handler = (e: KeyboardEvent) => {
      if (!visible || document.hidden || e.isComposing || e.keyCode === 229 || e.repeat || e.defaultPrevented || openMenu) return;
      if (document.querySelector('[role="dialog"], [role="alertdialog"], dialog[open], [role="menu"]')) return;
      const target = e.target as HTMLElement;
      const isTyping =
        target.tagName === "INPUT" ||
        target.tagName === "TEXTAREA" ||
        target.isContentEditable;
      if (e.key === "/" && !isTyping) {
        e.preventDefault();
        document.querySelector<HTMLTextAreaElement>('[data-chat-input="true"]')?.focus();
      }
      if ((e.metaKey || e.ctrlKey) && e.shiftKey && e.key.toLowerCase() === "n") {
        e.preventDefault();
        onNewSession();
      }
    };
    window.addEventListener("keydown", handler);
    return () => window.removeEventListener("keydown", handler);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [visible, openMenu, onNewSession]);

  // Handle global Command Palette (⌘K) actions
  useEffect(() => {
    const onPaletteAction = (event: Event) => {
      // The palette dispatches synchronously before React commits navigation back to chat.
      const action = (event as CustomEvent<CommandPaletteAction>).detail;
      if (!action) return;
      switch (action.type) {
        case "new_chat":
          void onNewSession();
          break;
        case "open_providers":
          setShowProviders(true);
          break;
        case "open_mcp":
          setShowMcpServers(true);
          break;
        case "open_skills":
          setShowSkills(true);
          break;
        case "open_tasks":
          setShowTasks(true);
          break;
        case "open_scheduled":
          setShowScheduledTasks(true);
          break;
        case "switch_workspace":
          setWorkspace(action.workspace);
          break;
        case "open_session":
          void handleExternalOpenSession(action.sessionId);
          break;
      }
    };
    window.addEventListener("crab:command-palette-action", onPaletteAction);
    return () => window.removeEventListener("crab:command-palette-action", onPaletteAction);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [handleExternalOpenSession, onNewSession, setWorkspace]);

  const handleToggleHistorySearchable = useCallback(async (session: Session) => {
    try {
      const updated = await sessionsApi.updateSession(session.session_id, {
        history_searchable: !session.history_searchable,
      });
      setSessions((current) => current.map((item) => item.session_id === updated.session_id ? updated : item));
      if (activeSession?.session_id === updated.session_id) setActiveSession(updated);
    } catch (error) {
      console.error("Failed to update historical search access", error);
    }
  }, [activeSession?.session_id, setActiveSession, setSessions]);

  const onSelectSessionById = useCallback(
    async (sessionId: string) => {
      await selectSessionById(sessionId, selectedModel, models);
    },
    [selectSessionById, selectedModel, models],
  );

  // ── Session menu: rename / pin / archive ─────────────────────
  // The server owns the ordering (pinned first, then updated_at), so a plain
  // re-fetch keeps the list consistent instead of re-sorting on the client.
  const handleUpdateSession = useCallback(
    async (session: Session, patch: sessionsApi.SessionUpdate) => {
      const updated = await sessionsApi.updateSession(session.session_id, patch);
      const ws = session.workspace || workspace || "";
      sessionsApi.listSessions(ws).then(setSessions).catch(() => {
        setSessions((cur) => cur.map((x) => x.session_id === updated.session_id ? updated : x));
      });
      if (activeSession?.session_id === updated.session_id) {
        if (patch.archived) {
          // Archiving the open session moves the user off it: pick the next
          // visible session, or start a fresh one when nothing is left.
          setActiveSession(null);
          setMessages([]);
          sessionsApi.listSessions(ws).then((rest) => {
            if (rest.length > 0) void onSelectSession(rest[0]);
            else void onNewSession();
          }).catch(() => {});
        } else {
          setActiveSession(updated);
        }
      }
    },
    [activeSession, workspace, setSessions, setActiveSession, setMessages, onSelectSession, onNewSession],
  );

  const handleDuplicateSession = useCallback(
    async (session: Session) => {
      const copy = await sessionsApi.duplicateSession(session.session_id);
      setSessions((cur) => [copy, ...cur.filter((x) => x.session_id !== copy.session_id)]);
      void onSelectSession(copy);
    },
    [setSessions, onSelectSession],
  );

  const _OFFICE_EXTS = [".docx", ".xlsx", ".pptx"];
  const _TEXT_EXTS = [".pdf", ".csv", ".txt", ".md", ".json", ".xml", ".html", ".htm", ".py", ".js", ".ts", ".tsx", ".jsx", ".java", ".go", ".rs", ".c", ".cpp", ".h", ".sh", ".yaml", ".yml", ".toml", ".ini", ".cfg", ".sql", ".r", ".rb", ".php", ".css", ".scss", ".vue", ".svelte"];

  const processImageFile = (file: File) => {
    if (!file.type.startsWith("image/")) return;
    if (file.size > 5 * 1024 * 1024) {
      toast.error(t("chat.imageTooLarge", "Image exceeds 5MB limit"));
      return;
    }
    const sid = activeSession?.session_id;
    if (!sid) return;
    const reader = new FileReader();
    reader.onload = (e) => {
      const dataUrl = e.target?.result as string;
      if (!dataUrl) return;
      updateSessionDraft(sid, prev => {
        if (prev.images.length >= 5) {
          toast.warning(t("chat.tooManyImages", "Up to 5 images per message"));
          return prev;
        }
        return { ...prev, images: [...prev.images, dataUrl] };
      });
    };
    reader.onerror = () => toast.error(t("chat.imageReadFailed", "Image could not be read"));
    reader.onabort = reader.onerror;
    reader.readAsDataURL(file);
  };

  const processDocFile = async (file: File) => {
    const ext = "." + file.name.split(".").pop()?.toLowerCase();
    if (!_OFFICE_EXTS.includes(ext) && !_TEXT_EXTS.includes(ext)) {
      toast.warning(t("chat.unsupportedFileType", { name: file.name, defaultValue: `Unsupported file type: ${file.name}` }));
      return;
    }

    const sid = activeSession?.session_id;
    if (!sid) return;
    try {
      const { uploadFile } = await import("../api/files");
      const result = await uploadFile(file);
      updateSessionDraft(sid, prev => ({ ...prev, files: [...prev.files, { name: file.name, path: result.path, size: result.size }] }));
    } catch (e) {
      console.error("File upload failed:", e);
      toast.error(e instanceof Error ? e.message : t("chat.uploadFailed", "File upload failed"));
    }
  };

  const processFile = (file: File) => {
    if (file.type.startsWith("image/")) {
      processImageFile(file);
    } else {
      processDocFile(file);
    }
  };

  const handleFilePaste = (e: React.ClipboardEvent) => {
    const items = e.clipboardData?.items;
    if (!items) return;
    let hasFile = false;
    for (const item of Array.from(items)) {
      if (item.kind === "file") {
        const file = item.getAsFile();
        if (file) {
          hasFile = true;
          processFile(file);
        }
      }
    }
    if (hasFile) e.preventDefault();
  };

  const handleFileUpload = () => {
    const el = document.createElement("input");
    el.type = "file";
    el.accept = ["image/*", ..._OFFICE_EXTS, ..._TEXT_EXTS].join(",");
    el.multiple = true;
    el.onchange = (e) => {
      const files = (e.target as HTMLInputElement).files;
      if (files) Array.from(files).forEach(processFile);
    };
    el.click();
  };

  const handleReference = (entries: unknown) => {
    const sid = activeSession?.session_id;
    if (!sid) return;
    const refs = normalizeReferences(entries, activeSession?.workspace || workspace);
    if (!refs.length) { toast.warning(i18n.language.startsWith('zh') ? '未找到当前工作区的有效路径' : 'No valid paths in this workspace'); return; }
    updateSessionDraft(sid, cur => ({ ...cur, references: mergeReferences(cur.references, refs) }));
  };

  const handleDrop = (e: React.DragEvent) => {
    e.preventDefault();
    if (Array.from(e.dataTransfer.types).includes(WORKSPACE_PATHS_MIME)) {
      try { handleReference(JSON.parse(e.dataTransfer.getData(WORKSPACE_PATHS_MIME))); } catch { /* Invalid drag payload. */ }
      return;
    }
    const files = e.dataTransfer?.files;
    if (files) Array.from(files).forEach(processFile);
  };

  const handleDragOver = (e: React.DragEvent) => {
    e.preventDefault();
    if (Array.from(e.dataTransfer.types).includes(WORKSPACE_PATHS_MIME)) e.dataTransfer.dropEffect = "copy";
  };

  const parseAgentMentions = (text: string, profiles: AgentProfileType[]) => {
    const enabled = profiles.filter((p) => p.enabled);
    const matches: AgentProfileType[] = [];
    const tokens = text.split(/\s+/);
    for (const p of enabled) {
      if (tokens.includes(`@${p.name}`)) matches.push(p);
    }
    return matches;
  };

  const submitting = useRef(new Set<string>());
  const visibleSession = useRef(activeSession?.session_id);
  visibleSession.current = activeSession?.session_id;
  const submitAnswer = useCallback(async (sid: string, inputId: string, answer: string) => {
    if (!sid || submitting.current.has(inputId)) return false;
    submitting.current.add(inputId);
    try {
      await sessionsApi.submitInput(sid, inputId, answer);
      if (visibleSession.current === sid) setMessages((prev) =>
        prev.map((m) =>
          m.confirm_id === inputId ? { ...m, confirmed: true, input_answer: answer } : m,
        ),
      );
      feedback?.current?.resolve(inputId);
      return true;
    } catch (err) {
      toast.error(err instanceof Error ? err.message : t("chat.inputFailed", "Failed to submit answer"));
      return false;
    } finally { submitting.current.delete(inputId); }
  }, [setMessages, t]);
  const handleUserInput = useCallback((inputId: string, answer: string) => {
    return activeSession ? submitAnswer(activeSession.session_id, inputId, answer) : Promise.resolve(false);
  }, [activeSession, submitAnswer]);

  const doSend = async (rawText: string, images: string[], files: { name: string; path: string; size: number }[] = [], references: WorkspaceReference[] = []) => {
    if (!activeSession) return;
    const sid = activeSession.session_id;
    const wasSending = sending;
    let text = rawText;

    // Append file references to the prompt text
    if (files.length > 0) {
      const fileList = files.map((f) => `- ${f.path} (${f.name}, ${(f.size / 1024).toFixed(0)}KB)`).join("\n");
      text = text + (text ? "\n\n" : "") + `📎 附件：\n${fileList}\n\n请先读取附件内容，然后根据我的请求处理。`;
    }

    // Snapshot before React runs the updater: delegation may rewrite text below.
    const referenceSuffix = references.length ? `\n\n${formatReferences(references)}` : "";
    const bubbleContent = text + referenceSuffix;
    const localId = `u-${Date.now()}`;
    setMessages((prev) => [
      ...prev,
      {
        id: localId,
        role: "user",
        content: bubbleContent,
        images: images.length > 0 ? images : undefined,
      },
    ]);
    setSending(true);
    try {
      const mentions = parseAgentMentions(text, agentProfiles);
      if (mentions.length > 0) {
        const mainText = text.replace(/@\w+/g, "").replace(/\s+/g, " ").trim();
        if (mentions.length === 1) {
          const taskText = mainText || "Please complete this task";
          text = `[delegate_task] agent_name="${mentions[0].name}" task="${taskText.replace(/"/g, "'")}"\n\nOriginal request: ${text}`;
        } else {
          const tasksJson = mentions.map((m) => ({
            agent_name: m.name,
            task: mainText || "Please complete this task",
          }));
          text = `[delegate_parallel] tasks=${JSON.stringify(tasksJson)}\n\nOriginal request: ${text}`;
        }
      }
      const result = await sessionsApi.sendPrompt(
        activeSession.session_id,
        (text + referenceSuffix) || "Please analyze this image",
        promptModel,
        images.length > 0 ? images : undefined,
        selectedAgent,
        activeEffort,
        promptProvider,
        currentDocPath || undefined,
        mode === "work" ? workspaceType : undefined,
        mode === "work" && workspaceType !== "browser",
      );
      // Adopt persisted user_message_id so post-run DB sync & abort reload keep
      // the same React key and never duplicate the user bubble.
      if (visibleSession.current === sid && result?.user_message_id) {
        const dbId = `db-${result.user_message_id}`;
        setMessages((prev) => prev.map((m) => (m.id === localId ? { ...m, id: dbId } : m)));
      }
    } catch (error) {
      if (visibleSession.current === sid && !wasSending) setSending(false);
      // Roll back the failed optimistic bubble and restore composer draft/attachments
      if (visibleSession.current === sid) setMessages((prev) => prev.filter((m) => m.id !== localId));
      updateSessionDraft(sid, cur => ({ ...restoreFailedDraft(cur, { text: rawText, images, files, references }), references: mergeReferences(references, cur.references) }));
      toast.error(error instanceof Error ? error.message : t("chat.sendFailed"));
    }
  };

  useVoiceDestination({
    destination: JSON.stringify([
      activeSession?.session_id,
      activeBranch,
      selectedAgent,
      promptModel,
      promptProvider,
      activeEffort,
      mode,
      workspaceType,
      currentDocPath,
    ]),
    blocked:
      !activeSession ||
      sending ||
      replaying ||
      !!localeMismatch ||
      !!(activeSession.prompt_locale && activeSession.prompt_locale !== i18n.language),
    send: text => void doSend(text, [], []),
    options: {
      current: activeSession?.session_id, workspace, submit: submitAnswer,
      model: promptModel, provider: promptProvider, agent: selectedAgent, effort: activeEffort,
    },
  });

  const handleSend = async (text: string) => {
    if ((!text.trim() && pendingImages.length === 0 && pendingFiles.length === 0 && pendingReferences.length === 0) || !activeSession)
      return;

    const goalCommand = text.trim().match(/^\/goal(?:\s+([\s\S]+))?$/);
    if (goalCommand) {
      if (goalSaving) return;
      if (goalCommand[1]) {
        try {
          await saveGoal({
            objective: goalCommand[1].trim(),
            success_criteria: [],
            constraints: [],
            auto_continue: false,
          });
          consumeDraft(activeSession.session_id, text, [], []);
        } catch (error) { toast.error(error instanceof Error ? error.message : t("chat.goalSaveFailed")); }
      } else {
        consumeDraft(activeSession.session_id, text, [], []);
        setGoalComposerOpen(true);
      }
      return;
    }

    // Check locale mismatch (keep draft & attachments intact until user confirms)
    const currentLocale = i18n.language;
    if (activeSession.prompt_locale && activeSession.prompt_locale !== currentLocale) {
      setLocaleMismatch({ pendingText: text, pendingImages: [...pendingImages], pendingFiles: [...pendingFiles], pendingReferences: [...pendingReferences] });
      return;
    }

    const images = [...pendingImages];
    const files = [...pendingFiles];
    const references = [...pendingReferences];
    consumeDraft(activeSession.session_id, text, images, files, references);
    void doSend(text, images, files, references);
  };

  const handleRetryLast = useCallback(() => {
    if (!activeSession || sending) return;
    for (let i = messages.length - 1; i >= 0; i -= 1) {
      if (messages[i].role === "user" && messages[i].content) {
        const { text, references } = splitReferences(messages[i].content);
        void doSend(text, messages[i].images ?? [], [], references);
        return;
      }
    }
  }, [activeSession, sending, messages]);

  const handleEditMessage = useCallback((content: string) => {
    const { text, references } = splitReferences(content);
    setDraftText(text);
    setPendingReferences(prev => mergeReferences(prev, references));
    setTimeout(() => {
      document.querySelector<HTMLTextAreaElement>('[data-chat-input="true"]')?.focus();
    }, 0);
  }, []);

  const handleSendWithLocale = async () => {
    if (!activeSession || !localeMismatch || localeSendInProgress.current) return;
    localeSendInProgress.current = true;
    const locale = i18n.language;
    try {
      await sendWithLocale(activeSession.session_id, locale, localeMismatch,
        ({ pendingText, pendingImages, pendingFiles, pendingReferences }) => visibleSession.current === activeSession.session_id ? doSend(pendingText, pendingImages, pendingFiles, pendingReferences) : Promise.resolve(),
        () => {
          if (visibleSession.current === activeSession.session_id) {
            setActiveSession({ ...activeSession, prompt_locale: locale });
            consumeDraft(activeSession.session_id, localeMismatch.pendingText, localeMismatch.pendingImages, localeMismatch.pendingFiles, localeMismatch.pendingReferences);
            setLocaleMismatch(null);
          }
        });
    } catch (e) {
      console.error("Failed to synchronize locale or reset system prompt:", e);
      toast.error(t("localeMismatch.resetFailed"));
    } finally {
      localeSendInProgress.current = false;
    }
  };

  const pendingApprovals = useRef(new Set<string>());
  const handleToolConfirm = useCallback(async (confirmId: string, approved: boolean) => {
    const sid = activeSession?.session_id;
    if (!sid || !visible || pendingApprovals.current.has(confirmId)) return;
    pendingApprovals.current.add(confirmId);
    setMessages((prev) =>
      prev.map((m) =>
        m.confirm_id === confirmId ? { ...m, confirmed: approved } : m,
      ),
    );
    try {
      await sessionsApi.confirmTool(sid, confirmId, approved);
    } catch (err) {
      if (visibleSession.current !== sid) return;
      setMessages((prev) =>
        prev.map((m) =>
          m.confirm_id === confirmId ? { ...m, confirmed: undefined } : m,
        ),
      );
      toast.error(err instanceof Error ? err.message : t("chat.confirmFailed", "Confirmation failed or expired"));
    } finally {
      pendingApprovals.current.delete(confirmId);
    }
  }, [activeSession?.session_id, setMessages, t, visible]);



  const handleDelegateFromModal = async (
    tasks: { agent_name: string; task: string }[],
  ) => {
    if (!activeSession || sending) return;
    setShowDelegate(false);
    const names = tasks.map((t) => `@${t.agent_name}`).join(" ");
    const taskDesc =
      tasks.length === 1
        ? tasks[0].task
        : tasks.map((t) => `${t.agent_name}: ${t.task}`).join("; ");
    const localId = `u-${Date.now()}`;
    setMessages((prev) => [
      ...prev,
      {
        id: localId,
        role: "user",
        content: `${names} ${taskDesc}`,
      },
    ]);
    setSending(true);
    try {
      let promptText: string;
      if (tasks.length === 1) {
        promptText = `[delegate_task] agent_name="${tasks[0].agent_name}" task="${tasks[0].task.replace(/"/g, "'")}"`;
      } else {
        promptText = `[delegate_parallel] tasks=${JSON.stringify(tasks)}`;
      }
      const res = await sessionsApi.sendPrompt(activeSession.session_id, promptText, promptModel, undefined, selectedAgent, activeEffort, promptProvider);
      if (res?.user_message_id) {
        const dbId = `db-${res.user_message_id}`;
        setMessages((prev) => prev.map((m) => (m.id === localId ? { ...m, id: dbId } : m)));
      }
    } catch (err) {
      setSending(false);
      setMessages((prev) => prev.filter((m) => m.id !== localId));
      toast.error(err instanceof Error ? err.message : "Delegation failed");
    }
  };

  const handleExportReport = async () => {
    if (!activeSession) return;
    const token = localStorage.getItem("crab_token") || "";
    try {
      const resp = await fetch(
        `/api/sessions/${encodeURIComponent(activeSession.session_id)}/report`,
        {
          headers: token ? { Authorization: `Bearer ${token}` } : {},
        },
      );
      if (!resp.ok) {
        throw new Error(`HTTP ${resp.status}`);
      }
      const text = await resp.text();
      const blob = new Blob([text], { type: "text/markdown" });
      const url = URL.createObjectURL(blob);
      const a = document.createElement("a");
      a.href = url;
      a.download = `crabagent-report-${activeSession.session_id.slice(0, 8)}.md`;
      a.click();
      URL.revokeObjectURL(url);
    } catch (err) {
      toast.error(err instanceof Error ? err.message : "Export failed");
    }
  };

  const quickActionPrompts: Record<string, string> = {
    digest: t("quickAction.digestPrompt"),
    remind: t("quickAction.remindPrompt"),
    inbox: t("quickAction.inboxPrompt"),
  };

  const handleQuickAction = useCallback(
    async (action: "digest" | "remind" | "inbox") => {
      const promptText = quickActionPrompts[action];
      if (!promptText) return;
      // Ensure we have an active session
      let sid = activeSession?.session_id;
      if (!sid) {
        const model = await newSession(selectedModel, models);
        setSelectedModel(model);
        sid = ""; // newSession sets activeSession via state; next render will have it
      }
      if (!activeSession && !sid) return;
      const targetSid = activeSession?.session_id || sid;
      if (!targetSid) return;
      const localId = `u-${Date.now()}`;
      setMessages((prev) => [
        ...prev,
        { id: localId, role: "user", content: promptText },
      ]);
      setSending(true);
      try {
        const result = await sessionsApi.sendPrompt(targetSid, promptText, activeSession ? promptModel : selectedModel, undefined, activeSession ? selectedAgent : "default", activeSession ? activeEffort : undefined, activeSession ? promptProvider : selectedProvider ?? undefined);
        // Adopt the persisted id so memory receipts (keyed by anchor id) can
        // locate this turn, and the end-of-run DB refresh keeps the same key.
        if (visibleSession.current === sid && result?.user_message_id) {
          const dbId = `db-${result.user_message_id}`;
          setMessages((prev) => prev.map((m) => (m.id === localId ? { ...m, id: dbId } : m)));
        }
      } catch (err) {
        if (visibleSession.current !== targetSid) return;
        setSending(false);
        setMessages((prev) => prev.filter((m) => m.id !== localId));
        toast.error(err instanceof Error ? err.message : "Quick action failed");
      }
    },
    [activeSession, selectedModel, models, selectedProvider, newSession, setMessages, setSending, setSelectedModel, quickActionPrompts, promptModel, promptProvider, selectedAgent, activeEffort],
  );

  const handleNotificationAction = useCallback(
    (n: { title: string; body: string }) => {
      const text = `${n.title ? `${n.title}\n\n` : ""}${n.body}`;
      setDraftText(text);
      setTimeout(() => {
        document.querySelector<HTMLTextAreaElement>('[data-chat-input="true"]')?.focus();
      }, 0);
    },
    [],
  );

  useEffect(() => {
    if (currentDocPath) {
      const type = detectWorkspaceType(currentDocPath);
      setWorkspaceType(type);
    }
  }, [currentDocPath]);

  const handleAIEdit = useCallback((instruction: string, selectedText: string) => {
    // Workspace context (file path, type) is already injected via workspace message.
    // Only need to send the selected text + instruction.
    if (!activeSession) return;
    const text = selectedText
      ? `修改这段内容（原文）：\n\n> ${selectedText}\n\n修改要求：${instruction}`
      : instruction;
    if (text.trim() && !sending) {
      setMessages((prev) => [...prev, { id: `u-${Date.now()}`, role: "user", content: text }]);
      setSending(true);
      sessionsApi.sendPrompt(
        activeSession.session_id, text, promptModel, undefined, selectedAgent,
        activeEffort, promptProvider,
        currentDocPath || undefined,
        mode === "work" ? workspaceType : undefined,
        mode === "work",
      )
        .catch(() => setSending(false));
    }
  }, [activeSession, promptModel, selectedAgent, activeEffort, promptProvider, currentDocPath, mode, workspaceType, sending, setMessages, setSending]);

  const completedTasks = agentRunBoardRuns.filter((t) => t.status === "done");

  const openCompression = () => {
    const matchedProvider = providerModels.find((item) =>
      item.models.some((model) => model.id === selectedModel),
    )?.provider.name || "";
    setCompressionModel(selectedModel);
    setCompressionProvider(selectedProvider || matchedProvider);
    setCompressionError("");
    setShowCompression(true);
  };

  const runCompression = async () => {
    if (!activeSession || !compressionModel || !compressionProvider) return;
    setCompressing(true);
    setCompressionError("");
    try {
      if (!await compressActive(compressionModel, compressionProvider)) return;
      setStatsTick((k) => k + 1);
      setShowCompression(false);
    } catch (err) {
      setCompressionError(err instanceof Error ? err.message : t("compression.failed"));
    } finally {
      setCompressing(false);
    }
  };

  return (
    <OpenWorkspaceFileContext.Provider value={handleOpenDoc}>
    <div className="chat-page-background relative flex h-full overflow-hidden bg-[var(--bg-primary)]">
      {/* ── Session List ── */}
      {mode === "chat" && (
        <SessionList
          sessions={sessions}
          activeId={activeSession?.session_id || null}
          onSelect={onSelectSession}
          onNew={onNewSession}
          onDelete={handleDeleteSession}
          onToggleHistorySearchable={handleToggleHistorySearchable}
          onUpdateSession={handleUpdateSession}
          onDuplicateSession={handleDuplicateSession}
          onOpenProviders={() => setShowProviders(true)}
          onOpenMcpServers={() => setShowMcpServers(true)}
          onOpenTasks={() => setShowTasks(true)}
          onOpenEmail={() => setShowEmail(true)}
          onOpenScheduledTasks={() => setShowScheduledTasks(true)}
          onOpenSkills={() => setShowSkills(true)}
          onQuickAction={handleQuickAction}
          mobileOpen={mobileSidebarOpen}
          onMobileClose={() => setMobileSidebarOpen(false)}
          workspace={activeSession?.workspace || workspace || undefined}
          activeMonitors={activeMonitors}
        />
      )}
      {mode === "work" && (
        <div className="w-12 shrink-0 border-r border-[var(--border)] bg-[var(--bg-secondary)] flex flex-col items-center py-2 gap-2">
          <button
            onClick={() => setMode("chat")}
            className="w-8 h-8 flex items-center justify-center rounded-lg hover:bg-[var(--bg-tertiary)] text-[var(--text-tertiary)] hover:text-[var(--text-primary)] transition-colors"
            title={t("session.sessions")}
          >
            <MessageSquare size={16} />
          </button>
          <button onClick={() => setMobileWorkChat((value) => !value)} className="md:hidden w-8 h-8 flex items-center justify-center rounded-lg hover:bg-[var(--bg-tertiary)] text-[var(--text-secondary)]" aria-label={mobileWorkChat ? t("document.workMode") : t("document.chatMode")} title={mobileWorkChat ? t("document.workMode") : t("document.chatMode")}>
            <LayoutPanelLeft size={16} />
          </button>
        </div>
      )}

      {mode === "work" ? (
        /* ── WORK MODE ───────────────────────────────────────── */
        <>
          {/* AI Chat — left sidebar (resizable on desktop) */}
          <div
            className={cn("relative shrink-0 min-h-0 overflow-hidden border-r border-[var(--border)] flex-col md:flex", mobileWorkChat ? "flex max-md:flex-1 max-md:!w-0" : "hidden")}
            style={{ width: workChatWidth }}
          >
            {/* Right-edge resize handle for Work-mode chat sidebar */}
            <div
              onMouseDown={handleWorkChatResizeStart}
              className="hidden md:block absolute right-0 inset-y-0 w-1.5 z-20 cursor-col-resize hover:bg-[var(--brand)]/40 transition-colors"
              title="拖拽调整宽度"
            />
            <div className="flex-1 min-h-0 flex flex-col">
              {activeSession ? (
                <>
                  {replaying && replayProgress.total > 0 && (
                    <div className="px-4 pt-2 pb-1 border-b border-[var(--border)] bg-[var(--bg-secondary)]">
                      <div className="flex items-center justify-between mb-1">
                        <span className="text-xs text-[var(--success)] flex items-center gap-1.5">
                          <Sparkles size={11} className="animate-pulse" />
                          {t("chat.replayingBranch")}
                        </span>
                        <span className="text-xs text-[var(--text-tertiary)] font-mono">
                          {replayProgress.current} / {replayProgress.total}
                        </span>
                      </div>
                      <div className="h-1 rounded-full overflow-hidden bg-[var(--bg-tertiary)]">
                        <div
                          className="h-full transition-all duration-200 rounded-full bg-gradient-to-r from-[var(--success)] to-[var(--accent)]"
                          style={{
                            width: `${(replayProgress.current / replayProgress.total) * 100}%`,
                          }}
                        />
                      </div>
                    </div>
                  )}
                  {goal && <GoalCard goal={goal} busy={goalSaving || sending} onPause={() => setGoalStatus("paused")} onResume={() => setGoalStatus("active")} onEdit={() => setGoalComposerOpen(true)} onHistory={() => setGoalTimelineOpen(true)} />}
                  <ConversationTimeline branch={activeBranch}
                    sessionId={activeSession.session_id}
                    workspace={activeSession.workspace || workspace || undefined}
                    onVisibleImage={requestMessageImages}
                    messages={messages}
                    connected={connected}
                    sending={sending}
                    onToolConfirm={handleToolConfirm}
                    onUserInput={handleUserInput}
                    onBranch={handleBranch}
                    onRetry={handleRetryLast}
                    onEditMessage={handleEditMessage}
                    replaying={replaying}
                    loadingMessages={loadingMessages} hasOlder={hasOlder} loadingOlder={loadingOlder} loadOlder={loadOlder}
                    externalSubAgentId={viewingSubAgent}
                    onSelectAgent={setViewingSubAgent}
                    getSubAgentContent={getSubAgentContent}
                  />
                  <McpStatusBar status={mcpStatus} />

                  <ChatComposerBar
                    compact
                    sessionId={activeSession?.session_id ?? null}
                    messages={messages}
                    sending={sending}
                    replaying={replaying}
                    statsTick={statsTick}
                    hasGoal={!!goal}
                    draftText={draftText}
                    onDraftTextChange={setDraftText}
                    pendingImages={pendingImages}
                    onRemoveImage={(i) => setPendingImages((prev) => prev.filter((_, idx) => idx !== i))}
                    pendingFiles={pendingFiles}
                    pendingReferences={pendingReferences}
                    onRemoveReference={(path) => setPendingReferences(prev => prev.filter(ref => ref.path !== path))}
                    onRemoveFile={(i) => setPendingFiles((prev) => prev.filter((_, idx) => idx !== i))}
                    onSend={handleSend}
                    onAbort={handleAbort}
                    onFileUpload={handleFileUpload}
                    onFilePaste={handleFilePaste}
                    onDelegateOpen={() => setShowDelegate(true)}
                    onGoalOpen={() => setGoalComposerOpen(true)}
                    onToolConfirm={handleToolConfirm}
                    onUserInput={handleUserInput}
                    onDrop={handleDrop}
                    onDragOver={handleDragOver}
                    agentProfiles={agentProfiles}
                    selectedAgent={selectedAgent}
                    onSelectAgent={handleSelectAgent}
                    isAcp={isAcp}
                    acpCatalogue={acpCatalogue}
                    acpModel={acpModel}
                    onAcpModelChange={handleAcpModelChange}
                    onVerifyAntigravity={onVerifyAntigravity}
                    modelsLoading={modelsLoading}
                    modelsError={modelsError}
                    providerModels={providerModels}
                    selectedModel={selectedModel}
                    selectedProvider={selectedProvider}
                    onModelChange={handleModelChange}
                    onModelInput={handleModelInput}
                    effortOptions={effortOptions}
                    activeEffort={activeEffort}
                    onEffortChange={handleEffortChange}
                    openMenu={openMenu}
                    onOpenMenuChange={setOpenMenu}
                    agentAnchorRef={sidebarAgentRef}
                    effortAnchorRef={sidebarEffortRef}
                    agentMenuRef={agentMenuRef}
                    effortMenuRef={effortMenuRef}
                  />
                </>
              ) : (
                <div className="flex-1 flex items-center justify-center px-4">
                  <div className="text-center">
                    <div className="w-11 h-11 rounded-2xl mx-auto mb-3 flex items-center justify-center text-xl bg-[var(--bg-elevated)] border border-[var(--border)] shadow-[var(--shadow-sm)]">
                      🦀
                    </div>
                    <p className="text-xs text-[var(--text-tertiary)]">{t("chatPage.welcome")}</p>
                  </div>
                </div>
              )}
            </div>
          </div>

          {/* Workspace — right side (flex-1) */}
          <div className={cn("flex-1 flex-col min-w-0 bg-[var(--bg-primary)] md:flex", mobileWorkChat ? "hidden" : "flex")}>
            <WorkspaceCanvasHeader
              activeTab={workspaceType === "browser" ? "browser" : meetingActive ? "meeting" : "workspace"}
              activeTitle={
                docState?.fileName
                  ?? (currentDocPath ? currentDocPath.split("/").pop() : null)
                  ?? (meetingActive ? t("meeting.titlePlaceholder") : null)
              }
              workspace={workspace}
              onWorkspaceChange={setWorkspace}
              activeMonitors={activeMonitors}
              showFiles={showWorkFiles}
              onToggleFiles={() => setShowWorkFiles((v) => !v)}
              onExitWorkMode={() => setMode("chat")}
              onNewSession={onNewSession}
              onSelectWorkspaceTab={() => {
                setBrowserMode(false);
                setMeetingActive(false);
                if (workspaceType === "browser" || workspaceType === "meeting") {
                  setWorkspaceType(currentDocPath ? detectWorkspaceType(currentDocPath) : "document");
                }
              }}
              onStartMeeting={handleStartMeeting}
              onEnterBrowser={handleEnterBrowserMode}
              onCloseActiveItem={
                docState || currentDocPath || meetingActive
                  ? () => { setDocState(null); setCurrentDocPath(null); setMeetingActive(false); }
                  : undefined
              }
            />

            {/* Workspace content — horizontal: content + file list */}
            <div className="flex-1 min-h-0 flex">
              {/* Content area (left) */}
              <div className="flex-1 min-h-0 overflow-hidden">
                <Suspense fallback={<Loader2 role="status" className="mx-auto mt-8 motion-safe:animate-spin" />}>
                {workspaceType === "browser" ? (
                  <BrowserPanel />
                ) : meetingActive && activeSession ? (
                  <MeetingPanel
                    sessionId={activeSession.session_id}
                    workspace={workspace}
                    model={promptModel}
                    provider={promptProvider}
                    onPrompt={(text) => {
                      setMessages((prev) => [...prev, { id: `u-${Date.now()}`, role: "user", content: text }]);
                      setSending(true);
                      sessionsApi.sendPrompt(activeSession.session_id, text, promptModel, undefined, selectedAgent, activeEffort, promptProvider, currentDocPath || undefined)
                        .catch(() => setSending(false));
                    }}
                  />
                ) : workspaceType === "code" && currentDocPath ? (
                  <CodePanel
                    collaborationEnabled={collaborationEnabled}
                    collaborationBranch={activeBranch}
                    sessionId={activeSession?.session_id}
                    initialPath={currentDocPath}
                    initialContent=""
                    absolute={currentDocPath.startsWith("/") || Boolean(activeSession?.workspace || workspace)}
                    workMode={true}
                  />
                ) : workspaceType === "prototype" && currentDocPath ? (
                  <PrototypePanel
                    collaborationEnabled={collaborationEnabled}
                    collaborationBranch={activeBranch}
                    sessionId={activeSession?.session_id}
                    key={currentDocPath}
                    filePath={currentDocPath}
                    onClose={() => { setDocState(null); setCurrentDocPath(null); }}
                  />
                ) : workspaceType === "markdown" && currentDocPath ? (
                  <MarkdownPanel
                    collaborationEnabled={collaborationEnabled}
                    collaborationBranch={activeBranch}
                    sessionId={activeSession?.session_id}
                    key={currentDocPath}
                    filePath={currentDocPath}
                    absolute={currentDocPath.startsWith("/") || Boolean(activeSession?.workspace || workspace)}
                    onClose={() => { setDocState(null); setCurrentDocPath(null); }}
                  />
                ) : docState ? (
                  <DocumentPanel
                    collaborationEnabled={collaborationEnabled}
                    collaborationBranch={activeBranch}
                    sessionId={activeSession?.session_id}
                    doc={docState}
                    onClose={() => { setDocState(null); setCurrentDocPath(null); }}
                    maximized={false}
                    onDownload={() => {
                      if (docState?.filePath) {
                        const link = document.createElement("a");
                        link.href = `/api/documents/download?path=${encodeURIComponent(docState.filePath)}`;
                        link.download = docState.fileName;
                        link.click();
                      }
                    }}
                    onRefreshPreview={async () => {
                      if (!docState?.filePath) return;
                      setDocState((prev) => prev ? { ...prev, previewLoading: true } : prev);
                      try {
                        const preview = await documentsApi.getPreview(
                          docState.filePath,
                          docState.workspace || activeSession?.workspace || "",
                        );
                        setDocState((prev) => prev ? {
                          ...prev,
                          previewLoading: false,
                          previewHtml: preview.html,
        version: preview.version,
                          previewError: null,
                        } : prev);
                      } catch (e: any) {
                        setDocState((prev) => prev ? {
                          ...prev,
                          previewLoading: false,
                          previewError: e?.message || "刷新预览失败",
                        } : prev);
                      }
                    }}
                    workMode={true}
                    pendingHighlight={pendingHighlight}
                    onAIEdit={handleAIEdit}
                  />
                ) : (
                  <div className="h-full flex items-center justify-center text-[var(--text-tertiary)]">
                    <div className="text-center">
                      <LayoutPanelTop size={32} className="mx-auto mb-3 opacity-30" />
                      <p className="text-sm">{t("document.workModeEmpty")}</p>
                    </div>
                  </div>
                )}
                </Suspense>
              </div>

              {/* File list in work mode — right side */}
              <FileBrowser
                onReference={activeSession ? handleReference : undefined}
                collapsed={!showWorkFiles}
                onToggle={() => setShowWorkFiles((v) => !v)}
                sessionId={activeSession?.session_id || null}
                workspace={activeSession?.workspace || workspace || undefined}
                onOpenDoc={(path, name) => {
                  if (window.innerWidth < 768) setShowWorkFiles(false);
                  handleOpenDoc(path, name);
                }}
                refreshTrigger={fileTreeRefreshKey}
              />
            </div>
          </div>
        </>
      ) : (
        <>
        <div className="flex-1 flex flex-col min-w-0 min-h-0 overflow-hidden">
          {/* Lightweight session context bar */}
          <div className="flex items-center gap-1.5 px-3 sm:px-4 h-10 shrink-0 overflow-x-auto overscroll-x-contain border-b border-[var(--border-subtle)] bg-[var(--bg-primary)]/90">
            <Button
              size="icon"
              variant="ghost"
              onClick={() => setMobileSidebarOpen(true)}
              title={t("session.sessions")}
              className="md:hidden"
            >
              <Menu size={16} />
            </Button>
            <WorkspaceSwitcher current={workspace} onChange={setWorkspace} activeMonitors={activeMonitors} />
            <div className="flex-1 min-w-0">
              {activeSession && (
                <div className="flex items-center gap-2">
                  <BranchSelector
                    sessionId={activeSession.session_id}
                    activeBranch={activeBranch}
                    onSwitch={handleSwitchBranch}
                    onReplay={startReplay}
                  />
                  <Button
                    size="xs"
                    variant="ghost"
                    onClick={openCompression}
                    disabled={sending}
                    leftIcon={<Archive size={13} />}
                    title={t("compression.title")}
                    className="text-[var(--text-secondary)] hover:text-[var(--brand)]"
                  >
                    {t("compression.action")}
                  </Button>
                </div>
              )}
            </div>
            <NotificationBell onSwitchSession={handleExternalOpenSession} onNotificationAction={handleNotificationAction} />
            {completedTasks.length > 0 && (
              <Button
                size="icon"
                variant="ghost"
                onClick={() => setShowResultCompare(true)}
                title={t("taskBoard.title")}
                className="text-[var(--accent-2)] hover:text-[var(--accent-2)] hover:bg-[var(--accent-2-bg)]"
              >
                <Bot size={15} />
              </Button>
            )}
            <Button
              size="icon"
              variant="ghost"
              onClick={() => setShowFiles((v) => !v)}
              title={showFiles ? t("fileTree.hide") : t("fileTree.show")}
              className={cn(showFiles ? "text-[var(--brand)] bg-[var(--brand-bg)]" : "")}
            >
              {showFiles ? <PanelRightClose size={15} /> : <PanelRightOpen size={15} />}
            </Button>
            <Button
              size="icon"
              variant="ghost"
              onClick={() => setMode("work")}
              title={t("document.workMode")}
              className="text-[var(--text-tertiary)] hover:text-[var(--accent)] hover:bg-[var(--accent-bg)]"
            >
              <LayoutPanelLeft size={15} />
            </Button>
          </div>

        {activeSession ? (
          <>
            {replaying && replayProgress.total > 0 && (
              <div className="px-4 pt-2 pb-1 border-b border-[var(--border)] bg-[var(--bg-secondary)]">
                <div className="flex items-center justify-between mb-1">
                  <span className="text-xs text-[var(--success)] flex items-center gap-1.5">
                    <Sparkles size={11} className="animate-pulse" />
                    {t("chat.replayingBranch")}
                  </span>
                  <span className="text-xs text-[var(--text-tertiary)] font-mono">
                    {replayProgress.current} / {replayProgress.total}
                  </span>
                </div>
                <div className="h-1 rounded-full overflow-hidden bg-[var(--bg-tertiary)]">
                  <div
                    className="h-full transition-all duration-200 rounded-full bg-gradient-to-r from-[var(--success)] to-[var(--accent)]"
                    style={{
                      width: `${(replayProgress.current / replayProgress.total) * 100}%`,
                    }}
                  />
                </div>
              </div>
            )}

            {goal && <GoalCard goal={goal} busy={goalSaving || sending} onPause={() => setGoalStatus("paused")} onResume={() => setGoalStatus("active")} onEdit={() => setGoalComposerOpen(true)} onHistory={() => setGoalTimelineOpen(true)} />}
            <ConversationTimeline branch={activeBranch}
              sessionId={activeSession.session_id}
              workspace={activeSession.workspace || workspace || undefined}
              onVisibleImage={requestMessageImages}
              messages={messages}
              connected={connected}
              sending={sending}
              onToolConfirm={handleToolConfirm}
              onUserInput={handleUserInput}
              onBranch={handleBranch}
              onRetry={handleRetryLast}
              onEditMessage={handleEditMessage}
              replaying={replaying}
              loadingMessages={loadingMessages} hasOlder={hasOlder} loadingOlder={loadingOlder} loadOlder={loadOlder}
              externalSubAgentId={viewingSubAgent}
              onSelectAgent={setViewingSubAgent}
              getSubAgentContent={getSubAgentContent}
            />

            <McpStatusBar status={mcpStatus} />

            <ChatComposerBar
              sessionId={activeSession?.session_id ?? null}
              messages={messages}
              sending={sending}
              replaying={replaying}
              statsTick={statsTick}
              hasGoal={!!goal}
              draftText={draftText}
              onDraftTextChange={setDraftText}
              pendingImages={pendingImages}
              onRemoveImage={(i) => setPendingImages((prev) => prev.filter((_, idx) => idx !== i))}
              pendingFiles={pendingFiles}
                    pendingReferences={pendingReferences}
                    onRemoveReference={(path) => setPendingReferences(prev => prev.filter(ref => ref.path !== path))}
              onRemoveFile={(i) => setPendingFiles((prev) => prev.filter((_, idx) => idx !== i))}
              onSend={handleSend}
              onAbort={handleAbort}
              onFileUpload={handleFileUpload}
              onFilePaste={handleFilePaste}
              onDelegateOpen={() => setShowDelegate(true)}
              onGoalOpen={() => setGoalComposerOpen(true)}
              onToolConfirm={handleToolConfirm}
              onUserInput={handleUserInput}
              onDrop={handleDrop}
              onDragOver={handleDragOver}
              agentProfiles={agentProfiles}
              selectedAgent={selectedAgent}
              onSelectAgent={handleSelectAgent}
              isAcp={isAcp}
              acpCatalogue={acpCatalogue}
              acpModel={acpModel}
              onAcpModelChange={handleAcpModelChange}
              onVerifyAntigravity={onVerifyAntigravity}
              modelsLoading={modelsLoading}
              modelsError={modelsError}
              providerModels={providerModels}
              selectedModel={selectedModel}
              selectedProvider={selectedProvider}
              onModelChange={handleModelChange}
              onModelInput={handleModelInput}
              effortOptions={effortOptions}
              activeEffort={activeEffort}
              onEffortChange={handleEffortChange}
              openMenu={openMenu}
              onOpenMenuChange={setOpenMenu}
              agentAnchorRef={mainAgentRef}
              effortAnchorRef={mainEffortRef}
              agentMenuRef={agentMenuRef}
              effortMenuRef={effortMenuRef}
            />
          </>
        ) : (
          /* Empty state */
          <div className="flex-1 flex items-center justify-center px-4">
            <div className="text-center max-w-lg w-full animate-fade-in">
              <div className="w-12 h-12 rounded-2xl mx-auto mb-4 flex items-center justify-center text-2xl bg-[var(--bg-elevated)] border border-[var(--border)] shadow-[var(--shadow-sm)]">
                🦀
              </div>
              <h2 className="text-lg font-semibold tracking-[-0.02em] text-[var(--text-primary)] mb-1.5">
                {t("chatPage.welcome")}
              </h2>
              <p className="text-sm text-[var(--text-tertiary)] mb-6">
                {t("chat.welcomeSubtitle")}
              </p>
              <div className="grid grid-cols-2 gap-2.5 mb-6">
                {STARTER_PROMPTS.map((p, i) => (
                  <button
                    key={i}
                    onClick={async () => {
                      const prompt = t(p.promptKey);
                      await onNewSession();
                      setDraftText(prompt);
                      setTimeout(() => {
                        document.querySelector<HTMLTextAreaElement>('[data-chat-input="true"]')?.focus();
                      }, 50);
                    }}
                    className={cn(
                      "flex items-center gap-2.5 px-3.5 py-3 rounded-xl text-left",
                      "bg-[var(--bg-secondary)]/80 border border-[var(--border)]",
                      "hover:border-[var(--border-strong)] hover:bg-[var(--bg-elevated)]",
                      "transition-all group",
                    )}
                  >
                    <span className="text-[var(--text-tertiary)] group-hover:text-[var(--brand)] transition-colors">
                      {p.icon}
                    </span>
                    <span className="text-xs font-medium text-[var(--text-secondary)] group-hover:text-[var(--text-primary)]">
                      {t(p.labelKey)}
                    </span>
                  </button>
                ))}
              </div>
              <Button variant="brand" onClick={onNewSession} className="rounded-xl">
                <Sparkles size={14} /> {t("chat.startNewConversation")}
              </Button>
            </div>
          </div>
        )}
        </div>

        <FileBrowser
                onReference={activeSession ? handleReference : undefined}
        collapsed={!showFiles}
        onToggle={() => setShowFiles((v) => !v)}
        sessionId={activeSession?.session_id || null}
        workspace={activeSession?.workspace || workspace || undefined}
        onOpenDoc={handleOpenDoc}
        refreshTrigger={fileTreeRefreshKey}
      />

      {/* Document Panel — right sidebar when AI is working on a doc */}
      {docState && (
        <div
          className={cn(
            "flex flex-col bg-[var(--bg-primary)] shrink-0 transition-[width] duration-150 max-md:!absolute max-md:inset-0 max-md:z-30 max-md:!w-full max-md:!max-w-none",
            docPanelMaximized
              ? "absolute inset-y-0 right-0 z-30 border-l-0 shadow-[-8px_0_24px_rgba(0,0,0,0.35)]"
              : "relative border-l border-[var(--border)]",
          )}
          style={
            docPanelMaximized
              ? { width: `calc(100% - ${SESSION_LIST_W}px)` }
              : { width: docPanelWidth, maxWidth: `calc(100% - ${SESSION_LIST_W}px - ${CHAT_MIN_W}px)` }
          }
        >
          {/* Drag handle for resizing — only in sidebar mode */}
          {!docPanelMaximized && (
            <div
              className="absolute left-0 inset-y-0 w-3 z-10 cursor-col-resize select-none
                         hover:w-4 transition-all group"
              onMouseDown={handleDocPanelResizeStart}
            >
              {/* Visible drag rail */}
              <div className="absolute inset-y-0 left-0 w-[3px]
                              bg-[var(--border-strong)] group-hover:bg-[var(--accent)]
                              group-active:bg-[var(--accent)] transition-colors" />
              {/* Grip dots — appear on hover */}
              <div className="flex flex-col items-center justify-center h-full gap-[3px] pl-[2px]
                              opacity-0 group-hover:opacity-100 transition-opacity">
                <div className="w-[4px] h-[4px] rounded-full bg-[var(--accent)]" />
                <div className="w-[4px] h-[4px] rounded-full bg-[var(--accent)]" />
                <div className="w-[4px] h-[4px] rounded-full bg-[var(--accent)]" />
              </div>
            </div>
          )}
          <DocumentPanel
            collaborationEnabled={collaborationEnabled}
            collaborationBranch={activeBranch}
            sessionId={activeSession?.session_id}
            doc={docState}
            onClose={() => { setDocState(null); setCurrentDocPath(null); }}
            maximized={docPanelMaximized}
            onToggleMaximize={() => setDocPanelMaximized((v) => !v)}
            onDownload={() => {
              // Trigger download via backend
              if (docState?.filePath) {
                const link = document.createElement("a");
                link.href = `/api/documents/download?path=${encodeURIComponent(docState.filePath)}`;
                link.download = docState.fileName;
                link.click();
              }
            }}
            onRefreshPreview={async () => {
              if (!docState?.filePath) return;
              setDocState((prev) => prev ? { ...prev, previewLoading: true } : prev);
              try {
                const preview = await documentsApi.getPreview(
                  docState.filePath,
                  docState.workspace || activeSession?.workspace || "",
                );
                setDocState((prev) => prev ? {
                  ...prev,
                  previewLoading: false,
                  previewHtml: preview.html,
        version: preview.version,
                  previewError: null,
                } : prev);
              } catch (e: any) {
                setDocState((prev) => prev ? {
                  ...prev,
                  previewLoading: false,
                  previewError: e?.message || "刷新预览失败",
                } : prev);
              }
            }}
          />
        </div>
      )}
        </>
      )}

      <AgentRunBoard
        selected={viewingSubAgent}
        tasks={agentRunBoardRuns}
        sessionId={activeSession?.session_id}
        activeBranch={activeBranch}
        onTaskClick={(t) => setViewingSubAgent(id => id === t.subId ? null : t.subId)}
      />

      {/* No provider onboarding modal (dismissible so users can still open Settings or ACP Agents) */}
      {visible && !providersLoading && providers.length === 0 && !showProviders && !noProviderDismissed && (
        <Modal
          open={true}
          onOpenChange={(open) => { if (!open) setNoProviderDismissed(true); }}
          title={t("chatPage.welcome")}
          description={t("provider.addProvider")}
          size="sm"
          footer={
            <div className="flex items-center gap-2">
              <Button variant="ghost" onClick={() => setNoProviderDismissed(true)}>
                {t("common.later", "Later")}
              </Button>
              <Button variant="brand" onClick={() => setShowProviders(true)}>
                {t("provider.addProvider")}
              </Button>
            </div>
          }
        >
          <div className="text-center py-2">
            <div className="w-11 h-11 rounded-2xl mx-auto mb-3 flex items-center justify-center bg-[var(--bg-tertiary)] border border-[var(--border)] text-[var(--brand)]">
              <KeyRound size={20} />
            </div>
            <p className="text-sm text-[var(--text-secondary)] leading-relaxed">
              {t("provider.addProviderDesc", "Add at least one LLM provider to start chatting, or configure an external agent in Agents.")}
            </p>
          </div>
        </Modal>
      )}

      <Suspense fallback={<Loader2 role="status" className="fixed inset-0 m-auto animate-spin" />}>
        {showProviders && (
          <ProviderPanel
            providers={providers}
            catalog={catalog}
            onClose={() => setShowProviders(false)}
            onRefresh={() => {
              refreshProviders();
            }}
          />
        )}

        {showMcpServers && (
          <McpServerPanel
            servers={mcpServers}
            status={mcpStatus}
            onClose={() => setShowMcpServers(false)}
            onRefresh={() => {
              mcpServersApi.listMcpServers().then(setMcpServers);
              mcpServersApi.getMcpStatus().then(setMcpStatus);
            }}
          />
        )}

        {showScheduledTasks && (
          <ScheduledTaskPanel
            onClose={() => setShowScheduledTasks(false)}
            onSwitchSession={handleExternalOpenSession}
          />
        )}

        {showTasks && (
          <TaskPanel
            onClose={() => setShowTasks(false)}
            onSwitchSession={handleExternalOpenSession}
          />
        )}

        {showEmail && (
          <EmailPanel
            onClose={() => setShowEmail(false)}
          />
        )}

        {showSkills && <SkillsPanel onClose={() => setShowSkills(false)} />}
      </Suspense>

      {activeSession && <GoalComposer open={goalComposerOpen} goal={goal} onOpenChange={setGoalComposerOpen} onSubmit={saveGoal} />}
      {activeSession && <GoalTimeline open={goalTimelineOpen} sessionId={activeSession.session_id} goal={goal} onOpenChange={setGoalTimelineOpen} />}

      {showDelegate && activeSession && (
        <DelegateModal
          onClose={() => setShowDelegate(false)}
          onDelegate={handleDelegateFromModal}
        />
      )}

      {showResultCompare && agentRunBoardRuns.length > 0 && (
        <ResultCompare
          tasks={agentRunBoardRuns}
          onClose={() => setShowResultCompare(false)}
          onExport={handleExportReport}
        />
      )}

      {showCompression && (
        <Modal
          open={true}
          onOpenChange={(open) => !open && !compressing && setShowCompression(false)}
          title={t("compression.title")}
          description={t("compression.description")}
          size="sm"
          footer={
            <>
              <Button variant="ghost" onClick={() => setShowCompression(false)} disabled={compressing}>{t("common.cancel")}</Button>
              <Button variant="brand" onClick={runCompression} loading={compressing} disabled={!compressionModel || !compressionProvider}>
                {t("compression.start")}
              </Button>
            </>
          }
        >
          <div className="space-y-4">
            <label className="block text-xs text-[var(--text-secondary)]">
              {t("compression.model")}
              <select
                value={`${compressionProvider}::${compressionModel}`}
                onChange={(event) => {
                  const [provider, model] = event.target.value.split("::");
                  setCompressionProvider(provider);
                  setCompressionModel(model);
                }}
                className="mt-1.5 w-full h-9 rounded-lg border border-[var(--border)] bg-[var(--bg-tertiary)] px-2 text-sm text-[var(--text-primary)]"
              >
                <option value="">{t("compression.selectModel")}</option>
                {providerModels.flatMap((item) => item.models.map((model) => (
                  <option key={`${item.provider.name}-${model.id}`} value={`${item.provider.name}::${model.id}`}>
                    {item.provider.display_name || item.provider.name} / {model.id}
                  </option>
                )))}
              </select>
            </label>
            <p className="text-xs leading-relaxed text-[var(--text-tertiary)]">{t("compression.hint")}</p>
            {compressionError && <p className="text-xs text-[var(--danger)]">{compressionError}</p>}
          </div>
        </Modal>
      )}

      {localeMismatch && (
        <Modal
          open={true}
          onOpenChange={(o) => !o && setLocaleMismatch(null)}
          title={t("localeMismatch.title")}
          description={t("localeMismatch.desc")}
          size="sm"
          footer={
            <div className="flex gap-2">
              <Button
                variant="brand"
                onClick={async () => {
                  await handleSendWithLocale();
                }}
              >
                {t("localeMismatch.rebuild")}
              </Button>
              <Button
                variant="ghost"
                onClick={async () => {
                  const { pendingText, pendingImages: imgs, pendingFiles: files, pendingReferences: refs } = localeMismatch;
                  setLocaleMismatch(null);
                  if (activeSession) consumeDraft(activeSession.session_id, pendingText, imgs, files, refs);
                  await doSend(pendingText, imgs, files, refs);
                }}
              >
                {t("localeMismatch.keep")}
              </Button>
              <Button variant="ghost" onClick={() => setLocaleMismatch(null)}>
                {t("common.cancel")}
              </Button>
            </div>
          }
        >
          <div className="text-sm text-[var(--text-secondary)] space-y-2">
            <p>{t("localeMismatch.current", { locale: i18n.language })}</p>
            <p>{t("localeMismatch.stored", { locale: activeSession?.prompt_locale || "en" })}</p>
          </div>
        </Modal>
      )}
    </div>
    </OpenWorkspaceFileContext.Provider>
  );
}
