import { useState, useRef, useEffect, useCallback } from "react";
import { ChatMessage } from "../types/ChatMessage";
import { SSEEvent } from "../api/events";
import { Session } from "../api/sessions";
import * as sessionsApi from "../api/sessions";
import { AgentMonitorInfo } from "../api/monitor";
import { sseEventToMessages, dbMessagesToChat, reconcileMessagesAfterReload } from "../lib/messageTransforms";
import { ImageLoadQueue } from "../lib/imageLoadQueue";
import { ChatHistory, mergeRunning } from "../lib/chatHistory";
import { useSSE } from "./useSSE";

export function useChatState(onEvent?: (event: SSEEvent) => void, workspace?: string, onAutoLoadSession?: (session: Session) => void) {
  const [sessions, setSessions] = useState<Session[]>([]);
  useEffect(() => {
    let sequence = 0;
    const refresh = () => {
      const seq = ++sequence;
      void sessionsApi.listSessions(workspace).then(rows => {
        if (seq === sequence) setSessions(rows);
      }).catch(() => {});
    };
    window.addEventListener('voice-sessions-changed', refresh);
    return () => { sequence++; window.removeEventListener('voice-sessions-changed', refresh); };
  }, [workspace]);
  const [activeSession, setActiveSession] = useState<Session | null>(null);
  const [messages, setMessages] = useState<ChatMessage[]>([]);
  const [sending, setSendingState] = useState(false);
  const sendingRef = useRef(false);
  // Incremented each time a new run starts (sending: false -> true) so any
  // delayed post-run DB reload from a previous turn is discarded instead of
  // clobbering the new turn's optimistic/streaming messages.
  const runEpochRef = useRef(0);
  const setSending = useCallback((value: boolean | ((prev: boolean) => boolean)) => {
    if (typeof value === "boolean") {
      const wasSending = sendingRef.current;
      sendingRef.current = value;
      if (value && !wasSending) runEpochRef.current += 1;
      setSendingState(value);
      return;
    }
    setSendingState((prev) => {
      const next = value(prev);
      const wasSending = sendingRef.current;
      sendingRef.current = next;
      if (next && !wasSending) runEpochRef.current += 1;
      return next;
    });
  }, []);
  const [loadingMessages, setLoadingMessages] = useState(false);
  const [activeBranch, setActiveBranch] = useState<string>("main");
  const [replaying, setReplaying] = useState(false);
  const [replayProgress, setReplayProgress] = useState({ current: 0, total: 0 });
  const [activeMonitors, setActiveMonitors] = useState<AgentMonitorInfo[]>([]);
  const activeMonitorsRef = useRef<AgentMonitorInfo[]>(activeMonitors);
  activeMonitorsRef.current = activeMonitors;
  const activeSessionRef = useRef<Session | null>(null);
  // Monotonic token for the most recent message-load request. A response whose
  // token is stale must be discarded. This replaces the previous identity check
  // against `activeSessionRef` — which other effects (the workspace auto-load,
  // the ref-sync effect) could clobber, silently dropping a legitimate load and
  // leaving the chat area blank until the user clicked the session again.
  const loadSeqRef = useRef(0);
  const viewRequestRef = useRef<AbortController | null>(null);
  const replayEsRef = useRef<EventSource | null>(null);
  const imageQueueRef = useRef(new ImageLoadQueue());
  // True once the user manually picks a session, so the workspace auto-loader
  // cannot override that choice when its slower response arrives.
  const manualSelectRef = useRef(false);
  // Session requested from outside the workspace context (desktop pet click,
  // notification deep link). When it lives in another workspace, the pending
  // id is set before `workspace` changes so the workspace-load effect selects
  // it instead of auto-loading that workspace's latest session.
  const pendingOpenSessionRef = useRef<string | null>(null);
  const pendingSubEventsRef = useRef<SSEEvent[]>([]);
  const subFlushTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  const subAgentContents = useRef<Map<string, string>>(new Map());
  const history = useRef(new ChatHistory());
  const [hasOlder, setHasOlder] = useState(false);
  const [loadingOlder, setLoadingOlder] = useState(false);
  const olderRequest = useRef<ChatHistory | null>(null);
  const branchVersion = useRef(0);
  const resetViewRequests = useCallback(() => {
    history.current = new ChatHistory();
    setHasOlder(false);
    setLoadingOlder(false);
    setLoadingMessages(false);
    imageQueueRef.current.cancel();
    imageQueueRef.current = new ImageLoadQueue();
    viewRequestRef.current?.abort();
    viewRequestRef.current = new AbortController();
    pendingSubEventsRef.current = [];
    if (subFlushTimerRef.current) clearTimeout(subFlushTimerRef.current);
    subFlushTimerRef.current = null;
    subAgentContents.current.clear();
    if (replayEsRef.current) {
      replayEsRef.current.close();
      replayEsRef.current = null;
    }
    setSending(false);
    setReplaying(false);
    return viewRequestRef.current.signal;
  }, [setSending]);

  const flushSubEvents = useCallback(() => {
    subFlushTimerRef.current = null;
    const events = pendingSubEventsRef.current;
    if (events.length === 0) return;
    pendingSubEventsRef.current = [];
    setMessages((prev) => {
      let msgs = prev;
      for (const ev of events) {
        const subId = (ev.data.sub_agent_id as string) || "";
        if (ev.type === "sub_agent_text_delta") {
          const text = (ev.data.text as string) || "";
          const prev_content = subAgentContents.current.get(subId) || "";
          subAgentContents.current.set(subId, prev_content + text);
        } else if (ev.type === "sub_agent_tool_call") {
          const name = (ev.data.name as string) || "";
          const payload = ev.data.arguments || {};
          const args = JSON.stringify(payload);
          const prev_content = subAgentContents.current.get(subId) || "";
          subAgentContents.current.set(subId, prev_content + `\n→ ${name}(${args.slice(0, 120)})\n`);
        } else if (ev.type === "sub_agent_tool_result") {
          const name = (ev.data.name as string) || "";
          const result = (ev.data.result as string) || "";
          const prev_content = subAgentContents.current.get(subId) || "";
          subAgentContents.current.set(subId, prev_content + `\n← ${name}: ${result.slice(0, 200)}${result.length > 200 ? "..." : ""}\n`);
        } else if (ev.type === "sub_agent_end") {
          const resultText = (ev.data.result as string) || "";
          const prevContent = subAgentContents.current.get(subId) || "";
          const toolLines = prevContent
            .split("\n")
            .filter((line) => line.startsWith("→ ") || line.startsWith("← "));
          if (resultText) {
            const combined = toolLines.length > 0 ? `${resultText}\n${toolLines.join("\n")}` : resultText;
            subAgentContents.current.set(subId, combined);
          }
          msgs = sseEventToMessages(ev, msgs);
        } else {
          msgs = sseEventToMessages(ev, msgs);
        }
      }
      return msgs;
    });
  }, []);

  const populateSubAgentContents = useCallback((chatMsgs: ChatMessage[]) => {
    for (const m of chatMsgs) {
      if (m.role === "sub_agent" && m.content && (m.sub_agent_id || m.id)) {
        const key = m.sub_agent_id || m.id;
        if (!subAgentContents.current.has(key)) {
          subAgentContents.current.set(key, m.content);
        }
      }
    }
  }, []);

  const requestMessageImages = useCallback((dbId: number, sessionId: string) => {
    const signal = viewRequestRef.current?.signal;
    const isCurrent = () => !signal?.aborted && activeSessionRef.current?.session_id === sessionId;
    if (!isCurrent()) return;
    imageQueueRef.current.enqueue(dbId, async () => {
      if (!isCurrent()) return;
      try {
        const res = await sessionsApi.getMessageImages(sessionId, dbId, signal);
        if (!isCurrent()) return;
        setMessages((prev) => prev.map((m) =>
          m.db_message_id === dbId && m.lazy_images
            ? { ...m, images: res.images?.length ? res.images : m.images, lazy_images: false }
            : m,
        ));
      } catch {
        // Keep the placeholder retryable on a future visibility change.
      }
    });
  }, []);

  const loadSessionMessages = useCallback(async (sessionId: string, seq: number, refresh = false) => {
    const view = history.current;
    const signal = viewRequestRef.current?.signal;
    const current = () => signal && !signal.aborted && seq === loadSeqRef.current &&
      view === history.current && activeSessionRef.current?.session_id === sessionId;
    if (!signal || !current()) return;
    const epoch = runEpochRef.current;
    const key = `${epoch}:${sendingRef.current}:${refresh}`;
    if (!refresh) setLoadingMessages(true);
    try {
      for (let attempt = 0; attempt < 2 && current(); attempt++) {
        try {
          if (!await view.sync(sessionId, signal, key)) return;
          if (!current() || (refresh && epoch !== runEpochRef.current)) return;
          setHasOlder(view.more);
          const chat = dbMessagesToChat(view.rows);
          populateSubAgentContents(chat);
          const live = sendingRef.current;
          setMessages(prev => {
            if (!live) return reconcileMessagesAfterReload(chat, prev);
            // SSE may already have emitted text or requests that are not durable yet.
            return mergeRunning(chat, prev);
          });
          return;
        } catch {
          if (attempt === 0 && current()) await new Promise(resolve => setTimeout(resolve, 400));
        }
      }
    } finally {
      if (!refresh && current()) setLoadingMessages(false);
    }
  }, [populateSubAgentContents]);

  const loadOlder = useCallback(async (beforeCommit: () => void) => {
    const view = history.current;
    const sid = activeSessionRef.current?.session_id;
    const signal = viewRequestRef.current?.signal;
    if (!sid || !signal || !view.more || olderRequest.current === view) return;
    olderRequest.current = view;
    setLoadingOlder(true);
    try {
      if (!await view.older(sid, signal) || signal.aborted || view !== history.current) return;
      const chat = dbMessagesToChat(view.rows);
      populateSubAgentContents(chat);
      beforeCommit();
      setHasOlder(view.more);
      setMessages(prev => {
        const first = chat.findIndex(m => m.id === prev[0]?.id);
        if (first < 0) return prev.length ? prev : chat;
        return [...chat.slice(0, first), ...prev];
      });
    } catch { /* Keep the manual retry button available. */ }
    finally {
      if (olderRequest.current === view) {
        olderRequest.current = null;
        setLoadingOlder(false);
      }
    }
  }, [populateSubAgentContents]);

  useEffect(() => {
    return () => {
      if (subFlushTimerRef.current) clearTimeout(subFlushTimerRef.current);
      if (replayEsRef.current) {
        replayEsRef.current.close();
        replayEsRef.current = null;
      }
      imageQueueRef.current.cancel();
      viewRequestRef.current?.abort();
    };
  }, []);

  useEffect(() => {
    activeSessionRef.current = activeSession;
  }, [activeSession]);

  useEffect(() => {
    // Invalidate any in-flight load from the previous workspace so its late
    // response cannot repaint the new view.
    const seq = ++loadSeqRef.current;
    const signal = resetViewRequests();
    manualSelectRef.current = false;
    // Clear immediately for responsive workspace switch
    activeSessionRef.current = null;
    setActiveSession(null);
    setSessions([]);
    setMessages([]);
    
    sessionsApi.listSessions(workspace, false, signal).then((result) => {
      if (signal.aborted || seq !== loadSeqRef.current) return;
      setSessions(result);
      setSending(false);
      // A session requested from another surface (desktop pet / deep link)
      // wins over the auto-load of the workspace's latest session — without
      // this the user lands on the wrong conversation after the switch.
      const pendingId = pendingOpenSessionRef.current;
      if (pendingId) {
        pendingOpenSessionRef.current = null;
        const target = result.find((x) => x.session_id === pendingId);
        if (target) {
          const targetSeq = ++loadSeqRef.current;
          manualSelectRef.current = true;
          activeSessionRef.current = target;
          setActiveSession(target);
          setActiveBranch(target.active_branch || "main");
          onAutoLoadSession?.(target);
          void loadSessionMessages(target.session_id, targetSeq);
          return;
        }
        // Pending session missing from the list — fall through to auto-load.
      }
      // If the user already picked a session while the list was loading, keep
      // their choice: overriding it here left the picked session blank until it
      // was clicked a second time.
      if (manualSelectRef.current) return;
      if (result.length > 0) {
        const latest = result.find(s => s.pinned || s.source !== 'voice') || result[0];
        const latestSeq = ++loadSeqRef.current;
        activeSessionRef.current = latest;
        setActiveSession(latest);
        setActiveBranch(latest.active_branch || "main");
        onAutoLoadSession?.(latest);
        void loadSessionMessages(latest.session_id, latestSeq);
      }
    }).catch(() => { /* A cancelled workspace load must not update the new view. */ });
    return () => {
      // Drop late responses after unmount / workspace change.
      if (seq === loadSeqRef.current) loadSeqRef.current += 1;
    };
  }, [workspace, onAutoLoadSession, loadSessionMessages, resetViewRequests]);

  // Stash onEvent and workspace in refs so handleSSEEvent identity stays stable
  // (prevents SSE reconnect churn when parent re-renders)
  const onEventRef = useRef(onEvent);
  onEventRef.current = onEvent;
  const workspaceRef = useRef(workspace);
  workspaceRef.current = workspace;

  const handleSSEEvent = useCallback(
    (event: SSEEvent) => {
      if (event.type === "message_created" && event.data.connected) {
        setSending(event.data.running === true);
        return;
      }
      if (event.type === "session_updated") {
        const updatedSid = event.data.session_id as string | undefined;
        const updatedTitle = event.data.title as string | undefined;
        const updatedSource = event.data.title_source as string | undefined;
        if (updatedSid && updatedTitle) {
          setSessions((prev) =>
            prev.map((s) =>
              s.session_id === updatedSid
                ? { ...s, title: updatedTitle, title_source: updatedSource ?? s.title_source }
                : s,
            ),
          );
          if (activeSessionRef.current?.session_id === updatedSid) {
            setActiveSession((prev) =>
              prev && prev.session_id === updatedSid
                ? { ...prev, title: updatedTitle, title_source: updatedSource ?? prev.title_source }
                : prev,
            );
          }
        }
        return;
      }
      if (event.type === "agent_start" && !event.data.replay) setSending(true);
      if (event.type === "agent_start" && event.data.replay) {
        setReplaying(true);
        setReplayProgress({ current: 0, total: (event.data.total as number) || 0 });
        setMessages([]);
        return;
      }
      if (event.type === "iteration_start" && event.data.replay_progress) {
        setReplayProgress({
          current: event.data.replay_progress as number,
          total: (event.data.replay_total as number) || 0,
        });
        return;
      }
      if (event.type === "agent_end" && event.data.replay) {
        if (replayEsRef.current) {
          replayEsRef.current.close();
          replayEsRef.current = null;
        }
        setReplaying(false);
        setReplayProgress({ current: 0, total: 0 });
        setTimeout(() => {
          sessionsApi.listSessions(workspaceRef.current).then(setSessions);
        }, 500);
        return;
      }
      if (event.type === "text_delta" || event.type === "tool_call" || event.type === "thinking_delta" || event.type === "iteration_start" || event.type === "bash_output") {
        setSending(true);
      }
      if (event.type === "agent_end") {
        setSending(false);
        // Flush any buffered sub-agent events before appending stats / syncing
        // from DB so their 200ms timer cannot fire after the 150ms DB reload.
        if (subFlushTimerRef.current) {
          clearTimeout(subFlushTimerRef.current);
          subFlushTimerRef.current = null;
        }
        flushSubEvents();
        const stats = {
          elapsed: (event.data.elapsed_seconds as number) || 0,
          model: (event.data.model as string) || "",
          tokens: (event.data.tokens as number) || 0,
          iterations: (event.data.iterations as number) || 0,
          totalPrompt: (event.data.total_prompt as number) || undefined,
          totalCached: (event.data.total_cached as number) || undefined,
          totalCompletion: (event.data.total_completion as number) || undefined,
          totalConsumed: (event.data.total_consumed as number) || undefined,
          lastPrompt: (event.data.last_prompt as number) || undefined,
          lastCached: (event.data.last_cached as number) ?? undefined,
          lastCompletion: (event.data.last_completion as number) ?? undefined,
          changes: event.data.molt_changes as import("../components/TurnStats").TurnChanges | undefined,
          toolCount: event.data.tool_count as number | undefined,
        };
        setMessages((prev) => [
          ...prev.map((m) => (m.role === "thinking" && m.isStreaming ? { ...m, isStreaming: false } : m)),
          { id: `stats-${Date.now()}`, role: "stats", content: "", stats },
        ]);
        setTimeout(() => {
          sessionsApi.listSessions(workspaceRef.current).then(setSessions);
        }, 500);
        const sid = activeSessionRef.current?.session_id;
        if (sid) {
          const reloadSeq = loadSeqRef.current;
          const reloadEpoch = runEpochRef.current;
          const signal = viewRequestRef.current?.signal;
          setTimeout(async () => {
            if (
              signal?.aborted ||
              reloadSeq !== loadSeqRef.current ||
              reloadEpoch !== runEpochRef.current ||
              sendingRef.current
            ) {
              return;
            }
            await loadSessionMessages(sid, reloadSeq, true);
          }, 150);
        }
      }
      if (event.type.startsWith("sub_agent_")) {
        if (event.type === "sub_agent_tool_call" || event.type === "sub_agent_start" || event.type === "sub_agent_end" || event.type === "sub_agent_error") {
          onEventRef.current?.(event);
        }
        pendingSubEventsRef.current.push(event);
        if (!subFlushTimerRef.current) {
          subFlushTimerRef.current = setTimeout(flushSubEvents, 200);
        }
        return;
      }
      setMessages((prev) => sseEventToMessages(event, prev));
      onEventRef.current?.(event);
    },
    [loadSessionMessages, flushSubEvents, setSending]  // stable — no more workspace/onEvent deps
  );

  const handleSSEReconnect = useCallback(() => {
    const sid = activeSessionRef.current?.session_id;
    if (!sid) return;
    const seq = loadSeqRef.current;
    void loadSessionMessages(sid, seq, true);
  }, [loadSessionMessages]);

  const { connected } = useSSE(activeSession?.session_id || null, handleSSEEvent, handleSSEReconnect);

  const selectSession = useCallback(
    async (session: Session, selectedModel: string, models: { id: string }[]) => {
      // A deliberate user choice: invalidate any in-flight auto-load so it can
      // neither discard this load nor overwrite the newly selected view.
      manualSelectRef.current = true;
      const seq = ++loadSeqRef.current;
      resetViewRequests();
      // Update the ref synchronously: the pending confirmation may be replayed
      // by SSE before React has committed the new activeSession state.
      activeSessionRef.current = session;
      setActiveSession(session);
      onAutoLoadSession?.(session);
      setActiveBranch(session.active_branch || "main");
      // Show empty messages immediately to avoid stale content flash
      setMessages([]);

      // History and model selection must not wait for a best-effort monitor request.
      setSending(activeMonitorsRef.current.some(
        (m) => m.session_id === session.session_id && m.status === "running",
      ));
      void loadSessionMessages(session.session_id, seq);


      return session.model || (models.length > 0 ? models[0].id : selectedModel);
    },
    [loadSessionMessages, resetViewRequests, onAutoLoadSession]
  );

  const newSession = useCallback(async (selectedModel: string, _models: { id: string }[]) => {
    setSending(false);
    const seq = loadSeqRef.current;
    const s = await sessionsApi.createSession(undefined, workspace);
    if (seq !== loadSeqRef.current) return selectedModel;
    setActiveBranch(s.active_branch || "main");
    setSessions((prev) => [s, ...prev]);
    // A brand-new session is an explicit draft: stop any in-flight load from
    // repainting it with the previous session's messages.
    manualSelectRef.current = true;
    loadSeqRef.current += 1;
    resetViewRequests();
    activeSessionRef.current = s;
    setActiveSession(s);
    setMessages([]);
    return selectedModel;
  }, [workspace, resetViewRequests]);

  // ── Background monitor: detect when non-active sessions finish ──
  // When a background agent completes, refresh session list so the UI stays in sync.
  const prevRunningRef = useRef<Set<string>>(new Set());

  useEffect(() => {
    let monitorApi: Promise<typeof import("../api/monitor")> | null = null;
    const getMonitor = () => {
      if (!monitorApi) monitorApi = import("../api/monitor");
      return monitorApi;
    };

    let monitorInFlight = false;
    const interval = setInterval(async () => {
      if (monitorInFlight || document.visibilityState === "hidden") return;
      monitorInFlight = true;
      try {
        const { getAgentMonitor } = await getMonitor();
        const monitors = await getAgentMonitor();
        activeMonitorsRef.current = monitors;
        setActiveMonitors((prev) => {
          if (
            prev.length === monitors.length &&
            prev.every(
              (m, i) =>
                m.session_id === monitors[i].session_id &&
                m.status === monitors[i].status &&
                m.workspace === monitors[i].workspace &&
                m.model === monitors[i].model &&
                m.title === monitors[i].title,
            )
          ) {
            return prev;
          }
          return monitors;
        });
        const nowRunning = new Set(monitors.filter((m) => m.status === "running").map((m) => m.session_id));
        const prevRunning = prevRunningRef.current;

        // Detect sessions that finished (were running, now not)
        const finished = [...prevRunning].filter((sid) => !nowRunning.has(sid));
        if (finished.length > 0) {
          // Refresh session list to update titles/timestamps
          sessionsApi.listSessions(workspace).then(setSessions);
        }

        // If the active session is among the finished ones, reload its messages
        const activeSid = activeSessionRef.current?.session_id;
        if (activeSid && finished.includes(activeSid)) {
          setSending(false);
          const reloadSeq = loadSeqRef.current;
          await loadSessionMessages(activeSid, reloadSeq, true);
        }

        prevRunningRef.current = nowRunning;
      } catch {
        // Silently ignore monitor errors
      } finally {
        monitorInFlight = false;
      }
    }, 5000); // Check every 5 seconds

    return () => clearInterval(interval);
  }, [workspace, loadSessionMessages, setSending]);

  const selectSessionById = useCallback(
    async (sessionId: string, selectedModel: string, models: { id: string }[]) => {
      try {
        const seq = loadSeqRef.current;
        const s = await sessionsApi.getSession(sessionId);
        if (s && seq === loadSeqRef.current) {
          setSessions((prev) => {
            if (prev.some((x) => x.session_id === s.session_id)) return prev;
            return [s, ...prev];
          });
          return selectSession(s, selectedModel, models);
        }
      } catch {
        /* ignore */
      }
      return selectedModel;
    },
    [selectSession]
  );

  /**
   * Prepare an external open request (desktop pet click, notification deep
   * link). Fetches the session and, when it lives in another workspace,
   * records it as the pending target so the workspace-load effect selects it
   * right after ChatPage switches `workspace` — otherwise that effect would
   * auto-load the new workspace's latest session instead.
   * Returns the fetched session, or null if unavailable.
   */
  const prepareOpenSession = useCallback(
    async (sessionId: string): Promise<Session | null> => {
      try {
        const seq = loadSeqRef.current;
        const s = await sessionsApi.getSession(sessionId);
        if (!s || seq !== loadSeqRef.current) return null;
        if (s.workspace && s.workspace !== workspace) {
          pendingOpenSessionRef.current = sessionId;
        }
        return s;
      } catch {
        return null;
      }
    },
    [workspace]
  );

  const startReplay = useCallback(
    (branchId: string) => {
      if (!activeSession || replaying) return;
      const sid = activeSession.session_id;
      const token = localStorage.getItem("crab_token") || "";
      const url = `/api/sessions/${encodeURIComponent(sid)}/replay?branch=${encodeURIComponent(branchId)}&token=${encodeURIComponent(token)}&speed=1`;
      if (replayEsRef.current) {
        replayEsRef.current.close();
      }
      const es = new EventSource(url);
      replayEsRef.current = es;
      es.onmessage = (e) => {
        try {
          const event = JSON.parse(e.data) as SSEEvent;
          handleSSEEvent(event);
        } catch {
          /* ignore */
        }
      };
      es.onerror = () => {
        setReplaying(false);
        es.close();
        if (replayEsRef.current === es) replayEsRef.current = null;
      };
      setReplaying(true);
    },
    [activeSession, replaying, handleSSEEvent]
  );

  const changeBranch = useCallback(async (request: (sid: string) => Promise<string>) => {
    const session = activeSessionRef.current;
    if (!session) return;
    const seq = loadSeqRef.current;
    const version = ++branchVersion.current;
    const sid = session.session_id;
    const branch = await request(sid);
    if (seq !== loadSeqRef.current || version !== branchVersion.current || activeSessionRef.current?.session_id !== sid) return;
    resetViewRequests();
    history.current.branch = branch;
    const next = { ...activeSessionRef.current, active_branch: branch };
    activeSessionRef.current = next;
    setActiveSession(next);
    setSessions(prev => prev.map(s => s.session_id === sid ? next : s));
    setActiveBranch(branch);
    setMessages([]);
    await loadSessionMessages(sid, ++loadSeqRef.current);
  }, [loadSessionMessages, resetViewRequests]);

  const handleSwitchBranch = useCallback((branch: string) => changeBranch(async sid => {
    await sessionsApi.switchBranch(sid, branch);
    return branch;
  }), [changeBranch]);

  const handleBranch = useCallback((msgId: string) => changeBranch(async sid => {
    const id = parseInt(msgId.replace("db-", ""), 10);
    if (!Number.isSafeInteger(id)) throw new Error("Invalid message id");
    return (await sessionsApi.createBranch(sid, id)).branch_id;
  }), [changeBranch]);

  const compressActive = useCallback(async (model: string, provider: string) => {
    const sid = activeSessionRef.current?.session_id;
    const seq = loadSeqRef.current;
    if (!sid) return false;
    await sessionsApi.compressSession(sid, model, provider);
    await loadSessionMessages(sid, seq, true);
    return seq === loadSeqRef.current;
  }, [loadSessionMessages]);

  const handleAbort = useCallback(async () => {
    if (activeSession) {
      const seq = loadSeqRef.current;
      try {
        await sessionsApi.abortSession(activeSession.session_id);
      } catch {
        // 404 when the run already finished right before clicking Stop
      } finally {
        if (seq === loadSeqRef.current) setSending(false);
      }
    }
  }, [activeSession]);

  const handleDeleteSession = useCallback(
    async (sessionId: string) => {
      const seqAtDelete = loadSeqRef.current;
      await sessionsApi.deleteSession(sessionId);
      if (seqAtDelete !== loadSeqRef.current) return;
      const remaining = sessions.filter((s) => s.session_id !== sessionId);
      setSessions(remaining);
      if (activeSession?.session_id === sessionId) {
        if (remaining.length > 0) {
          const next = remaining[0];
          const seq = ++loadSeqRef.current;
          resetViewRequests();
          activeSessionRef.current = next;
          setActiveSession(next);
          setActiveBranch(next.active_branch || "main");
          onAutoLoadSession?.(next);
          setMessages([]);
          void loadSessionMessages(next.session_id, seq);
        } else {
          ++loadSeqRef.current;
          resetViewRequests();
          activeSessionRef.current = null;
          setActiveSession(null);
          setMessages([]);
        }
      }
    },
    [activeSession, sessions, resetViewRequests, onAutoLoadSession, loadSessionMessages]
  );

  const getSubAgentContent = useCallback((subId: string) => {
    return subAgentContents.current.get(subId) || "";
  }, []);

  return {
    sessions,
    setSessions,
    activeSession,
    setActiveSession,
    messages,
    setMessages,
    sending,
    setSending,
    loadingMessages,
    hasOlder, loadingOlder, loadOlder, compressActive,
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
  };
}
