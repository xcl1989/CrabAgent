import { forwardRef, memo, useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";

import { useTranslation } from "react-i18next";
import {
  Loader2,
  ArrowDown,
  Activity,
  X,
} from "lucide-react";
import { Modal } from "./ui";
import ExecutionTreePanel from "./ExecutionTreePanel";
import { MessageItem } from "./MessageItem";
import { TurnActivityGroup } from "./TurnActivityGroup";
import { groupTurnActivities, isActivityGroup } from "../lib/turnActivity";
import { matchesTaskReply } from "../lib/taskResultText";
import { isPendingActionMessage } from "./PendingActionDock";
import { citationsByMessage, citationsSignature, type WebCitations } from "./rich-content/webCitations";

// Preserve [toolCall, toolResult] tuple referential identity across renders so
// memo(MessageItem) skips unchanged historical tool pairs during streaming.
const toolPairCache = new WeakMap<ChatMessage, [ChatMessage, ChatMessage]>();
function stableToolPair(call: ChatMessage, result: ChatMessage): [ChatMessage, ChatMessage] {
  const cached = toolPairCache.get(call);
  if (cached && cached[1] === result) return cached;
  const pair: [ChatMessage, ChatMessage] = [call, result];
  toolPairCache.set(call, pair);
  return pair;
}

interface ChatMessage {
  replyAnchor?: string;
  task_result?: import("../types/ChatMessage").ChatMessage["task_result"];
  id: string;
  role: string;
  content: string;
  reasoning_content?: string;
  tool_calls?: unknown[];
  isStreaming?: boolean;
  stats?: {
    elapsed: number;
    model: string;
    tokens: number;
    iterations: number;
    totalPrompt?: number;
    totalCached?: number;
    totalCompletion?: number;
    totalConsumed?: number;
    lastPrompt?: number;
    lastCached?: number;
    lastCompletion?: number;
    toolCount?: number;
    changes?: import("../components/TurnStats").TurnChanges;
  };
  confirm_id?: string;
  tool_name?: string;
  tool_call_id?: string;
  args_summary?: string;
  confirmed?: boolean;
  options?: string[];
  input_answer?: string;
  input_multiple?: boolean;
  source?: "builtin" | "mcp";
  server_name?: string;
  images?: string[];
  lazy_images?: boolean;
  toolVisual?: { messageId?: number; urls?: string[] };
  db_message_id?: number;
  sub_agent_id?: string;
  sub_agent_name?: string;
  sub_agent_display?: string;
  sub_agent_error?: string;
  sub_agent_elapsed?: number;
  sub_agent_tokens?: number;
  sub_agent_iterations?: number;
  sub_agent_task?: string;
  sub_agent_model?: string;
  sub_agent_pipeline_run_id?: number | null;
  sub_agent_pipeline_step_id?: string | null;
  retry_info?: {
    phase: "retrying" | "countdown" | "exhausted";
    message: string;
    attempt: number;
    max_attempts: number;
    remaining_seconds?: number;
    delay_seconds?: number;
  };
}

interface Props {
  historyView?: boolean;
  initialTop?: number;
  branch?: string;
  onReachEnd?: () => void;
  endControl?: React.ReactNode;
  sessionId?: string | null;
  workspace?: string;
  onVisibleImage?: (id: number, sessionId: string) => void;
  messages: ChatMessage[];
  connected: boolean;
  sending?: boolean;
  onToolConfirm?: (confirmId: string, approved: boolean) => void;
  onUserInput?: (inputId: string, answer: string) => void;
  onBranch?: (messageId: string) => void;
  onRetry?: () => void;
  onEditMessage?: (content: string) => void;
  replaying?: boolean;
  loadingMessages?: boolean;
  hasOlder?: boolean;
  loadingOlder?: boolean;
  loadOlder?: (beforeCommit: () => void) => Promise<void>;
  externalSubAgentId?: string | null;
  onSubAgentModalClose?: () => void;
  onSelectAgent?: (id: string | null) => void;
  getSubAgentContent?: (subId: string) => string;
}

const BOTTOM_THRESHOLD = 24;
const WHEEL_UNPIN_MIN_DELTA = 4;

// Shared across panel remounts, bounded to avoid retaining every visited session.
const readingPositions = new Map<string, { top: number; pinned: boolean }>();
function rememberPosition(key: string, position: { top: number; pinned: boolean }) {
  readingPositions.delete(key);
  readingPositions.set(key, position);
  if (readingPositions.size > 100) readingPositions.delete(readingPositions.keys().next().value!);
}


/**
 * Return true if an inner scrollable descendant between `target` and `container`
 * can still scroll vertically in the wheel/touch direction, so the gesture belongs
 * to that nested scroller rather than the main chat viewport.
 */
function isHandledByInnerScroller(
  target: EventTarget | null,
  container: HTMLElement,
  deltaY: number,
): boolean {
  if (deltaY === 0) return false;
  let node = target instanceof HTMLElement ? target : null;
  while (node && node !== container) {
    const overflowY = window.getComputedStyle(node).overflowY;
    if (
      (overflowY === "auto" || overflowY === "scroll" || overflowY === "overlay") &&
      node.scrollHeight > node.clientHeight + 1
    ) {
      if (deltaY < 0 && node.scrollTop > 0) return true;
      if (deltaY > 0 && node.scrollTop + node.clientHeight < node.scrollHeight - 1) return true;
    }
    node = node.parentElement;
  }
  return false;
}

// Isolate the idle timer from the timeline so elapsed seconds never rerender history.
function ModelWait({ streamingText }: { streamingText?: string }) {
  const { t } = useTranslation();
  const [elapsed, setElapsed] = useState<number | null>(null);
  useEffect(() => {
    setElapsed(null);
    const start = performance.now();
    let tick: number | undefined;
    const show = window.setTimeout(() => {
      const update = () => setElapsed(Math.floor((performance.now() - start) / 1000));
      update();
      tick = window.setInterval(update, 1000);
    }, streamingText ? 1800 : 300);
    return () => { window.clearTimeout(show); window.clearInterval(tick); };
  }, [streamingText]);
  if (elapsed === null) return null;
  return (
    <div data-model-wait className="flex items-center gap-2 py-2 text-xs text-[var(--text-secondary)]">
      <Loader2 size={14} aria-hidden className="text-[var(--brand)] motion-safe:animate-spin" />
      <span role="status">{t("chatPanel.modelWait", "Waiting for model…")}</span>
      {elapsed >= 5 && <span aria-hidden className="text-[var(--text-tertiary)] tabular-nums">{elapsed}s</span>}
    </div>
  );
}

/* ---------- Main component ---------- */

const ChatPanel = memo(forwardRef<HTMLDivElement, Props>(
  (
    {
      historyView, initialTop, branch, onReachEnd, endControl,
      sessionId,
      workspace,
      onVisibleImage,
      messages,
      connected,
      sending,
      onToolConfirm,
      onUserInput,
      onBranch,
      onRetry,
      onEditMessage,
      replaying,
      loadingMessages, hasOlder, loadingOlder, loadOlder,
      externalSubAgentId,
      onSubAgentModalClose, onSelectAgent,
      getSubAgentContent,
    },
    _ref,
  ) => {
    const { t } = useTranslation();
    const [previewImage, setPreviewImage] = useState<string | null>(null);
    const [activeSubAgentId, setActiveSubAgentId] = useState<string | null>(
      null,
    );
    // Tick state to force re-render of the active sub-agent card while the
    // live content stream (stored in a ref outside React) keeps growing.
    const [liveTick, setLiveTick] = useState(0);

    // ── Smart auto-scroll (stable, jitter-free) ───────────────
    // Design principles:
    //  1. Streaming token updates use behavior:"auto" (instant), NOT "smooth"
    //     — smooth on every token creates overlapping animations → visual jumping
    //  2. "Pinned" threshold is small (24px) so users scrolling up a few px
    //     won't be snapped back to the bottom
    //  3. Programmatic scroll sets a guard flag so the onScroll handler
    //     doesn't re-evaluate pinning mid-animation
    //  4. useLayoutEffect (before paint) + rAF to avoid flash of wrong position
    //  5. ResizeObserver catches async height changes (images, markdown tables,
    //     code highlighting, <details> toggle)
    //  6. During active streaming (sending=true), onScroll does NOT unpin —
    //     only explicit wheel-up / touch-swipe-down can unpin. This prevents
    //     the race condition where content grows faster than scrollToBottom,
    //     momentarily pushing distanceFromBottom > threshold and causing
    //     a false "user left the bottom" detection.
    const scrollRef = useRef<HTMLDivElement>(null);
    const contentRef = useRef<HTMLDivElement>(null);
    const bottomRef = useRef<HTMLDivElement>(null);
    const isPinnedRef = useRef(!historyView);
    const programmaticScrollRef = useRef(false);
    const scrollGuardTimerRef = useRef<number | null>(null);
    const scrollEndCleanupRef = useRef<(() => void) | null>(null);
    const rafRef = useRef<number | null>(null);
    const prevMsgCountRef = useRef(messages.length);
    const [showJumpBtn, setShowJumpBtn] = useState(false);
    const [newMsgHint, setNewMsgHint] = useState(0);

    // Synchronous mirror of `sending` for use in scroll event handlers.
    // Updated during render (not in useEffect) so the ref is always current
    // when scroll/wheel events fire between commit and effect cleanup.
    const sendingRef = useRef(false);
    sendingRef.current = !!sending;

    // Touch tracking for detecting swipe-up direction
    const touchStartYRef = useRef(0);
    const lastScrollTopRef = useRef(0);

    const getDistanceFromBottom = useCallback(() => {
      const el = scrollRef.current;
      if (!el) return 0;
      return el.scrollHeight - el.scrollTop - el.clientHeight;
    }, []);

    const clearProgrammaticScrollGuard = useCallback((syncLastScrollTop = false) => {
      if (scrollGuardTimerRef.current !== null) {
        window.clearTimeout(scrollGuardTimerRef.current);
        scrollGuardTimerRef.current = null;
      }
      if (scrollEndCleanupRef.current) {
        scrollEndCleanupRef.current();
        scrollEndCleanupRef.current = null;
      }
      programmaticScrollRef.current = false;
      if (syncLastScrollTop && scrollRef.current) {
        lastScrollTopRef.current = scrollRef.current.scrollTop;
      }
    }, []);

    /** Scroll to bottom instantly (for streaming) or smoothly (for user click). */
    const scrollToBottom = useCallback((behavior: ScrollBehavior = "auto") => {
      const el = scrollRef.current;
      if (!el) return;
      clearProgrammaticScrollGuard(false);
      programmaticScrollRef.current = true;
      el.scrollTo({ top: el.scrollHeight, behavior });
      lastScrollTopRef.current = el.scrollTop;

      if (behavior === "smooth") {
        const onScrollEnd = () => clearProgrammaticScrollGuard(true);
        el.addEventListener("scrollend", onScrollEnd, { once: true });
        scrollEndCleanupRef.current = () => el.removeEventListener("scrollend", onScrollEnd);
      }

      // Fallback timer in case scrollend isn't supported or no scroll event fires
      // (e.g. already at bottom). Smooth scrolls over long chats can exceed 300ms;
      // handleScroll also releases the guard early as soon as dist <= BOTTOM_THRESHOLD.
      const ms = behavior === "smooth" ? 1000 : 100;
      scrollGuardTimerRef.current = window.setTimeout(() => {
        clearProgrammaticScrollGuard(true);
      }, ms);
    }, [clearProgrammaticScrollGuard]);

    // Coalesce all auto-scroll requests (messages update + ResizeObserver) into
    // a single rAF per frame to avoid duplicate scrollHeight reads & scrollTo calls.
    const scheduleAutoScroll = useCallback(() => {
      if (rafRef.current !== null) return;
      rafRef.current = requestAnimationFrame(() => {
        rafRef.current = null;
        if (isPinnedRef.current) {
          scrollToBottom("auto");
        }
      });
    }, [scrollToBottom]);

    const prepend = useRef<{ height: number; top: number } | null>(null);
    const fetchOlder = useCallback(() => {
      if (!hasOlder || loadingOlder || replaying) return;
      void loadOlder?.(() => {
        const el = scrollRef.current;
        if (el) prepend.current = { height: el.scrollHeight, top: el.scrollTop };
      });
    }, [hasOlder, loadingOlder, replaying, loadOlder]);

    // Allow for delayed compositor scrolling before assisting a stalled
    // gesture. Never prevent default or replace trackpad momentum.
    const pendingWheel = useRef<{ timer: number; top: number; pixels: number } | null>(null);
    const cancelWheelAssist = useCallback(() => {
      if (pendingWheel.current) window.clearTimeout(pendingWheel.current.timer);
      pendingWheel.current = null;
    }, []);
    useLayoutEffect(() => cancelWheelAssist, [sessionId, workspace, sending, cancelWheelAssist]);

    /** onScroll: update pinning state. Ignores programmatic scrolls.
     *  During streaming, detects explicit upward scroll (scrollbar drag, keyboard,
     *  wheel) via scrollTop delta ONLY when the viewport actually moved away from
     *  the bottom — avoiding false unpins when content shrinks (e.g. bash panel
     *  collapsing, approval card resolving, composer shrinking) or macOS rubber-bands
     *  at the bottom, where the browser clamps scrollTop while dist remains ~0. */
    const handleScroll = useCallback(() => {
      const el = scrollRef.current;
      if (!el) return;
      cancelWheelAssist();
      const curTop = el.scrollTop;
      const prevTop = lastScrollTopRef.current;
      lastScrollTopRef.current = curTop;
      if (curTop < prevTop && curTop < 240) fetchOlder();
      const dist = getDistanceFromBottom();

      if (historyView) {
        if (curTop > prevTop && dist < 180) onReachEnd?.();
        return;
      }
      if (programmaticScrollRef.current) {
        // User manually dragged/paged upward away from bottom mid-scroll
        if (curTop < prevTop - 2 && dist > BOTTOM_THRESHOLD) {
          clearProgrammaticScrollGuard(false);
          isPinnedRef.current = false;
          setShowJumpBtn(true);
          return;
        }
        // Programmatic scroll settled at bottom — release guard immediately
        if (dist <= BOTTOM_THRESHOLD) {
          clearProgrammaticScrollGuard(false);
        }
        return;
      }

      if (sendingRef.current) {
        if (curTop < prevTop - 2 && dist > BOTTOM_THRESHOLD) {
          isPinnedRef.current = false;
          setShowJumpBtn(true);
        } else if (!isPinnedRef.current && dist <= BOTTOM_THRESHOLD) {
          isPinnedRef.current = true;
          setShowJumpBtn(false);
          setNewMsgHint(0);
        }
        return;
      }

      const pinned = dist <= BOTTOM_THRESHOLD;
      isPinnedRef.current = pinned;
      setShowJumpBtn(!pinned);
      if (pinned) setNewMsgHint(0);
    }, [getDistanceFromBottom, clearProgrammaticScrollGuard, fetchOlder, cancelWheelAssist, historyView, onReachEnd]);

    const assistDownWheel = useCallback((el: HTMLElement, pixels: number) => {
      const top = el.scrollTop;
      const prior = pendingWheel.current;
      if (prior && prior.top === top) {
        prior.pixels += pixels;
        return;
      }
      cancelWheelAssist();
      const pending = { timer: 0, top, pixels };
      pendingWheel.current = pending;
      pending.timer = window.setTimeout(() => {
        pendingWheel.current = null;
        if (el !== scrollRef.current || el.scrollTop !== top || !sendingRef.current) return;
        const maxTop = el.scrollHeight - el.clientHeight;
        if (maxTop > top) el.scrollTop = Math.min(maxTop, top + pending.pixels);
      }, 120);
    }, [cancelWheelAssist]);

    /** Wheel handler: detect explicit upward scroll intent.
     *  Ignores horizontal swipes, nested scrollable descendants (thinking/code/bash
     *  boxes), sub-threshold trackpad jitter, and attempts to scroll up when already
     *  at scrollTop=0.
     *  NOTE: Do NOT gate on programmaticScrollRef — wheel is a user intent gesture
     *  and must immediately take precedence over programmatic scroll-to-bottom. */
    const onWheelIntent = useCallback((e: React.WheelEvent) => {
      const el = scrollRef.current;
      if (!el) return;
      if (e.deltaY < 0) cancelWheelAssist();
      if (e.defaultPrevented || e.ctrlKey || e.metaKey || e.shiftKey || Math.abs(e.deltaX) > Math.abs(e.deltaY)) return;
      if (isHandledByInnerScroller(e.target, el, e.deltaY)) return;

      if (historyView) {
        if (el.scrollTop <= 0 && e.deltaY < -WHEEL_UNPIN_MIN_DELTA) fetchOlder();
        return;
      }
      if (e.deltaY < -WHEEL_UNPIN_MIN_DELTA) {
        if (el.scrollTop > 0) {
          clearProgrammaticScrollGuard(true);
          isPinnedRef.current = false;
          setShowJumpBtn(true);
        }
      } else if (e.deltaY > 0) {
        const remaining = getDistanceFromBottom();
        if (sendingRef.current && remaining > 1) {
          const unit = e.deltaMode === 1 ? 16 : e.deltaMode === 2 ? el.clientHeight : 1;
          assistDownWheel(el, e.deltaY * unit);
        }
        if (remaining <= BOTTOM_THRESHOLD) {
          isPinnedRef.current = true;
          setShowJumpBtn(false);
          setNewMsgHint(0);
        }
      }
    }, [getDistanceFromBottom, clearProgrammaticScrollGuard, assistDownWheel, cancelWheelAssist, historyView, fetchOlder]);

    /** Touch handlers: detect swipe direction by tracking Y delta.
     *  NOTE: Do not check programmaticScrollRef — touch is a user intent gesture. */
    const onTouchStartRecord = useCallback((e: React.TouchEvent) => {
      touchStartYRef.current = e.touches[0]?.clientY ?? 0;
    }, []);

    const onTouchMoveIntent = useCallback((e: React.TouchEvent) => {
      const el = scrollRef.current;
      if (!el) return;
      const currentY = e.touches[0]?.clientY ?? 0;
      const delta = currentY - touchStartYRef.current;
      if (historyView) {
        if (delta > 12 && el.scrollTop <= 0 && !isHandledByInnerScroller(e.target, el, -delta)) {
          touchStartYRef.current = currentY;
          fetchOlder();
        }
        return;
      }
      // Finger moving down (positive delta) = content scrolling up (wheel deltaY < 0)
      if (delta > 5) {
        touchStartYRef.current = currentY;
        if (isHandledByInnerScroller(e.target, el, -delta)) return;
        if (el.scrollTop > 0) {
          clearProgrammaticScrollGuard(true);
          isPinnedRef.current = false;
          setShowJumpBtn(true);
        }
      } else if (delta < -5) {
        touchStartYRef.current = currentY;
        if (isHandledByInnerScroller(e.target, el, -delta)) return;
        // Finger moving up (negative delta) = content scrolling down = toward bottom
        if (getDistanceFromBottom() <= BOTTOM_THRESHOLD) {
          isPinnedRef.current = true;
          setShowJumpBtn(false);
          setNewMsgHint(0);
        }
      }
    }, [getDistanceFromBottom, clearProgrammaticScrollGuard, historyView, fetchOlder]);

    // Persist across switches and remounts. Wait for history before restoring.
    const positionKey = sessionId ? JSON.stringify([workspace ?? "", sessionId, branch]) : null;
    const pendingRestoreRef = useRef<{ top: number; pinned: boolean } | null>(null);
    useLayoutEffect(() => {
      if (historyView) return;
      pendingRestoreRef.current = initialTop !== undefined ? { top: initialTop, pinned: false } : (positionKey && readingPositions.get(positionKey)) || { top: 0, pinned: true };
      isPinnedRef.current = pendingRestoreRef.current.pinned;
      prevMsgCountRef.current = messages.length;
      prepend.current = null;
      clearProgrammaticScrollGuard(false);
      setShowJumpBtn(!isPinnedRef.current);
      setNewMsgHint(0);
      const el = scrollRef.current;
      return () => {
        if (positionKey && el) rememberPosition(positionKey, pendingRestoreRef.current ?? {
          top: el.scrollTop, pinned: isPinnedRef.current,
        });
      };
    }, [positionKey, clearProgrammaticScrollGuard]);

    useLayoutEffect(() => {
      const pending = pendingRestoreRef.current;
      const el = scrollRef.current;
      if (!pending || !el || loadingMessages) return;
      pendingRestoreRef.current = null;
      prevMsgCountRef.current = messages.length;
      if (pending.pinned) scrollToBottom("auto");
      else {
        el.scrollTop = pending.top;
        lastScrollTopRef.current = el.scrollTop;
      }
    }, [positionKey, loadingMessages, messages, scrollToBottom]);

    // Auto-scroll on messages / sending changes — runs before browser paint.
    useLayoutEffect(() => {
      if (pendingRestoreRef.current) return;
      const delta = messages.length - prevMsgCountRef.current;
      prevMsgCountRef.current = messages.length;
      const snapshot = prepend.current;
      prepend.current = null;
      const el = scrollRef.current;
      if (snapshot && el) {
        el.scrollTop = snapshot.top + el.scrollHeight - snapshot.height;
        lastScrollTopRef.current = el.scrollTop;
        isPinnedRef.current = !historyView && getDistanceFromBottom() <= BOTTOM_THRESHOLD;
        return;
      }
      if (historyView) return;
      const lastMsg = messages.length > 0 ? messages[messages.length - 1] : null;
      // When the user sends a new message in this session, re-pin to the bottom
      // so the new turn follows automatically even if they were reading history.
      if (delta > 0 && lastMsg?.role === "user" && !replaying && !isPinnedRef.current) {
        isPinnedRef.current = true;
        setShowJumpBtn(false);
        setNewMsgHint(0);
      }
      if (isPinnedRef.current) {
        scheduleAutoScroll();
      } else if (delta > 0) {
        setNewMsgHint((n) => (n >= 10 ? n : Math.min(10, n + delta)));
      } else if (sending) {
        // Streaming delta inside an existing message: show badge once without
        // re-rendering ChatPanel on every 50ms chunk while user reads history.
        setNewMsgHint((n) => (n === 0 ? 1 : n));
      }
    }, [messages, sending, replaying, scheduleAutoScroll]);

    // ResizeObserver: catch async DOM height changes (image load, code
    // highlighting, markdown table reflow, <details> expand) + catch up after
    // returning from a backgrounded window/tab where rAF was throttled.
    useEffect(() => {
      const el = contentRef.current;
      if (!el) return;
      const observer = new ResizeObserver(() => {
        if (!isPinnedRef.current || pendingRestoreRef.current) return;
        scheduleAutoScroll();
      });
      observer.observe(el);
      const onVisibilityChange = () => {
        if (document.visibilityState === "visible" && isPinnedRef.current) {
          scheduleAutoScroll();
        }
      };
      document.addEventListener("visibilitychange", onVisibilityChange);
      return () => {
        observer.disconnect();
        document.removeEventListener("visibilitychange", onVisibilityChange);
        if (rafRef.current !== null) {
          cancelAnimationFrame(rafRef.current);
          rafRef.current = null;
        }
        clearProgrammaticScrollGuard(false);
      };
    }, [scheduleAutoScroll, clearProgrammaticScrollGuard]);

    const jumpToBottom = useCallback(() => {
      isPinnedRef.current = true;
      setShowJumpBtn(false);
      setNewMsgHint(0);
      scrollToBottom(sendingRef.current ? "auto" : "smooth");
    }, [scrollToBottom]);

    // Helper: scroll to bottom if user is currently at bottom (for details toggle)
    const maybeScrollOnToggle = useCallback(() => {
      if (isPinnedRef.current) {
        requestAnimationFrame(() => scrollToBottom("auto"));
      }
    }, [scrollToBottom]);
    const modalTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);

    const resolvedSubAgentId = onSelectAgent ? externalSubAgentId : externalSubAgentId ?? activeSubAgentId;
    const onSubAgentClick = useCallback((sid: string | null) => {
      if (onSelectAgent) return onSelectAgent(sid);
      setActiveSubAgentId(sid);
      onSubAgentModalClose?.();
    }, [onSubAgentModalClose, onSelectAgent]);
    const available = !!resolvedSubAgentId && messages.some(m=>m.role==='sub_agent' && m.sub_agent_id===resolvedSubAgentId);
    useLayoutEffect(() => {
      if (!available || !resolvedSubAgentId) return;
      const root = scrollRef.current;
      const card = Array.from(root?.querySelectorAll<HTMLElement>('[data-agent-id]') || [])
        .find(el=>el.dataset.agentId === resolvedSubAgentId);
      if (!root || !card) return;
      clearProgrammaticScrollGuard();
      isPinnedRef.current = false;
      const bounds = card.getBoundingClientRect(), viewport = root.getBoundingClientRect();
      if (bounds.top < viewport.top || bounds.bottom > viewport.bottom) {
        root.scrollTo({top:root.scrollTop + bounds.top - viewport.top - 12, behavior:'auto'});
      }
      setShowJumpBtn(getDistanceFromBottom() > BOTTOM_THRESHOLD);
      card.querySelector('button')?.focus({preventScroll:true});
    }, [available, resolvedSubAgentId, clearProgrammaticScrollGuard, getDistanceFromBottom]);
    const locateReply = useCallback((id: string) => {
      const root = scrollRef.current;
      const target = Array.from(root?.querySelectorAll<HTMLElement>("[data-reply-id]") ?? [])
        .find(el => el.dataset.replyId === id);
      if (!root || !target) return;
      clearProgrammaticScrollGuard();
      isPinnedRef.current = false;
      root.scrollTop += target.getBoundingClientRect().top - root.getBoundingClientRect().top - 16;
      if (!target.hasAttribute("tabindex")) {
        target.tabIndex = -1;
        target.addEventListener("blur", () => target.removeAttribute("tabindex"), { once: true });
      }
      target.focus({ preventScroll: true });
      setShowJumpBtn(getDistanceFromBottom() > BOTTOM_THRESHOLD);
    }, [clearProgrammaticScrollGuard, getDistanceFromBottom]);
    const onPreviewImage = useCallback((url: string) => setPreviewImage(url), []);

    // Poll the live content ref while any sub-agent is running so both
    // expanded cards and collapsed running summaries stay up to date.
    const hasRunningSubAgent = useMemo(
      () =>
        messages.some(
          (m) => m.role === "sub_agent" && !m.sub_agent_error && m.sub_agent_elapsed === undefined,
        ),
      [messages],
    );

    const isViewedSubAgentRunning = useMemo(() => {
      if (!resolvedSubAgentId) return false;
      const card = messages.find(
        (m) =>
          m.role === "sub_agent" &&
          (m.sub_agent_id === resolvedSubAgentId || m.id === resolvedSubAgentId),
      );
      return Boolean(card && !card.sub_agent_error && card.sub_agent_elapsed === undefined);
    }, [messages, resolvedSubAgentId]);

    useEffect(() => {
      if (!getSubAgentContent || !hasRunningSubAgent) return;
      const intervalMs = isViewedSubAgentRunning ? 300 : 600;
      modalTimerRef.current = setInterval(() => {
        setLiveTick((t) => t + 1);
      }, intervalMs);
      return () => {
        if (modalTimerRef.current) {
          clearInterval(modalTimerRef.current);
          modalTimerRef.current = null;
        }
      };
    }, [getSubAgentContent, hasRunningSubAgent, isViewedSubAgentRunning]);

    // Reference liveTick so the linter doesn't complain; the interval
    // bumps this counter to trigger re-renders during streaming.
    void liveTick;

    // Cache citations by structural signature so 50ms streaming text deltas do
    // not re-run regexes or replace WebCitations Map references on older messages.
    const citationCacheRef = useRef<{ sig: string; map: Map<string, WebCitations> }>({
      sig: "",
      map: new Map(),
    });
    const citations = useMemo(() => {
      const sig = citationsSignature(messages);
      if (sig === citationCacheRef.current.sig) {
        return citationCacheRef.current.map;
      }
      const next = citationsByMessage(messages, citationCacheRef.current.map);
      citationCacheRef.current = { sig, map: next };
      return next;
    }, [messages]);

    // Most stream updates replace only the last assistant object. Preserve the
    // expensive pairing/grouping work when the historical prefix is identical.
    const groupingCache = useRef<{ messages: ChatMessage[]; grouped: (ChatMessage | ChatMessage[])[] } | null>(null);
    const grouped = useMemo(() => {
      const cached = groupingCache.current;
      const last = messages[messages.length - 1];
      const oldLast = cached?.messages[cached.messages.length - 1];
      const oldGroupedLast = cached?.grouped[cached.grouped.length - 1];
      if (cached && last && oldLast && last.role === "assistant" && oldLast.role === "assistant" &&
          last.id === oldLast.id && !Array.isArray(oldGroupedLast) && oldGroupedLast === oldLast &&
          cached.messages.length === messages.length &&
          messages.every((m, i) => i === messages.length - 1 || m === cached.messages[i])) {
        const next = cached.grouped.slice();
        next[next.length - 1] = last;
        groupingCache.current = { messages, grouped: next };
        return next;
      }
      const resultsByCallId = new Map<string, { msg: ChatMessage; idx: number }[]>();
      for (let i = 0; i < messages.length; i += 1) {
        const m = messages[i];
        if (m.role === "tool_result" && m.tool_call_id) {
          let list = resultsByCallId.get(m.tool_call_id);
          if (!list) {
            list = [];
            resultsByCallId.set(m.tool_call_id, list);
          }
          list.push({ msg: m, idx: i });
        }
      }

      const result: (ChatMessage | ChatMessage[])[] = [];
      const consumedToolResults = new Set<string>();
      const callIdCursor = new Map<string, number>();

      for (let i = 0; i < messages.length; i += 1) {
        const msg = messages[i];
        if (msg.role === "tool_call" && msg.tool_call_id) {
          const candidates = resultsByCallId.get(msg.tool_call_id);
          if (candidates) {
            let cursor = callIdCursor.get(msg.tool_call_id) ?? 0;
            while (
              cursor < candidates.length &&
              (candidates[cursor].idx <= i || consumedToolResults.has(candidates[cursor].msg.id))
            ) {
              cursor += 1;
            }
            if (cursor < candidates.length) {
              const resultMsg = candidates[cursor].msg;
              callIdCursor.set(msg.tool_call_id, cursor + 1);
              consumedToolResults.add(resultMsg.id);
              result.push(stableToolPair(msg, resultMsg));
              continue;
            }
          }
        }
        if (msg.role === "tool_result" && consumedToolResults.has(msg.id)) {
          continue;
        }
        // Unresolved tool approvals and user questions are rendered exclusively
        // by PendingActionDock above the composer; once resolved they appear inline.
        if (isPendingActionMessage(msg)) {
          continue;
        }
        result.push(msg);
      }
      // Completion events can arrive as soon as task_done finishes, before the
      // assistant's final response. Defer each result card to the end of its
      // turn, but keep it before the next user message in historical chats.
      const ordered: (ChatMessage | ChatMessage[])[] = [];
      const pendingResults: ChatMessage[] = [];
      const finalParts: ChatMessage[] = [];
      const flushResults = () => {
        const reply = pendingResults.length ? finalParts.map(part => part.content).join("\n\n") : "";
        for (const card of pendingResults) {
          const summary = card.task_result?.result_summary;
          ordered.push(summary && matchesTaskReply(summary, reply)
            ? { ...card, replyAnchor: finalParts[0].id } : card);
        }
        pendingResults.length = 0;
        finalParts.length = 0;
      };
      for (const item of result) {
        if (!Array.isArray(item) && item.role === "task_result") {
          pendingResults.push(item);
          continue;
        }
        if (!Array.isArray(item) && item.role === "user") flushResults();
        else if (Array.isArray(item) || item.role === "tool_call" || item.role === "tool_result" || item.tool_calls?.length) {
          finalParts.length = 0;
        } else if (item.role === "assistant" && !item.isStreaming && item.content.trim()) {
          finalParts.push(item);
        }
        ordered.push(item);
      }
      flushResults();
      groupingCache.current = { messages, grouped: ordered };
      return ordered;
    }, [messages]);

    const feedEntries = useMemo(() => groupTurnActivities(grouped), [grouped]);

    const executionTreeToggle = useMemo(
      () => (sessionId ? <ExecutionTreeToggle sessionId={sessionId} /> : undefined),
      [sessionId],
    );

    // Only show assistant action buttons (Copy / Retry / Branch) on the final
    // assistant reply of each completed turn — never on intermediate progress
    // bubbles between tool calls.
    const { turnEndIds, lastTurnEndId } = useMemo(() => {
      const ends = new Set<string>();
      let lastTurnId: string | null = null;
      const isTurnActivity = (entry: ChatMessage | ChatMessage[]) => {
        if (Array.isArray(entry)) return true;
        return (
          entry.role === "tool_call" ||
          entry.role === "tool_result" ||
          entry.role === "thinking" ||
          entry.role === "sub_agent" ||
          entry.role === "assistant"
        );
      };

      const processTurn = (start: number, end: number, isLatestTurn: boolean) => {
        if (isLatestTurn && sending) return;
        for (let idx = end - 1; idx >= start; idx -= 1) {
          const entry = grouped[idx];
          if (Array.isArray(entry)) return;
          if (entry.role === "assistant" && (entry.content || "").trim().length > 0) {
            ends.add(entry.id);
            if (isLatestTurn) lastTurnId = entry.id;
            return;
          }
          if (isTurnActivity(entry)) return;
        }
      };

      let turnStart = 0;
      for (let i = 0; i < grouped.length; i += 1) {
        const entry = grouped[i];
        if (!Array.isArray(entry) && entry.role === "user") {
          if (i > turnStart) processTurn(turnStart, i, false);
          turnStart = i + 1;
        }
      }
      if (turnStart < grouped.length) {
        processTurn(turnStart, grouped.length, true);
      }
      return { turnEndIds: ends, lastTurnEndId: lastTurnId };
    }, [grouped, sending]);

    return (
      <div className="flex-1 min-h-0 relative flex flex-col">
      <div
        ref={scrollRef}
        onScroll={handleScroll}
        onWheel={onWheelIntent}
        onTouchStart={onTouchStartRecord}
        onTouchMove={onTouchMoveIntent}
        className="chat-scroll flex-1 min-h-0 overflow-y-auto overflow-x-hidden overscroll-contain px-3 sm:px-6 pt-4 pb-6 relative"
      >
        <div ref={contentRef} className="w-full max-w-[780px] mx-auto">
        {hasOlder && !replaying && (
          <button type="button" disabled={loadingOlder} onClick={fetchOlder}
            className="mx-auto flex h-8 items-center gap-2 px-3 text-xs text-[var(--text-secondary)] hover:text-[var(--brand)]">
            {loadingOlder && <Loader2 size={12} className="animate-spin" />}
            {t("chatPanel.older")}
          </button>
        )}
        {!connected && messages.length > 0 && (
          <div className="flex items-center justify-center gap-2 mb-3 text-xs text-[var(--warning)] bg-[var(--warning-bg)] border border-[var(--warning-border)] rounded-lg px-3 py-1.5">
            <Loader2 size={12} className="animate-spin" />
            <span>{t("chatPanel.reconnecting")}</span>
          </div>
        )}

        {loadingMessages && messages.length === 0 && (
          <div className="space-y-4 py-4 animate-pulse" aria-busy="true">
            <div className="flex justify-end">
              <div className="h-10 w-48 rounded-2xl bg-[var(--bg-secondary)] border border-[var(--border)]" />
            </div>
            <div className="space-y-2 max-w-lg">
              <div className="h-4 w-3/4 rounded bg-[var(--bg-secondary)]" />
              <div className="h-4 w-full rounded bg-[var(--bg-secondary)]" />
              <div className="h-4 w-2/3 rounded bg-[var(--bg-secondary)]" />
            </div>
          </div>
        )}

        {feedEntries.map((entry, entryIdx) => {
          const renderSingle = (item: ChatMessage | ChatMessage[]) => {
            const isPair = Array.isArray(item);
            const key = isPair ? item[0].id : item.id;
            const isSubAgent = !isPair && item.role === "sub_agent";
            const hasLazyImages = isPair
              ? item.some((m) => m.lazy_images && m.db_message_id)
              : Boolean(item.lazy_images && item.db_message_id);
            const itemTick =
              isSubAgent && (resolvedSubAgentId === item.sub_agent_id || item.sub_agent_elapsed === undefined)
                ? liveTick
                : undefined;
            const isTurnEndAssistant = !isPair && item.role === "assistant" && turnEndIds.has(item.id);
            const isErrorMsg = !isPair && item.role === "error";
            const activeTail = Boolean(sending && !replaying && entryIdx === feedEntries.length - 1);
            const msgProps = {
              onLocateReply: !isPair && item.role === "task_result" ? locateReply : undefined,
              item: !isPair && (item.role === "tool_call" || (item.role === "thinking" && item.isStreaming))
                ? { ...item, isStreaming: activeTail } : item,
              citations: isPair ? undefined : citations.get(item.id),
              sessionId,
              workspace,
              replaying,
              activeSubAgentId: isSubAgent ? resolvedSubAgentId : undefined,
              getSubAgentContent: isSubAgent ? getSubAgentContent : undefined,
              onSubAgentClick,
              onPreviewImage,
              onToolConfirm,
              onUserInput,
              onBranch,
              onRetry: (isTurnEndAssistant && item.id === lastTurnEndId) || isErrorMsg ? onRetry : undefined,
              onEditMessage,
              showAssistantActions: isTurnEndAssistant,
              onToggle: maybeScrollOnToggle,
              liveTick: itemTick,
              executionTreeToggle: !isPair && item.role === "stats" ? executionTreeToggle : undefined,
            };
            if (hasLazyImages) {
              return (
                <VisibleMessage
                  key={key}
                  item={item}
                  sessionId={sessionId}
                  onVisibleImage={onVisibleImage}
                  msgProps={msgProps}
                />
              );
            }
            return <MessageItem key={key} {...msgProps} />;
          };

          if (isActivityGroup(entry)) {
            return (
              <TurnActivityGroup
                key={entry.id}
                group={entry}
                isTailActive={Boolean(sending && !replaying && entryIdx === feedEntries.length - 1)}
                renderItem={(subItem) => renderSingle(subItem)}
                onToggle={maybeScrollOnToggle}
              />
            );
          }

          return renderSingle(entry);
        })}

        {sending && connected && !replaying && (() => {
          const tail = feedEntries[feedEntries.length - 1];
          if (tail && isActivityGroup(tail) && tail.hasUnresolvedActivity) return null;
          const last = messages[messages.length - 1];
          if (last?.role === "sub_agent" && !last.sub_agent_error && last.sub_agent_elapsed == null) return null;
          if (last?.role === "tool_call" || (last?.role === "compress" && last.isStreaming)) return null;
          if (messages.some(m => !m.id.startsWith("db-") && m.confirm_id && m.confirmed === undefined &&
              (m.role === "tool_confirm" || (m.role === "user_input" && m.input_answer === undefined)))) return null;
          if (last?.role === "thinking" && last.isStreaming) return null;
          return <ModelWait key={`${sessionId}:${last?.id}`}
            streamingText={last?.role === "assistant" && last.isStreaming ? last.content : undefined} />;
        })()}

        {endControl}
        {/* Scroll sentinel — also serves as CSS scroll-anchor target */}
        <div ref={bottomRef} className="chat-scroll-sentinel" />
        </div>{/* end contentRef wrapper */}
      </div>

      {/* Jump-to-bottom floating button (outside scroll flow so it never shifts scrollHeight) */}
      {showJumpBtn && !historyView && (
        <div className="absolute bottom-4 inset-x-0 flex justify-center z-30 pointer-events-none">
          <button
            onClick={jumpToBottom}
            className="pointer-events-auto flex items-center gap-1.5 px-3 py-1.5 rounded-full text-xs font-medium bg-[var(--bg-elevated)] border border-[var(--border)] text-[var(--text-primary)] shadow-[var(--shadow-md)] hover:border-[var(--border-strong)] transition-all"
          >
            <ArrowDown size={13} />
            {newMsgHint > 0 && (
              <span className="px-1.5 py-0.5 rounded-full bg-[var(--brand-bg-strong)] text-[var(--brand)] text-[10px] tabular-nums">
                {newMsgHint > 9 ? "9+" : newMsgHint}
              </span>
            )}
          </button>
        </div>
      )}

      {/* Image lightbox */}
        <Modal
          open={!!previewImage}
          onOpenChange={(o) => !o && setPreviewImage(null)}
          size="full"
          hideClose
          title={null}
        >
          <div
            className="flex items-center justify-center -mx-5 -my-4 cursor-zoom-out"
            onClick={() => setPreviewImage(null)}
            style={{ minHeight: "70vh" }}
          >
            {previewImage && (
              <img
                src={previewImage}
                alt="Preview"
                className="max-w-full max-h-[80vh] object-contain rounded-lg"
              />
            )}
          </div>
        </Modal>

      </div>
    );
  },
));

ChatPanel.displayName = "ChatPanel";

// ── Execution tree toggle ──
function ExecutionTreeToggle({ sessionId }: { sessionId: string }) {
  const [open, setOpen] = useState(false);

  return (
    <>
      <span className="text-[var(--border-strong)] mx-1">·</span>
      <button
        className="inline-flex items-center gap-0.5 text-[var(--brand)] hover:underline"
        onClick={(e) => {
          e.stopPropagation();
          setOpen(!open);
        }}
      >
        <Activity size={11} />
        {open ? "Hide trace" : "Trace"}
      </button>
      {open && (
        <div className="fixed inset-0 z-50 flex justify-end bg-black/30" onClick={() => setOpen(false)}>
          <div
            className="w-full max-w-md h-full bg-[var(--bg-primary)] border-l border-[var(--border)] overflow-y-auto shadow-xl"
            onClick={(e) => e.stopPropagation()}
          >
            <div className="sticky top-0 flex items-center justify-between px-4 py-3 border-b border-[var(--border)] bg-[var(--bg-primary)] z-10">
              <span className="text-sm font-semibold flex items-center gap-1.5">
                <Activity size={15} className="text-[var(--brand)]" />
                Execution Trace
              </span>
              <button
                className="p-1 rounded hover:bg-[var(--bg-tertiary)]"
                onClick={() => setOpen(false)}
              >
                <X size={15} className="text-[var(--text-tertiary)]" />
              </button>
            </div>
            <div className="p-3">
              <ExecutionTreePanel sessionId={sessionId} />
            </div>
          </div>
        </div>
      )}
    </>
  );
}
export default ChatPanel;

const VisibleMessage = memo(function VisibleMessage({
  item,
  sessionId,
  onVisibleImage,
  msgProps,
}: {
  item: ChatMessage | ChatMessage[];
  sessionId?: string | null;
  onVisibleImage?: (id: number, sessionId: string) => void;
  msgProps: React.ComponentProps<typeof MessageItem>;
}) {
  const ref = useRef<HTMLDivElement>(null);
  const ids = Array.isArray(item)
    ? item.filter((m) => m.lazy_images && m.db_message_id).map((m) => m.db_message_id!).join(",")
    : item.lazy_images && item.db_message_id ? String(item.db_message_id) : "";
  useEffect(() => {
    const element = ref.current;
    if (!element || !ids || !sessionId || !onVisibleImage) return;
    const request = () => ids.split(",").map(Number).forEach((id) => onVisibleImage(id, sessionId));
    if (typeof IntersectionObserver === "undefined") { request(); return; }
    const observer = new IntersectionObserver((changes) => {
      if (changes.some((change) => change.isIntersecting)) request();
    }, { root: element.closest(".chat-scroll"), rootMargin: "0px" });
    observer.observe(element);
    return () => observer.disconnect();
  }, [ids, sessionId, onVisibleImage]);
  return <div ref={ref}><MessageItem {...msgProps} /></div>;
});
