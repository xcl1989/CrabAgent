import { useState, useEffect, useCallback, useRef } from "react";
import { useTranslation } from "react-i18next";
import { voiceRun } from "../lib/voiceRun";
import VoiceButton from "../components/VoiceButton";
import ChatInput from "../components/ChatInput";
import {
  Bot,
  PanelRightOpen,
  PanelRightClose,
  Sparkles,
  MessageSquare,
  Code,
  Compass,
  X,
  Menu,
  Loader2,
  ChevronDown,
  Check,
  LayoutPanelLeft,
  LayoutPanelTop,
  FileText,
  Archive,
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
import {
  AgentProfile as AgentProfileType,
  AcpModelCatalogue,
  getAcpModelCatalogue,
  listAgentProfiles,
} from "../api/agents";
import SessionList from "../components/SessionList";
import ChatPanel from "../components/ChatPanel";
import ProviderPanel from "../components/ProviderPanel";
import McpServerPanel from "../components/McpServerPanel";
import McpStatusBar from "../components/McpStatusBar";
import BranchSelector from "../components/BranchSelector";
import FileBrowser from "../components/FileBrowser";
import TodoWidget from "../components/TodoWidget";
import NotificationBell from "../components/NotificationBell";
import FloatingMenu from "../components/ui/FloatingMenu";
import { ScheduledTaskPanel } from "../components/ScheduledTaskPanel";
import TaskPanel from "../components/TaskPanel";
import EmailPanel from "../components/EmailPanel";
import SkillsPanel from "../components/SkillsPanel";
import { AgentRunBoard } from "../components/AgentRunBoard";
import { SessionStatsBar } from "../components/SessionStatsBar";
import { DelegateModal } from "../components/DelegateModal";
import { ResultCompare } from "../components/ResultCompare";
import WorkspaceSwitcher from "../components/WorkspaceSwitcher";
import ModelSelector from "../components/ModelSelector";
import AcpModelPicker from "../components/AcpModelPicker";
import { resolveAcpModel } from "../lib/acpModel";
import { Modal, Button, toast } from "../components/ui";
import { useChatState } from "../hooks/useChatState";
import { useAgentRunBoard } from "../hooks/useAgentRunBoard";
import { useModelSelector } from "../hooks/useModelSelector";
import { cn } from "../lib/cn";
import { sendWithLocale } from "../lib/localeSend";
import { reasoningOptions, effectiveEffort } from "../lib/reasoningEffort";
import { dbMessagesToChat } from "../lib/messageTransforms";
import { DocumentPanel, DocState } from "../components/DocumentPanel";
import { DocOpEvent } from "../components/DocumentTimeline";
import { CodePanel } from "../components/CodePanel";
import { PrototypePanel } from "../components/PrototypePanel";
import { MeetingPanel } from "../components/MeetingPanel";
import { MarkdownPanel } from "../components/MarkdownPanel";
import BrowserPanel from "../components/BrowserPanel";
import { SSEEvent } from "../api/events";
import * as documentsApi from "../api/documents";

interface Props {
}

type WorkspaceType = "document" | "code" | "prototype" | "meeting" | "markdown" | "browser";

const CODE_EXTS = new Set([
  "py", "ts", "tsx", "js", "jsx", "json", "go", "rs", "java",
  "c", "cpp", "h", "css", "scss", "vue", "svelte", "sh", "bash",
  "yaml", "yml", "toml", "sql", "txt", "xml",
]);

function detectWorkspaceType(name: string): WorkspaceType {
  const ext = name.split(".").pop()?.toLowerCase() || "";
  if (ext === "html") return "prototype";
  if (ext === "md") return "markdown";
  if (CODE_EXTS.has(ext)) return "code";
  return "document";
}

const STARTER_PROMPTS = [
  { icon: <Code size={14} />, labelKey: "chat.debugLabel", promptKey: "chat.debugPrompt" },
  { icon: <Compass size={14} />, labelKey: "chat.explainLabel", promptKey: "chat.explainPrompt" },
  { icon: <Sparkles size={14} />, labelKey: "chat.brainstormLabel", promptKey: "chat.brainstormPrompt" },
  { icon: <MessageSquare size={14} />, labelKey: "chat.writeDocLabel", promptKey: "chat.writeDocPrompt" },
];

export default function ChatPage({ onActiveSessionChange, onCollaborationChange, onActiveBranchChange, enterBrowserSignal, onVerifyAntigravity }: { onActiveSessionChange?: (sessionId: string | null) => void; onCollaborationChange?: (enabled: boolean) => void; onActiveBranchChange?: (branch: string) => void; enterBrowserSignal?: number; onVerifyAntigravity?: () => void }) {
  const { t, i18n } = useTranslation();
  const [workspace, setWorkspace] = useState<string>("");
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
  const setModelOpen = useCallback((open: boolean) => {
    setOpenMenu((current) => open ? "model" : current === "model" ? null : current);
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

  const feedback = useRef<ReturnType<typeof voiceRun> | null>(null);
  const wrappedOnEvent = useCallback((event: SSEEvent) => {
    feedback.current?.event(event);
    if (event.type === "agent_end" && !event.data.replay) feedback.current = null;
    if (
      event.type === "iteration_end" ||
      event.type === "sub_agent_end" ||
      event.type === "agent_end"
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
    loadingMessages,
    connected,
    activeBranch,
    replaying,
    replayProgress,
    todoRefreshKey,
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

  useEffect(() => {
    const detach = () => { feedback.current?.detach(); feedback.current = null; };
    const off = window.electronAPI?.onVoiceState?.(({event, interrupt, text}) => {
      const run = feedback.current;
      if (event === "off") detach();
      else if (run && interrupt === run.id) void run.interrupt(event, text);
    });
    return () => { off?.(); detach(); };
  }, [activeSession?.session_id, activeBranch]);
  useEffect(() => {
    if (!connected) feedback.current?.event({ type: "lost", data: {} });
  }, [connected]);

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
      setGoal(result.goal);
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
      setGoalSaving(false);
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
      setGoal(goal);
    } finally {
      setGoalSaving(false);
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
  const [showDelegate, setShowDelegate] = useState(false);
  const [showResultCompare, setShowResultCompare] = useState(false);
  const [showFiles, setShowFiles] = useState(false);
  const [showWorkFiles, setShowWorkFiles] = useState(false);
  const [pendingImages, setPendingImages] = useState<string[]>([]);
  const [pendingFiles, setPendingFiles] = useState<{ name: string; path: string; size: number }[]>([]);
  const [draftText, setDraftText] = useState("");
  const draftsBySessionRef = useRef<
    Map<string, { text: string; images: string[]; files: { name: string; path: string; size: number }[] }>
  >(new Map());
  const prevDraftSessionRef = useRef<string | null>(null);
  const draftStateRef = useRef({ text: draftText, images: pendingImages, files: pendingFiles });
  draftStateRef.current = { text: draftText, images: pendingImages, files: pendingFiles };

  // Save/restore composer draft & attachments per session so switching sessions
  // never leaks drafts across conversations and toggling Chat↔Work never loses them.
  useEffect(() => {
    const nextSid = activeSession?.session_id ?? null;
    const prevSid = prevDraftSessionRef.current;
    if (prevSid === nextSid) return;
    if (prevSid) {
      const cur = draftStateRef.current;
      if (cur.text || cur.images.length > 0 || cur.files.length > 0) {
        draftsBySessionRef.current.set(prevSid, {
          text: cur.text,
          images: [...cur.images],
          files: [...cur.files],
        });
      } else {
        draftsBySessionRef.current.delete(prevSid);
      }
    }
    prevDraftSessionRef.current = nextSid;
    const restored = nextSid ? draftsBySessionRef.current.get(nextSid) : undefined;
    setDraftText(restored?.text ?? "");
    setPendingImages(restored?.images ?? []);
    setPendingFiles(restored?.files ?? []);
  }, [activeSession?.session_id]);
  // 工作模式侧栏与主聊天区各渲染一份 Agent/Effort 工具栏，分别持有锚点 ref；
  // FloatingMenu 经 portal 渲染到 body，portal 菜单 ref 用于外点关闭判断。
  const sidebarAgentRef = useRef<HTMLDivElement>(null);
  const mainAgentRef = useRef<HTMLDivElement>(null);
  const sidebarEffortRef = useRef<HTMLDivElement>(null);
  const mainEffortRef = useRef<HTMLDivElement>(null);
  const agentMenuRef = useRef<HTMLDivElement>(null);
  const effortMenuRef = useRef<HTMLDivElement>(null);
  const localeSendInProgress = useRef(false);
  const [localeMismatch, setLocaleMismatch] = useState<{ pendingText: string; pendingImages: string[]; pendingFiles: { name: string; path: string; size: number }[] } | null>(null);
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

  // Global keyboard shortcuts: / focus input, Cmd+K new session
  useEffect(() => {
    const handler = (e: KeyboardEvent) => {
      const target = e.target as HTMLElement;
      const isTyping =
        target.tagName === "INPUT" ||
        target.tagName === "TEXTAREA" ||
        target.isContentEditable;
      if (e.key === "/" && !isTyping) {
        e.preventDefault();
        document.querySelector<HTMLTextAreaElement>('[data-chat-input="true"]')?.focus();
      }
      if ((e.metaKey || e.ctrlKey) && e.key === "k" && !isTyping) {
        e.preventDefault();
        onNewSession();
      }
    };
    window.addEventListener("keydown", handler);
    return () => window.removeEventListener("keydown", handler);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [selectedModel, models]);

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
      if (e.key === "Escape") {
        setOpenMenu(null);
      }
    };
    window.addEventListener("keydown", handler);
    return () => window.removeEventListener("keydown", handler);
  }, []);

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
    const reader = new FileReader();
    reader.onload = (e) => {
      const dataUrl = e.target?.result as string;
      if (!dataUrl) return;
      let exceeded = false;
      setPendingImages((prev) => {
        if (prev.length >= 5) {
          exceeded = true;
          return prev;
        }
        return [...prev, dataUrl];
      });
      if (exceeded) {
        toast.warning(t("chat.tooManyImages", "Up to 5 images per message"));
      }
    };
    reader.readAsDataURL(file);
  };

  const processDocFile = async (file: File) => {
    const ext = "." + file.name.split(".").pop()?.toLowerCase();
    if (!_OFFICE_EXTS.includes(ext) && !_TEXT_EXTS.includes(ext)) {
      toast.warning(t("chat.unsupportedFileType", { name: file.name, defaultValue: `Unsupported file type: ${file.name}` }));
      return;
    }

    try {
      const { uploadFile } = await import("../api/files");
      const result = await uploadFile(file);
      setPendingFiles((prev) => [
        ...prev,
        { name: file.name, path: result.path, size: result.size },
      ]);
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

  const handleDrop = (e: React.DragEvent) => {
    e.preventDefault();
    const files = e.dataTransfer?.files;
    if (files) Array.from(files).forEach(processFile);
  };

  const handleDragOver = (e: React.DragEvent) => {
    e.preventDefault();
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

  const doSend = async (rawText: string, images: string[], files: { name: string; path: string; size: number }[] = [], voiceTarget?: sessionsApi.VoiceTarget, clipId?: string) => {
    if (!activeSession) return;
    const notify = window.electronAPI?.voiceFeedback;
    const hud = clipId && voiceTarget && notify ? voiceRun(clipId, rawText, notify,
      (action, text) => sessionsApi.voiceControl(activeSession.session_id, clipId, action, text)) : null;
    if (!sending || hud) feedback.current = hud;
    const wasSending = sending;
    let text = rawText;

    // Append file references to the prompt text
    if (files.length > 0) {
      const fileList = files.map((f) => `- ${f.path} (${f.name}, ${(f.size / 1024).toFixed(0)}KB)`).join("\n");
      text = text + (text ? "\n\n" : "") + `📎 附件：\n${fileList}\n\n请先读取附件内容，然后根据我的请求处理。`;
    }

    const localId = `u-${Date.now()}`;
    setMessages((prev) => [
      ...prev,
      {
        id: localId,
        role: "user",
        content: text,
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
        text || "Please analyze this image",
        promptModel,
        images.length > 0 ? images : undefined,
        selectedAgent,
        activeEffort,
        promptProvider,
        currentDocPath || undefined,
        mode === "work" ? workspaceType : undefined,
        mode === "work" && workspaceType !== "browser",
        voiceTarget,
        hud?.id,
      );
      hud?.ready();
      // Adopt persisted user_message_id so post-run DB sync & abort reload keep
      // the same React key and never duplicate the user bubble.
      if (result?.user_message_id) {
        const dbId = `db-${result.user_message_id}`;
        setMessages((prev) => prev.map((m) => (m.id === localId ? { ...m, id: dbId } : m)));
      }
    } catch (error) {
      hud?.event({ type: "send_failed", data: {} });
      if (!wasSending) setSending(false);
      // Roll back the failed optimistic bubble and restore composer draft/attachments
      setMessages((prev) => prev.filter((m) => m.id !== localId));
      setDraftText((cur) => cur || rawText);
      if (images.length > 0) setPendingImages((cur) => (cur.length > 0 ? cur : images));
      if (files.length > 0) setPendingFiles((cur) => (cur.length > 0 ? cur : files));
      toast.error(error instanceof Error ? error.message : "Message could not be sent");
    }
  };

  const handleSend = async (text: string) => {
    if ((!text.trim() && pendingImages.length === 0 && pendingFiles.length === 0) || !activeSession)
      return;

    const goalCommand = text.trim().match(/^\/goal(?:\s+([\s\S]+))?$/);
    if (goalCommand) {
      setDraftText("");
      if (goalCommand[1]) {
        await saveGoal({
          objective: goalCommand[1].trim(),
          success_criteria: [],
          constraints: [],
          auto_continue: false,
        });
      } else {
        setGoalComposerOpen(true);
      }
      return;
    }

    // Check locale mismatch (keep draft & attachments intact until user confirms)
    const currentLocale = i18n.language;
    if (activeSession.prompt_locale && activeSession.prompt_locale !== currentLocale) {
      setLocaleMismatch({ pendingText: text, pendingImages: [...pendingImages], pendingFiles: [...pendingFiles] });
      return;
    }

    const images = [...pendingImages];
    const files = [...pendingFiles];
    setDraftText("");
    setPendingImages([]);
    setPendingFiles([]);
    draftsBySessionRef.current.delete(activeSession.session_id);
    doSend(text, images, files);
  };

  const handleRetryLast = useCallback(() => {
    if (!activeSession || sending) return;
    for (let i = messages.length - 1; i >= 0; i -= 1) {
      if (messages[i].role === "user" && messages[i].content) {
        void doSend(messages[i].content, messages[i].images ?? [], []);
        return;
      }
    }
  }, [activeSession, sending, messages]);

  const handleEditMessage = useCallback((content: string) => {
    setDraftText(content);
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
        ({ pendingText, pendingImages, pendingFiles }) => doSend(pendingText, pendingImages, pendingFiles),
        () => {
          setActiveSession({ ...activeSession, prompt_locale: locale });
          setDraftText("");
          setPendingImages([]);
          setPendingFiles([]);
          draftsBySessionRef.current.delete(activeSession.session_id);
          setLocaleMismatch(null);
        });
    } catch (e) {
      console.error("Failed to synchronize locale or reset system prompt:", e);
      toast.error(t("localeMismatch.resetFailed"));
    } finally {
      localeSendInProgress.current = false;
    }
  };

  const handleToolConfirm = useCallback(async (confirmId: string, approved: boolean) => {
    const sid = activeSession?.session_id;
    if (!sid) return;
    setMessages((prev) =>
      prev.map((m) =>
        m.confirm_id === confirmId ? { ...m, confirmed: approved } : m,
      ),
    );
    try {
      await sessionsApi.confirmTool(sid, confirmId, approved);
    } catch (err) {
      setMessages((prev) =>
        prev.map((m) =>
          m.confirm_id === confirmId ? { ...m, confirmed: undefined } : m,
        ),
      );
      toast.error(err instanceof Error ? err.message : t("chat.confirmFailed", "Confirmation failed or expired"));
    }
  }, [activeSession?.session_id, setMessages, t]);

  const handleUserInput = useCallback(async (inputId: string, answer: string) => {
    const sid = activeSession?.session_id;
    if (!sid) return;
    setMessages((prev) =>
      prev.map((m) =>
        m.confirm_id === inputId ? { ...m, confirmed: true, input_answer: answer } : m,
      ),
    );
    try {
      await sessionsApi.submitInput(sid, inputId, answer);
    } catch (err) {
      setMessages((prev) =>
        prev.map((m) =>
          m.confirm_id === inputId ? { ...m, confirmed: undefined, input_answer: undefined } : m,
        ),
      );
      toast.error(err instanceof Error ? err.message : t("chat.inputFailed", "Failed to submit answer"));
    }
  }, [activeSession?.session_id, setMessages, t]);

  const handleSubAgentModalClose = useCallback(() => setViewingSubAgent(null), []);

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
        if (result?.user_message_id) {
          const dbId = `db-${result.user_message_id}`;
          setMessages((prev) => prev.map((m) => (m.id === localId ? { ...m, id: dbId } : m)));
        }
      } catch (err) {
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
      await sessionsApi.compressSession(activeSession.session_id, compressionModel, compressionProvider);
      const refreshed = await sessionsApi.getMessages(activeSession.session_id);
      setMessages(dbMessagesToChat(refreshed));
      setShowCompression(false);
    } catch (err) {
      setCompressionError(err instanceof Error ? err.message : t("compression.failed"));
    } finally {
      setCompressing(false);
    }
  };

  return (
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
                  <ChatPanel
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
                    loadingMessages={loadingMessages}
                    externalSubAgentId={viewingSubAgent}
                    onSubAgentModalClose={handleSubAgentModalClose}
                    getSubAgentContent={getSubAgentContent}
                  />
                  <McpStatusBar status={mcpStatus} />

                  <div
                    className="shrink-0 px-2 pt-1"
                    style={{ paddingBottom: "max(0.5rem, env(safe-area-inset-bottom))" }}
                    onDrop={handleDrop}
                    onDragOver={handleDragOver}
                  >
                    <SessionStatsBar
                      sessionId={activeSession?.session_id ?? null}
                      refreshKey={(sending ? 1 : 0) + statsTick}
                    />

                    {/* Agent + Model selectors */}
                    <div className="mb-1 flex items-center gap-2 flex-wrap">
                      {agentProfiles.length > 0 && (
                        <div ref={sidebarAgentRef} className="flex items-center gap-1.5 relative">
                          <span className="text-[11px] text-[var(--text-tertiary)]">
                            Agent
                          </span>
                          <button
                            aria-expanded={agentOpen}
                            onClick={() => setOpenMenu((v) => v === "agent" ? null : "agent")}
                            className="flex items-center gap-1.5 text-xs h-7 pl-2.5 pr-1.5 rounded-md bg-[var(--bg-tertiary)] border border-[var(--border)] text-[var(--text-primary)] focus:outline-none focus:border-[var(--brand)] focus:ring-2 focus:ring-[var(--brand)]/30 transition-colors"
                          >
                            <span className="truncate max-w-[80px]">
                              {selectedAgent === "default"
                                ? "🦀 default"
                                : (() => {
                                    const p = agentProfiles.find((a) => a.name === selectedAgent);
                                    return `${p?.icon || "🤖"} ${p?.display_name || selectedAgent}`;
                                  })()}
                            </span>
                            <ChevronDown size={13} className={cn("text-[var(--text-tertiary)] transition-transform shrink-0", agentOpen && "rotate-180")} />
                          </button>
                          {agentOpen && (
                            <FloatingMenu
                              open={agentOpen}
                              anchorRef={sidebarAgentRef}
                              menuRef={agentMenuRef}
                              placement="top-end"
                              gap={6}
                              className="min-w-[160px] rounded-lg border border-[var(--border)] bg-[var(--bg-secondary)] shadow-[var(--shadow-lg)] py-1.5"
                            >
                              {[{ name: "default", icon: "🦀", display_name: "default" as const }, ...agentProfiles].map((a) => {
                                const isSelected = a.name === selectedAgent;
                                return (
                                  <button
                                    key={a.name}
                                    onClick={async () => {
                                      setSelectedAgent(a.name);
                                      setOpenMenu(null);
                                      if (activeSession) {
                                        try { await sessionsApi.switchAgent(activeSession.session_id, a.name); } catch {}
                                      }
                                    }}
                                    className={cn(
                                      "w-full flex items-center gap-2 px-3 py-1.5 text-xs text-left transition-colors",
                                      isSelected ? "bg-[var(--brand-bg)] text-[var(--brand)]" : "text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)]",
                                    )}
                                  >
                                    <span>{a.icon || "🤖"}</span>
                                    <span className="flex-1 truncate">{a.display_name}</span>
                                    {isSelected && <Check size={13} className="shrink-0 text-[var(--brand)]" />}
                                  </button>
                                );
                              })}
                            </FloatingMenu>
                          )}
                        </div>
                      )}
                      {isAcp ? (
                        <AcpModelPicker catalogue={acpCatalogue} value={acpModel} open={openMenu === "model"} onOpenChange={setModelOpen} onChange={handleAcpModelChange} label={t("chatPage.model")} onVerifyAccount={selectedAgent === "antigravity" ? onVerifyAntigravity : undefined} />
                      ) : modelsLoading ? (
                        <div className="flex items-center gap-1.5">
                          <Loader2 size={12} className="animate-spin text-[var(--text-tertiary)]" />
                          <span className="text-[11px] text-[var(--text-tertiary)]">Loading…</span>
                        </div>
                      ) : providerModels.length > 0 ? (
                        <div className="flex items-center gap-1.5">
                          <span className="text-[11px] text-[var(--text-tertiary)]">
                            {t("chatPage.model")}
                          </span>
                          <ModelSelector
                            providerModels={providerModels}
                            selectedModel={selectedModel}
                            selectedProvider={selectedProvider}
                            onChange={handleModelChange}
                            open={openMenu === "model"}
                            onOpenChange={setModelOpen}
                            disabled={modelsLoading}
                          />
                        </div>
                      ) : (
                        <div className="flex items-center gap-1.5">
                          <span className="text-[11px] text-[var(--text-tertiary)]">
                            {t("chatPage.model")}
                          </span>
                          <input
                            type="text"
                            value={selectedModel}
                            onChange={(e) => handleModelInput(e.target.value)}
                            placeholder={t("chatPage.modelPlaceholder")}
                            className="text-xs h-7 px-2 rounded-md bg-[var(--bg-tertiary)] border border-[var(--border)] text-[var(--text-primary)] font-mono focus:outline-none focus:border-[var(--brand)] focus:ring-2 focus:ring-[var(--brand)]/30 w-24 placeholder:text-[var(--text-tertiary)]"
                          />
                          {modelsError && (
                            <span
                              className="text-[10px] text-[var(--danger)] cursor-pointer"
                              title={modelsError}
                              onClick={() => window.location.reload()}
                            >
                              {t("chatPage.retry")}
                            </span>
                          )}
                        </div>
                      )}
                      <div ref={sidebarEffortRef} className="flex items-center gap-1.5 relative">
                        <span className="text-[11px] text-[var(--text-tertiary)]">
                          {t("chatPage.effort")}
                        </span>
                        <button
                          disabled={!effortOptions.length}
                          aria-expanded={effortOpen}
                          onClick={() => setOpenMenu((v) => v === "effort" ? null : "effort")}
                          className="flex items-center gap-1.5 text-xs h-7 pl-2.5 pr-1.5 rounded-md bg-[var(--bg-tertiary)] border border-[var(--border)] text-[var(--text-primary)] font-mono focus:outline-none focus:border-[var(--brand)] focus:ring-2 focus:ring-[var(--brand)]/30 transition-colors"
                        >
                          <span>{activeEffort ? t(`chatPage.reasoning${activeEffort.charAt(0).toUpperCase() + activeEffort.slice(1)}`, { defaultValue: activeEffort }) : t("chatPage.reasoningUnavailable")}</span>
                          <ChevronDown size={13} className={cn("text-[var(--text-tertiary)] transition-transform shrink-0", effortOpen && "rotate-180")} />
                        </button>
                        {effortOpen && (
                          <FloatingMenu
                            open={effortOpen}
                            anchorRef={sidebarEffortRef}
                            menuRef={effortMenuRef}
                            placement="top-end"
                            gap={6}
                            className="min-w-[120px] rounded-lg border border-[var(--border)] bg-[var(--bg-secondary)] shadow-[var(--shadow-lg)] py-1.5"
                          >
                            {effortOptions.map((effort) => {
                              const label = t(`chatPage.reasoning${effort.charAt(0).toUpperCase() + effort.slice(1)}`, { defaultValue: effort });
                              const isSelected = effort === activeEffort;
                              return (
                                <button
                                  key={effort}
                                  onClick={() => {
                                    handleEffortChange(effort);
                                    setOpenMenu(null);
                                  }}
                                  className={cn(
                                    "w-full flex items-center gap-2 px-3 py-1.5 text-xs text-left transition-colors",
                                    isSelected ? "bg-[var(--brand-bg)] text-[var(--brand)]" : "text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)]",
                                  )}
                                >
                                  <span className="flex-1">{label}</span>
                                  {isSelected && <Check size={13} className="shrink-0 text-[var(--brand)]" />}
                                </button>
                              );
                            })}
                          </FloatingMenu>
                        )}
                      </div>
                    </div>

                    {/* Pending images */}
                    {pendingImages.length > 0 && (
                      <div className="flex gap-2 mb-2 flex-wrap">
                        {pendingImages.map((img, i) => (
                          <div key={i} className="relative inline-block">
                            <img
                              src={img}
                              className="h-16 w-16 object-cover rounded-lg border border-[var(--border)]"
                              alt=""
                            />
                            <button
                              onClick={() =>
                                setPendingImages((prev) =>
                                  prev.filter((_, idx) => idx !== i),
                                )
                              }
                              className="absolute -top-1.5 -right-1.5 w-5 h-5 rounded-full flex items-center justify-center bg-[var(--danger)] text-white hover:bg-[var(--danger-hover)] transition-colors"
                              aria-label={t("chatPage.removeImage")}
                            >
                              <X size={11} />
                            </button>
                          </div>
                        ))}
                      </div>
                    )}

                    {/* Pending files (documents, text, etc.) */}
                    {pendingFiles.length > 0 && (
                      <div className="flex gap-2 mb-2 flex-wrap">
                        {pendingFiles.map((f, i) => (
                          <div key={i} className="relative flex items-center gap-1.5 px-2.5 py-1.5 rounded-lg border border-[var(--border)] bg-[var(--bg-tertiary)] max-w-[200px]">
                            <FileText size={14} className="shrink-0 text-[var(--accent)]" />
                            <div className="min-w-0">
                              <div className="text-xs text-[var(--text-primary)] truncate">{f.name}</div>
                              <div className="text-[10px] text-[var(--text-tertiary)]">{(f.size / 1024).toFixed(0)}KB</div>
                            </div>
                            <button
                              onClick={() =>
                                setPendingFiles((prev) =>
                                  prev.filter((_, idx) => idx !== i),
                                )
                              }
                              className="absolute -top-1.5 -right-1.5 w-5 h-5 rounded-full flex items-center justify-center bg-[var(--danger)] text-white hover:bg-[var(--danger-hover)] transition-colors"
                              aria-label="Remove file"
                            >
                              <X size={11} />
                            </button>
                          </div>
                        ))}
                      </div>
                    )}

                    {/* Input row */}
                    <div className="flex flex-wrap gap-1.5 items-end sm:flex-nowrap">
                      <VoiceButton
                        key={JSON.stringify([activeSession?.session_id, activeBranch, selectedAgent, promptModel, promptProvider, activeEffort, mode, workspaceType, currentDocPath])}
                        blocked={!activeSession || sending || replaying || !!localeMismatch || !!(activeSession.prompt_locale && activeSession.prompt_locale !== i18n.language)}
                        send={(text, id, target) => void doSend(text, [], [], target, id)}
                      />
                      <ChatInput
                        sending={sending}
                        replaying={replaying}
                        onSend={handleSend}
                        onAbort={handleAbort}
                        onFileUpload={handleFileUpload}
                        onFilePaste={handleFilePaste}
                        onDelegateOpen={() => setShowDelegate(true)}
                        showDelegate={true}
                        onGoalOpen={() => setGoalComposerOpen(true)}
                        hasGoal={!!goal}
                        hasAttachments={pendingImages.length > 0 || pendingFiles.length > 0}
                        value={draftText}
                        onValueChange={setDraftText}
                      />
                    </div>
                  </div>
                </>
              ) : (
                <div className="flex-1 flex items-center justify-center px-4">
                  <div className="text-center">
                    <div className="w-12 h-12 rounded-2xl mx-auto mb-3 flex items-center justify-center text-2xl"
                      style={{ background: "linear-gradient(135deg, var(--brand) 0%, var(--brand-active) 100%)" }}
                    >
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
            {/* Work mode toolbar */}
            <div className="flex items-center gap-2 px-3 h-11 overflow-x-auto overscroll-x-contain border-b border-[var(--border)] bg-[var(--bg-secondary)] shrink-0">
              <button
                onClick={() => setMode("chat")}
                className="flex items-center gap-1 px-2 py-1 rounded text-[11px] text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)] transition-colors"
              >
                <MessageSquare size={13} />
                {t("document.chatMode")}
              </button>
              <button
                onClick={onNewSession}
                className="flex items-center gap-1 px-2 py-1 rounded text-[11px] text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)] transition-colors"
              >
                <Sparkles size={13} />
                {t("chat.startNewConversation")}
              </button>
              <button
                onClick={handleStartMeeting}
                className="flex items-center gap-1 px-2 py-1 rounded text-[11px] text-[var(--text-tertiary)] hover:text-[var(--accent)] hover:bg-[var(--accent-bg)] transition-colors"
              >
                📝 {t("chat.startMeeting")}
              </button>
              <button
                onClick={handleEnterBrowserMode}
                className={`flex items-center gap-1 px-2 py-1 rounded text-[11px] transition-colors ${browserMode ? "text-[var(--brand)] bg-[var(--brand-bg)]" : "text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)]"}`}
              >
                🌐 协作浏览器
              </button>
              <div className="flex-1 min-w-0" />
              <WorkspaceSwitcher current={workspace} onChange={setWorkspace} activeMonitors={activeMonitors} />
              <Button
                size="icon"
                variant="ghost"
                onClick={() => setShowWorkFiles((v) => !v)}
                title={showWorkFiles ? t("fileTree.hide") : t("fileTree.show")}
                className={cn(showWorkFiles ? "text-[var(--brand)] bg-[var(--brand-bg)]" : "")}
              >
                {showWorkFiles ? <PanelRightClose size={15} /> : <PanelRightOpen size={15} />}
              </Button>
              {docState && (
                <>
                  <div className="w-px h-4 bg-[var(--border)]" />
                  <span className="text-sm font-medium truncate text-[var(--text-primary)]">
                    {docState.fileName}
                  </span>
                  <div className="flex-1" />
                  <button
                    onClick={() => { setDocState(null); setCurrentDocPath(null); setMeetingActive(false); }}
                    className="p-1 rounded text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)] transition-colors"
                  >
                    <X size={14} />
                  </button>
                </>
              )}
              {meetingActive && (
                <>
                  <div className="w-px h-4 bg-[var(--border)]" />
                  <span className="text-sm font-medium text-[var(--text-primary)]">
                    📝 {t("meeting.titlePlaceholder")}
                  </span>
                  <div className="flex-1" />
                </>
              )}
            </div>

            {/* Workspace content — horizontal: content + file list */}
            <div className="flex-1 min-h-0 flex">
              {/* Content area (left) */}
              <div className="flex-1 min-h-0 overflow-hidden">
                {workspaceType === "browser" ? (
                  <BrowserPanel />
                ) : meetingActive && activeSession ? (
                  <MeetingPanel
                    sessionId={activeSession.session_id}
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
                    absolute={Boolean(activeSession?.workspace || workspace)}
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
                    absolute={Boolean(activeSession?.workspace || workspace)}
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
              </div>

              {/* File list in work mode — right side */}
              <FileBrowser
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
          {/* Toolbar */}
          <div className="flex items-center gap-1 px-2 sm:px-3 h-11 shrink-0 overflow-x-auto overscroll-x-contain border-b border-[var(--border)] bg-[var(--bg-secondary)]">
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
            <ChatPanel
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
              loadingMessages={loadingMessages}
              externalSubAgentId={viewingSubAgent}
              onSubAgentModalClose={handleSubAgentModalClose}
              getSubAgentContent={getSubAgentContent}
            />

            <McpStatusBar status={mcpStatus} />

            <div
              className="shrink-0 px-2 sm:px-4 pt-1 sm:pt-2"
              style={{ paddingBottom: "max(0.5rem, env(safe-area-inset-bottom))" }}
              onDrop={handleDrop}
              onDragOver={handleDragOver}
            >
              <SessionStatsBar
                sessionId={activeSession?.session_id ?? null}
                refreshKey={(sending ? 1 : 0) + statsTick}
              />

              {/* Agent + Model selectors */}
              <div className="mb-1 sm:mb-2 flex items-center gap-2 flex-wrap">
                {agentProfiles.length > 0 && (
                  <div ref={mainAgentRef} className="flex items-center gap-1.5 relative">
                    <span className="text-[11px] text-[var(--text-tertiary)] hidden sm:inline">
                      Agent
                    </span>
                    <button
                      aria-expanded={agentOpen}
                      onClick={() => setOpenMenu((v) => v === "agent" ? null : "agent")}
                      className="flex items-center gap-1.5 text-xs h-7 pl-2.5 pr-1.5 rounded-md bg-[var(--bg-tertiary)] border border-[var(--border)] text-[var(--text-primary)] focus:outline-none focus:border-[var(--brand)] focus:ring-2 focus:ring-[var(--brand)]/30 transition-colors"
                    >
                      <span className="truncate max-w-[100px]">
                        {selectedAgent === "default"
                          ? "🦀 default"
                          : (() => {
                              const p = agentProfiles.find((a) => a.name === selectedAgent);
                              return `${p?.icon || "🤖"} ${p?.display_name || selectedAgent}`;
                            })()}
                      </span>
                      <ChevronDown size={13} className={cn("text-[var(--text-tertiary)] transition-transform shrink-0", agentOpen && "rotate-180")} />
                    </button>
                    {agentOpen && (
                      <FloatingMenu
                        open={agentOpen}
                        anchorRef={mainAgentRef}
                        menuRef={agentMenuRef}
                        placement="top-end"
                        gap={6}
                        className="min-w-[160px] rounded-lg border border-[var(--border)] bg-[var(--bg-secondary)] shadow-[var(--shadow-lg)] py-1.5"
                      >
                        {[{ name: "default", icon: "🦀", display_name: "default" as const }, ...agentProfiles].map((a) => {
                          const isSelected = a.name === selectedAgent;
                          return (
                            <button
                              key={a.name}
                              onClick={async () => {
                                setSelectedAgent(a.name);
                                setOpenMenu(null);
                                if (activeSession) {
                                  try { await sessionsApi.switchAgent(activeSession.session_id, a.name); } catch {}
                                }
                              }}
                              className={cn(
                                "w-full flex items-center gap-2 px-3 py-1.5 text-xs text-left transition-colors",
                                isSelected ? "bg-[var(--brand-bg)] text-[var(--brand)]" : "text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)]",
                              )}
                            >
                              <span>{a.icon || "🤖"}</span>
                              <span className="flex-1 truncate">{a.display_name}</span>
                              {isSelected && <Check size={13} className="shrink-0 text-[var(--brand)]" />}
                            </button>
                          );
                        })}
                      </FloatingMenu>
                    )}
                  </div>
                )}
                {isAcp ? (
                  <AcpModelPicker catalogue={acpCatalogue} value={acpModel} open={openMenu === "model"} onOpenChange={setModelOpen} onChange={handleAcpModelChange} label={t("chatPage.model")} onVerifyAccount={selectedAgent === "antigravity" ? onVerifyAntigravity : undefined} />
                ) : modelsLoading ? (
                  <div className="flex items-center gap-1.5">
                    <Loader2 size={12} className="animate-spin text-[var(--text-tertiary)]" />
                    <span className="text-[11px] text-[var(--text-tertiary)]">Loading models…</span>
                  </div>
                ) : providerModels.length > 0 ? (
                  <div className="flex items-center gap-1.5">
                    <span className="text-[11px] text-[var(--text-tertiary)] hidden sm:inline">
                      {t("chatPage.model")}
                    </span>
                    <ModelSelector
                      providerModels={providerModels}
                      selectedModel={selectedModel}
                      selectedProvider={selectedProvider}
                      onChange={handleModelChange}
                      open={openMenu === "model"}
                      onOpenChange={setModelOpen}
                      disabled={modelsLoading}
                    />
                  </div>
                ) : (
                  <div className="flex items-center gap-1.5">
                    <span className="text-[11px] text-[var(--text-tertiary)] hidden sm:inline">
                      {t("chatPage.model")}
                    </span>
                    <input
                      type="text"
                      value={selectedModel}
                      onChange={(e) => handleModelInput(e.target.value)}
                      placeholder={t("chatPage.modelPlaceholder")}
                      className="text-xs h-7 px-2 rounded-md bg-[var(--bg-tertiary)] border border-[var(--border)] text-[var(--text-primary)] font-mono focus:outline-none focus:border-[var(--brand)] focus:ring-2 focus:ring-[var(--brand)]/30 w-28 sm:w-40 placeholder:text-[var(--text-tertiary)]"
                    />
                    {modelsError && (
                      <span
                        className="text-[10px] text-[var(--danger)] cursor-pointer"
                        title={modelsError}
                        onClick={() => window.location.reload()}
                      >
                        {t("chatPage.retry")}
                      </span>
                    )}
                  </div>
                )}
                <div ref={mainEffortRef} className="flex items-center gap-1.5 relative">
                  <span className="text-[11px] text-[var(--text-tertiary)] hidden sm:inline">
                    {t("chatPage.effort")}
                  </span>
                  <button
                    disabled={!effortOptions.length}
                    aria-expanded={effortOpen}
                    onClick={() => setOpenMenu((v) => v === "effort" ? null : "effort")}
                    className="flex items-center gap-1.5 text-xs h-7 pl-2.5 pr-1.5 rounded-md bg-[var(--bg-tertiary)] border border-[var(--border)] text-[var(--text-primary)] font-mono focus:outline-none focus:border-[var(--brand)] focus:ring-2 focus:ring-[var(--brand)]/30 transition-colors"
                  >
                    <span>{activeEffort ? t(`chatPage.reasoning${activeEffort.charAt(0).toUpperCase() + activeEffort.slice(1)}`, { defaultValue: activeEffort }) : t("chatPage.reasoningUnavailable")}</span>
                    <ChevronDown size={13} className={cn("text-[var(--text-tertiary)] transition-transform shrink-0", effortOpen && "rotate-180")} />
                  </button>
                  {effortOpen && (
                    <FloatingMenu
                      open={effortOpen}
                      anchorRef={mainEffortRef}
                      menuRef={effortMenuRef}
                      placement="top-end"
                      gap={6}
                      className="min-w-[120px] rounded-lg border border-[var(--border)] bg-[var(--bg-secondary)] shadow-[var(--shadow-lg)] py-1.5"
                    >
                      {effortOptions.map((effort) => {
                        const label = t(`chatPage.reasoning${effort.charAt(0).toUpperCase() + effort.slice(1)}`, { defaultValue: effort });
                        const isSelected = effort === activeEffort;
                        return (
                          <button
                            key={effort}
                            onClick={() => {
                              handleEffortChange(effort);
                              setOpenMenu(null);
                            }}
                            className={cn(
                              "w-full flex items-center gap-2 px-3 py-1.5 text-xs text-left transition-colors",
                              isSelected ? "bg-[var(--brand-bg)] text-[var(--brand)]" : "text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)]",
                            )}
                          >
                            <span className="flex-1">{label}</span>
                            {isSelected && <Check size={13} className="shrink-0 text-[var(--brand)]" />}
                          </button>
                        );
                      })}
                    </FloatingMenu>
                  )}
                </div>
              </div>

              {/* Pending images */}
              {pendingImages.length > 0 && (
                <div className="flex gap-2 mb-2 flex-wrap">
                  {pendingImages.map((img, i) => (
                    <div key={i} className="relative inline-block">
                      <img
                        src={img}
                        className="h-16 w-16 object-cover rounded-lg border border-[var(--border)]"
                        alt=""
                      />
                      <button
                        onClick={() =>
                          setPendingImages((prev) =>
                            prev.filter((_, idx) => idx !== i),
                          )
                        }
                        className="absolute -top-1.5 -right-1.5 w-5 h-5 rounded-full flex items-center justify-center bg-[var(--danger)] text-white hover:bg-[var(--danger-hover)] transition-colors"
                        aria-label={t("chatPage.removeImage")}
                      >
                        <X size={11} />
                      </button>
                    </div>
                  ))}
                </div>
              )}

              {/* Pending files (documents, text, etc.) */}
              {pendingFiles.length > 0 && (
                <div className="flex gap-2 mb-2 flex-wrap">
                  {pendingFiles.map((f, i) => (
                    <div key={i} className="relative flex items-center gap-1.5 px-2.5 py-1.5 rounded-lg border border-[var(--border)] bg-[var(--bg-tertiary)] max-w-[200px]">
                      <FileText size={14} className="shrink-0 text-[var(--accent)]" />
                      <div className="min-w-0">
                        <div className="text-xs text-[var(--text-primary)] truncate">{f.name}</div>
                        <div className="text-[10px] text-[var(--text-tertiary)]">{(f.size / 1024).toFixed(0)}KB</div>
                      </div>
                      <button
                        onClick={() =>
                          setPendingFiles((prev) =>
                            prev.filter((_, idx) => idx !== i),
                          )
                        }
                        className="absolute -top-1.5 -right-1.5 w-5 h-5 rounded-full flex items-center justify-center bg-[var(--danger)] text-white hover:bg-[var(--danger-hover)] transition-colors"
                        aria-label="Remove file"
                      >
                        <X size={11} />
                      </button>
                    </div>
                  ))}
                </div>
              )}

              {/* Input row */}
              <div className="flex flex-wrap gap-1.5 items-end sm:flex-nowrap sm:gap-2">
                <VoiceButton
                  key={JSON.stringify([activeSession?.session_id, activeBranch, selectedAgent, promptModel, promptProvider, activeEffort, mode, workspaceType, currentDocPath])}
                  blocked={!activeSession || sending || replaying || !!localeMismatch || !!(activeSession.prompt_locale && activeSession.prompt_locale !== i18n.language)}
                  send={(text, id, target) => void doSend(text, [], [], target, id)}
                />
                <ChatInput
                  sending={sending}
                  replaying={replaying}
                  onSend={handleSend}
                  onAbort={handleAbort}
                  onFileUpload={handleFileUpload}
                  onFilePaste={handleFilePaste}
                  onDelegateOpen={() => setShowDelegate(true)}
                  showDelegate={true}
                  onGoalOpen={() => setGoalComposerOpen(true)}
                  hasGoal={!!goal}
                  hasAttachments={pendingImages.length > 0 || pendingFiles.length > 0}
                  value={draftText}
                  onValueChange={setDraftText}
                />
              </div>
            </div>
          </>
        ) : (
          /* Empty state */
          <div className="flex-1 flex items-center justify-center px-4">
            <div className="text-center max-w-md animate-fade-in">
              <div
                className="w-16 h-16 rounded-2xl mx-auto mb-4 flex items-center justify-center text-3xl shadow-[var(--shadow-md)]"
                style={{
                  background:
                    "linear-gradient(135deg, var(--brand) 0%, var(--brand-active) 100%)",
                }}
              >
                🦀
              </div>
              <h2 className="text-xl font-semibold text-[var(--text-primary)] mb-1">
                {t("chatPage.welcome")}
              </h2>
              <p className="text-sm text-[var(--text-tertiary)] mb-6">
                {t("chat.welcomeSubtitle")}
              </p>
              <div className="grid grid-cols-2 gap-2 mb-6">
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
                      "flex items-center gap-2 px-3 py-2.5 rounded-xl text-left",
                      "bg-[var(--bg-secondary)] border border-[var(--border)]",
                      "hover:border-[var(--border-strong)] hover:bg-[var(--bg-tertiary)]",
                      "transition-colors group",
                    )}
                  >
                    <span className="text-[var(--brand)] group-hover:scale-110 transition-transform">
                      {p.icon}
                    </span>
                    <span className="text-xs text-[var(--text-secondary)] group-hover:text-[var(--text-primary)]">
                      {t(p.labelKey)}
                    </span>
                  </button>
                ))}
              </div>
              <Button variant="brand" onClick={onNewSession}>
                <Sparkles size={14} /> {t("chat.startNewConversation")}
              </Button>
            </div>
          </div>
        )}
        </div>

        <FileBrowser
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
        tasks={agentRunBoardRuns}
        onTaskClick={(t) => setViewingSubAgent(t.subId)}
      />

      <TodoWidget
        sessionId={activeSession?.session_id || null}
        refreshKey={todoRefreshKey}
      />

      {/* No provider onboarding modal (dismissible so users can still open Settings or ACP Agents) */}
      {!providersLoading && providers.length === 0 && !showProviders && !noProviderDismissed && (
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
            <div className="text-4xl mb-3">🔑</div>
            <p className="text-sm text-[var(--text-secondary)] leading-relaxed">
              {t("provider.addProviderDesc", "Add at least one LLM provider to start chatting, or configure an external agent in Agents.")}
            </p>
          </div>
        </Modal>
      )}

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
                  const { pendingText, pendingImages: imgs, pendingFiles: files } = localeMismatch;
                  setLocaleMismatch(null);
                  setDraftText("");
                  setPendingImages([]);
                  setPendingFiles([]);
                  if (activeSession) draftsBySessionRef.current.delete(activeSession.session_id);
                  await doSend(pendingText, imgs, files);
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
  );
}
