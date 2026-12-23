import { voicePreferences } from '../lib/voiceQuestion';
import { useState, useEffect, useRef, useMemo } from "react";
import {
  Plus,
  Trash2,
  Eye,
  EyeOff,
  ChevronLeft,
  ChevronDown,
  ChevronRight,
  Search,
  Plug,
  Clock,
  Settings as SettingsIcon,
  GitBranch,
  MessageSquare,
  X as XIcon,
  ListTodo,
  Mail,
  Zap,
  BarChart3,
  Bell,
  Inbox,
  Sparkles,
  Loader2,
  Pin,
  PinOff,
  Pencil,
  Archive,
  ArchiveRestore,
  Copy,
  MoreHorizontal,
  Check,
} from "lucide-react";
import { useTranslation } from "react-i18next";
import { Session, SessionUpdate, SearchResult, listSessions, searchSessions } from "../api/sessions";
import { AgentMonitorInfo } from "../api/monitor";
import { sessionStamp } from "../lib/sessionStamp";
import { groupSessions, sessionGroupKeys, type SessionGroupKey } from "./sessionGroups";
import { Button, EmptyState, ConfirmDialog } from "./ui";
import FloatingMenu from "./ui/FloatingMenu";
import { cn } from "../lib/cn";

interface Props {
  sessions: Session[];
  activeId: string | null;
  onSelect: (session: Session) => void;
  onNew: () => void;
  onDelete: (sessionId: string) => void;
  onToggleHistorySearchable: (session: Session) => void;
  /** Rename / pin / archive — the parent applies the patch and refreshes its list. */
  onUpdateSession: (session: Session, patch: SessionUpdate) => Promise<void>;
  /** Duplicate a session (active branch history included). */
  onDuplicateSession: (session: Session) => Promise<void>;
  onOpenProviders: () => void;
  onOpenMcpServers: () => void;
  onOpenScheduledTasks: () => void;
  onOpenTasks: () => void;
  onOpenEmail: () => void;
  onOpenSkills: () => void;
  onQuickAction?: (action: "digest" | "remind" | "inbox") => void;
  mobileOpen?: boolean;
  onMobileClose?: () => void;
  workspace?: string;
  activeMonitors?: AgentMonitorInfo[];
}

export default function SessionList({
  sessions,
  activeId,
  onSelect,
  onNew,
  onDelete,
  onToggleHistorySearchable,
  onUpdateSession,
  onDuplicateSession,
  onOpenProviders,
  onOpenMcpServers,
  onOpenScheduledTasks,
  onOpenTasks,
  onOpenEmail,
  onOpenSkills,
  onQuickAction,
  mobileOpen = false,
  onMobileClose,
  workspace,
  activeMonitors = [],
}: Props) {
  const { t } = useTranslation();
  const stamp = (value: string | null) => sessionStamp(value, t("session.yesterday"));
  const [collapsed, setCollapsed] = useState(false);
  const [dayNow, setDayNow] = useState(() => new Date());
  const [collapsedGroups, setCollapsedGroups] = useState<SessionGroupKey[]>(() => {
    try {
      const stored = JSON.parse(localStorage.getItem("session-list-collapsed-groups") || "[]");
      return Array.isArray(stored) ? stored.filter((key): key is SessionGroupKey => sessionGroupKeys.includes(key)) : [];
    } catch { return []; }
  });
  useEffect(() => {
    try { localStorage.setItem("session-list-collapsed-groups", JSON.stringify(collapsedGroups)); } catch { /* storage unavailable */ }
  }, [collapsedGroups]);
  useEffect(() => {
    let timer: ReturnType<typeof setTimeout>;
    const refresh = () => {
      const now = new Date();
      setDayNow(now);
      const next = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1);
      clearTimeout(timer);
      timer = setTimeout(refresh, next.getTime() - now.getTime() + 50);
    };
    refresh();
    document.addEventListener("visibilitychange", refresh);
    window.addEventListener("focus", refresh);
    return () => { clearTimeout(timer); document.removeEventListener("visibilitychange", refresh); window.removeEventListener("focus", refresh); };
  }, []);
  const [query, setQuery] = useState("");
  const [searchResults, setSearchResults] = useState<SearchResult[] | null>(null);
  const [searchLoading, setSearchLoading] = useState(false);
  const [deleteTarget, setDeleteTarget] = useState<Session | null>(null);
  const [quickMenuOpen, setQuickMenuOpen] = useState(false);
  const quickMenuRef = useRef<HTMLDivElement>(null);
  const quickMenuPanelRef = useRef<HTMLDivElement>(null);

  // Per-row "..." menu (one open at a time; anchored to the hovered row's button).
  const [menuSession, setMenuSession] = useState<Session | null>(null);
  const [menuAnchor, setMenuAnchor] = useState<HTMLElement | null>(null);
  const menuAnchorRef = useRef<HTMLElement | null>(null);
  const menuPanelRef = useRef<HTMLDivElement>(null);
  const [busyId, setBusyId] = useState<string | null>(null);

  // Inline rename: the session being renamed and the draft text.
  const [renaming, setRenaming] = useState<Session | null>(null);
  const [renameDraft, setRenameDraft] = useState("");
  const renameInputRef = useRef<HTMLInputElement>(null);
  const renameComposingRef = useRef(false);
  const searchSeqRef = useRef(0);

  // Archived sessions are loaded on demand when the user expands the section.
  const [showArchived, setShowArchived] = useState(false);
  const [archivedSessions, setArchivedSessions] = useState<Session[]>([]);
  const [archivedLoading, setArchivedLoading] = useState(false);

  // Set of session_ids that are currently running
  const runningIds = useMemo(() => {
    const ids = new Set<string>();
    for (const m of activeMonitors) {
      if (m.status === "running") ids.add(m.session_id);
    }
    return ids;
  }, [activeMonitors]);

  // Auto-close mobile drawer when a session is selected
  useEffect(() => {
    if (mobileOpen && onMobileClose) {
      const handler = (e: KeyboardEvent) => {
        if (e.key === "Escape") onMobileClose();
      };
      window.addEventListener("keydown", handler);
      return () => window.removeEventListener("keydown", handler);
    }
  }, [mobileOpen, onMobileClose]);

  // Close quick menu when the mobile drawer hides this list (portal menu would
  // otherwise keep floating above the page like the old clipped absolute menu)
  useEffect(() => {
    if (!mobileOpen) {
      setQuickMenuOpen(false);
      setMenuSession(null);
    }
  }, [mobileOpen]);

  // Close the row "..." menu on outside click / Escape (portal menu needs the panel ref)
  useEffect(() => {
    if (!menuSession) return;
    const handler = (e: MouseEvent) => {
      if (menuAnchorRef.current && !menuAnchorRef.current.contains(e.target as Node)
        && menuPanelRef.current && !menuPanelRef.current.contains(e.target as Node)) {
        setMenuSession(null);
      }
    };
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") setMenuSession(null);
    };
    document.addEventListener("mousedown", handler);
    document.addEventListener("keydown", onKey);
    return () => {
      document.removeEventListener("mousedown", handler);
      document.removeEventListener("keydown", onKey);
    };
  }, [menuSession]);

  useEffect(() => {
    if (renaming) {
      renameInputRef.current?.focus();
      renameInputRef.current?.select();
    }
  }, [renaming]);

  // Workspace changes invalidate the cached archived list.
  useEffect(() => {
    setArchivedSessions([]);
    setShowArchived(false);
  }, [workspace]);

  // Close quick menu on outside click
  useEffect(() => {
    if (!quickMenuOpen) return;
    const handler = (e: MouseEvent) => {
      if (quickMenuRef.current && !quickMenuRef.current.contains(e.target as Node)
        && quickMenuPanelRef.current && !quickMenuPanelRef.current.contains(e.target as Node)) {
        setQuickMenuOpen(false);
      }
    };
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") setQuickMenuOpen(false);
    };
    document.addEventListener("mousedown", handler);
    document.addEventListener("keydown", onKey);
    return () => {
      document.removeEventListener("mousedown", handler);
      document.removeEventListener("keydown", onKey);
    };
  }, [quickMenuOpen]);

  // ── Debounced full-text search via API ────────────────
  useEffect(() => {
    const trimmed = query.trim();
    if (!trimmed) {
      ++searchSeqRef.current;
      setSearchResults(null);
      setSearchLoading(false);
      return;
    }
    const seq = ++searchSeqRef.current;
    setSearchResults(null);
    setSearchLoading(true);
    const timer = setTimeout(async () => {
      try {
        const results = await searchSessions(trimmed, workspace);
        if (seq !== searchSeqRef.current) return;
        setSearchResults(results);
      } catch {
        if (seq !== searchSeqRef.current) return;
        setSearchResults([]);
      } finally {
        if (seq === searchSeqRef.current) setSearchLoading(false);
      }
    }, 300);
    return () => {
      clearTimeout(timer);
      if (seq === searchSeqRef.current) ++searchSeqRef.current;
    };
  }, [query, workspace]);

  const filtered = useMemo(() => query.trim()
    ? sessions.filter((s) =>
        (s.title || "").toLowerCase().includes(query.toLowerCase()),
      )
    : sessions, [sessions, query]);

  const [groupVoice, setGroupVoice] = useState(() => voicePreferences().group);
  const [showVoice, setShowVoice] = useState(false);
  useEffect(() => {
    const reload = () => setGroupVoice(voicePreferences().group);
    window.addEventListener('voice-settings-changed', reload);
    return () => window.removeEventListener('voice-settings-changed', reload);
  }, []);
  const grouped = groupVoice && !query.trim();
  const { voiceRows, regularRows } = useMemo(() => {
    const voiceRows: Session[] = [];
    if (!grouped) return { voiceRows, regularRows: filtered };
    const regularRows: Session[] = [];
    for (const session of filtered) {
      (session.source === 'voice' && !session.pinned ? voiceRows : regularRows).push(session);
    }
    return { voiceRows, regularRows };
  }, [grouped, filtered]);
  const timeGroups = useMemo(() => groupSessions(regularRows, dayNow), [regularRows, dayNow]);
  const handleSelect = (s: Session) => {
    onSelect(s);
    if (onMobileClose) onMobileClose();
  };

  const handleNew = () => {
    onNew();
    if (onMobileClose) onMobileClose();
  };

  const handleDelete = () => {
    if (deleteTarget) {
      const targetId = deleteTarget.session_id;
      onDelete(targetId);
      setArchivedSessions((prev) => prev.filter((s) => s.session_id !== targetId));
    }
    setDeleteTarget(null);
  };

  const openRowMenu = (s: Session, anchor: HTMLElement) => {
    menuAnchorRef.current = anchor;
    setMenuAnchor(anchor);
    setMenuSession((cur) => (cur?.session_id === s.session_id ? null : s));
  };

  const applyPatch = async (s: Session, patch: SessionUpdate) => {
    setMenuSession(null);
    setBusyId(s.session_id);
    try {
      await onUpdateSession(s, patch);
    } finally {
      setBusyId(null);
    }
  };

  const startRename = (s: Session) => {
    setMenuSession(null);
    setRenameDraft(s.title || "");
    setRenaming(s);
  };

  const commitRename = async () => {
    const s = renaming;
    if (!s) return;
    const next = renameDraft.trim();
    setRenaming(null);
    if (!next || next === s.title) return;
    await applyPatch(s, { title: next });
  };

  const cancelRename = () => setRenaming(null);

  const handleDuplicate = async (s: Session) => {
    setMenuSession(null);
    setBusyId(s.session_id);
    try {
      await onDuplicateSession(s);
    } finally {
      setBusyId(null);
    }
  };

  const toggleArchivedSection = async () => {
    const next = !showArchived;
    setShowArchived(next);
    if (!next) return;
    setArchivedLoading(true);
    try {
      const all = await listSessions(workspace, false, undefined, true);
      setArchivedSessions(all.filter((s) => s.archived));
    } catch {
      setArchivedSessions([]);
    } finally {
      setArchivedLoading(false);
    }
  };

  const unarchive = async (s: Session) => {
    await applyPatch(s, { archived: false });
    setArchivedSessions((prev) => prev.filter((item) => item.session_id !== s.session_id));
  };

  if (collapsed) {
    const ToolButton = ({
      onClick,
      icon,
      title,
    }: {
      onClick: () => void;
      icon: React.ReactNode;
      title: string;
    }) => (
      <button
        onClick={onClick}
        title={title}
        className={cn(
          "p-2 rounded-lg transition-colors",
          "text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)]",
        )}
      >
        {icon}
      </button>
    );
    return (
      <div
        className="hidden md:flex flex-col items-center py-3 gap-1 border-r border-[var(--border)] bg-[var(--bg-secondary)] shrink-0"
        style={{ width: 56 }}
      >
        <button
          onClick={() => setCollapsed(false)}
          title={t("session.expandSidebar")}
          className="p-2 rounded-lg text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)] transition-colors"
        >
          <MessageSquare size={16} />
        </button>
        <Button
          size="icon"
          variant="brand"
          onClick={handleNew}
          title={`${t("session.newChat")} (⌘⇧N)`}
          className="my-1"
        >
          <Plus size={16} />
        </Button>
        <div className="flex-1" />
        <ToolButton onClick={onOpenSkills} icon={<Sparkles size={15} />} title="Skills" />
        <ToolButton onClick={onOpenMcpServers} icon={<Plug size={15} />} title={t("mcp.title")} />
        <ToolButton onClick={onOpenScheduledTasks} icon={<Clock size={15} />} title={t("scheduledTask.title")} />
        <ToolButton onClick={onOpenProviders} icon={<SettingsIcon size={15} />} title={t("provider.title")} />
      </div>
    );
  }

  const sidebar = (
    <div
      className={cn(
        "flex flex-col h-full bg-[var(--bg-secondary)] w-64 lg:w-72",
        "md:border-r md:border-[var(--border)] md:shrink-0",
      )}
    >
      {/* Mobile header */}
      <div className="md:hidden p-2.5 flex items-center gap-2 border-b border-[var(--border-subtle)]">
        <span className="text-sm font-semibold text-[var(--text-primary)] flex-1">
          {t("session.sessions")}
        </span>
        <Button
          size="icon"
          variant="brand"
          onClick={handleNew}
          title={`${t("session.newChat")} (⌘⇧N)`}
          aria-label={t("session.newChat")}
        >
          <Plus size={14} />
        </Button>
        <button
          onClick={onMobileClose}
          title={t("common.close")}
          aria-label={t("common.close")}
          className="p-1.5 rounded-lg text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)] transition-colors"
        >
          <XIcon size={14} />
        </button>
      </div>
      {/* Desktop header */}
      <div className="hidden md:flex px-3 py-2.5 items-center gap-2 border-b border-[var(--border-subtle)]">
        <span className="text-[13px] font-semibold tracking-[-0.01em] text-[var(--text-primary)] flex-1">
          {t("session.sessions")}
        </span>
        <Button
          size="xs"
          variant="outline"
          onClick={handleNew}
          title={`${t("session.newChat")} (⌘⇧N)`}
          className="h-7 px-2 bg-[var(--bg-elevated)] border-[var(--border)] text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)] shadow-[var(--shadow-sm)]"
        >
          <Plus size={13} />
          <span className="text-[11px]">{t("session.newChat")}</span>
        </Button>
        <button
          onClick={() => setCollapsed(true)}
          title={t("session.collapseSidebar")}
          className="p-1.5 rounded-lg text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)] transition-colors"
        >
          <ChevronLeft size={14} />
        </button>
      </div>

      {/* Search */}
      {(sessions.length > 2 || query.length > 0 || showArchived) && (
        <div className="px-2.5 py-2 border-b border-[var(--border-subtle)]">
          <div className="relative">
            {searchLoading ? (
              <Loader2
                size={13}
                className="absolute left-2.5 top-1/2 -translate-y-1/2 text-[var(--brand)] animate-spin"
              />
            ) : (
              <Search
                size={13}
                className="absolute left-2.5 top-1/2 -translate-y-1/2 text-[var(--text-tertiary)]"
              />
            )}
            <input
              value={query}
              onChange={(e) => setQuery(e.target.value)}
              placeholder={t("session.searchPlaceholder")}
              className="w-full h-8 pl-8 pr-6 text-xs rounded-lg bg-[var(--bg-primary)]/75 border border-[var(--border)] text-[var(--text-primary)] placeholder:text-[var(--text-tertiary)] focus:outline-none focus:border-[var(--border-strong)] focus:bg-[var(--bg-elevated)] transition-colors"
            />
            {query && (
              <button
                type="button"
                onClick={() => setQuery("")}
                aria-label={t("common.clear", "Clear")}
                className="absolute right-1.5 top-1/2 -translate-y-1/2 p-0.5 rounded text-[var(--text-tertiary)] hover:text-[var(--text-primary)]"
              >
                <XIcon size={12} />
              </button>
            )}
          </div>
        </div>
      )}

      {/* List */}
      <div className="flex-1 overflow-y-auto py-1.5">
        {searchResults !== null ? (
          /* ── Search results ── */
          searchResults.length === 0 ? (
            <div className="p-4 text-xs text-center text-[var(--text-tertiary)]">
              {t("common.noResults")}
            </div>
          ) : (
            searchResults.map((r) => {
              const isActive = activeId === r.session_id;
              return (
                <div
                  key={r.session_id}
                  onClick={() => {
                    const session = sessions.find((s) => s.session_id === r.session_id);
                    if (session) {
                      handleSelect(session);
                    } else {
                      // Session not in current list — construct minimal object
                      handleSelect({
                        session_id: r.session_id,
                        title: r.title || "",
                        workspace: workspace || "",
                        model: "",
                        provider: "",
                        agent: "default",
                        active_branch: "main",
                        prompt_locale: "",
                        history_searchable: true,
                        pinned: false,
                        archived: false,
                        title_source: "",
                        created_at: null,
                        updated_at: r.updated_at,
                      });
                    }
                  }}
                  className={cn(
                    "group relative mx-2 my-0.5 px-2.5 py-2 rounded-lg cursor-pointer transition-all border",
                    isActive
                      ? "bg-[var(--bg-elevated)] border-[var(--border-subtle)] shadow-[var(--shadow-sm)]"
                      : "border-transparent hover:bg-[var(--bg-tertiary)]/65",
                  )}
                >
                  <div className="min-w-0">
                    <div className="truncate text-sm text-[var(--text-primary)] flex items-center gap-1.5">
                      <span className="truncate">{r.title || `(${t("session.untitled")})`}</span>
                      <span className={cn(
                        "inline-flex items-center px-1 py-px rounded text-[9px] font-medium shrink-0",
                        r.role === "user" ? "bg-[var(--brand-bg)] text-[var(--brand)]" : "bg-[var(--accent-bg)] text-[var(--accent)]",
                      )}>
                        {r.role === "user" ? "问" : "答"}
                      </span>
                    </div>
                    {r.snippet && (
                      <div className="text-[11px] mt-0.5 text-[var(--text-tertiary)] leading-relaxed line-clamp-2">
                        {r.snippet}
                      </div>
                    )}
                    <div className="text-[10px] mt-0.5 text-[var(--text-tertiary)] font-mono">
                      {r.updated_at ? stamp(r.updated_at) : ""}
                    </div>
                  </div>
                </div>
              );
            })
          )
        ) : sessions.length === 0 ? (
          <EmptyState
            compact
            icon={<MessageSquare size={24} />}
            title={t("common.noResults")}
            description=""
          />
        ) : filtered.length === 0 ? (
          <div className="p-4 text-xs text-center text-[var(--text-tertiary)]">
            {t("common.noResults")}
          </div>
        ) : (
          [...(query.trim() ? regularRows : sessionGroupKeys.flatMap(key => timeGroups[key].length ? [key, ...(collapsedGroups.includes(key) ? [] : timeGroups[key])] : [])), ...(voiceRows.length ? [null] : []), ...(showVoice ? voiceRows : [])].map((s) => {
            if (typeof s === "string") {
              const isOpen = !collapsedGroups.includes(s);
              return <button key={s} type="button" aria-expanded={isOpen} onClick={() => setCollapsedGroups(prev => isOpen ? [...prev, s] : prev.filter(key => key !== s))}
                className="flex w-full items-center gap-2 px-3 py-2 text-xs text-[var(--text-secondary)] hover:bg-[var(--bg-tertiary)]">
                {isOpen ? <ChevronDown size={13}/> : <ChevronRight size={13}/>} {t(`session.group.${s}`)} · {timeGroups[s].length}
              </button>;
            }
            if (!s) return <button key="voice-group" aria-expanded={showVoice} onClick={() => setShowVoice(!showVoice)}
              className="flex w-full items-center gap-2 px-3 py-2 text-xs text-[var(--text-secondary)] hover:bg-[var(--bg-tertiary)]">
              {showVoice ? <ChevronDown size={13}/> : <ChevronRight size={13}/>}{t("session.group.voice")} · {voiceRows.length}
            </button>;
            const isActive = activeId === s.session_id;
            return (
              <div
                key={s.session_id}
                onClick={() => handleSelect(s)}
                className={cn(
                  "group relative mx-2 my-0.5 px-2.5 py-2 rounded-lg cursor-pointer transition-all border",
                  isActive
                    ? "bg-[var(--bg-elevated)] border-[var(--border-subtle)] shadow-[var(--shadow-sm)]"
                    : "border-transparent hover:bg-[var(--bg-tertiary)]/65",
                )}
              >
                {renaming?.session_id === s.session_id ? (
                  /* Inline rename: Enter/blur commits, Escape cancels. */
                  <div className="flex items-center gap-1" onClick={(e) => e.stopPropagation()}>
                    <input
                      ref={renameInputRef}
                      value={renameDraft}
                      onChange={(e) => setRenameDraft(e.target.value)}
                      onCompositionStart={() => { renameComposingRef.current = true; }}
                      onCompositionEnd={() => { renameComposingRef.current = false; }}
                      onKeyDown={(e) => {
                        if (e.nativeEvent.isComposing || renameComposingRef.current || e.nativeEvent.keyCode === 229) return;
                        if (e.key === "Enter") void commitRename();
                        else if (e.key === "Escape") cancelRename();
                      }}
                      onBlur={() => void commitRename()}
                      maxLength={200}
                      className="flex-1 min-w-0 px-1.5 py-0.5 text-sm rounded border border-[var(--brand)] bg-[var(--bg-primary)] text-[var(--text-primary)] outline-none"
                    />
                    <button
                      onMouseDown={(e) => e.preventDefault()}
                      onClick={() => void commitRename()}
                      title={t("common.save")}
                      className="shrink-0 p-1 rounded text-[var(--brand)] hover:bg-[var(--brand-bg)]"
                    >
                      <Check size={13} />
                    </button>
                    <button
                      onMouseDown={(e) => e.preventDefault()}
                      onClick={cancelRename}
                      title={t("common.cancel")}
                      className="shrink-0 p-1 rounded text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)]"
                    >
                      <XIcon size={13} />
                    </button>
                  </div>
                ) : (
                <div className="flex items-center justify-between gap-2">
                  <div className="min-w-0 flex-1">
                    <div
                      className={cn(
                        "truncate text-sm flex items-center gap-1.5",
                        isActive
                          ? "text-[var(--text-primary)] font-medium"
                          : "text-[var(--text-secondary)]",
                      )}
                    >
                      {busyId === s.session_id ? (
                        <Loader2 size={11} className="shrink-0 animate-spin text-[var(--text-tertiary)]" />
                      ) : runningIds.has(s.session_id) ? (
                        <span
                          className="inline-block w-1.5 h-1.5 rounded-full shrink-0 animate-pulse"
                          style={{ background: "var(--success)" }}
                          title="运行中"
                        />
                      ) : null}
                      {s.pinned && (
                        <Pin size={11} className="shrink-0 text-[var(--brand)]" />
                      )}
                      <span className="truncate" onDoubleClick={(e) => { e.stopPropagation(); startRename(s); }}>
                        {s.source === 'voice' && s.voice_app && `${s.voice_app.split('.').pop()} · `}
                        {s.title || `(${t("session.untitled")})`}
                      </span>
                      {/* The toggle lives in the "..." menu; keep a small always-on
                          marker so a restricted session is still recognisable. */}
                      {!s.history_searchable && (
                        <EyeOff
                          size={11}
                          className="shrink-0 text-[var(--warning)]"
                          aria-label={t("session.historySearchOff")}
                        >
                          <title>{t("session.historySearchOff")}</title>
                        </EyeOff>
                      )}
                      {s.active_branch && s.active_branch !== "main" && (
                        <span className="inline-flex items-center gap-0.5 text-[9px] px-1 py-px rounded font-mono bg-[var(--warning-bg)] text-[var(--warning)] shrink-0">
                          <GitBranch size={9} />
                          {s.active_branch}
                        </span>
                      )}
                    </div>
                    <div title={s.updated_at || undefined} className="text-[11px] mt-0.5 text-[var(--text-tertiary)] tabular-nums">
                      {stamp(s.updated_at)}
                    </div>
                  </div>
                  <div className="flex items-center gap-0.5">
                    <button
                      onClick={(e) => {
                        e.stopPropagation();
                        openRowMenu(s, e.currentTarget);
                      }}
                      title={t("common.more")}
                      className={cn(
                        "shrink-0 p-1 rounded transition-all",
                        menuSession?.session_id === s.session_id
                          ? "opacity-100 text-[var(--text-primary)] bg-[var(--bg-tertiary)]"
                          : "opacity-100 md:opacity-0 md:group-hover:opacity-100 focus-visible:opacity-100 text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)]",
                      )}
                    >
                      <MoreHorizontal size={13} />
                    </button>
                  </div>
                </div>
                )}
              </div>
            );
          })
        )}
        {menuSession && menuAnchor && (
          <FloatingMenu
            open
            anchorRef={menuAnchorRef}
            menuRef={menuPanelRef}
            placement="bottom-end"
            gap={4}
            className="w-44 rounded-lg border border-[var(--border)] bg-[var(--bg-elevated)] shadow-[var(--shadow-lg)] py-1 animate-scale-in"
          >
            <MenuItem icon={<Pencil size={13} />} label={t("session.rename")} onClick={() => startRename(menuSession)} />
            <MenuItem
              icon={menuSession.pinned ? <PinOff size={13} /> : <Pin size={13} />}
              label={menuSession.pinned ? t("session.unpin") : t("session.pin")}
              onClick={() => void applyPatch(menuSession, { pinned: !menuSession.pinned })}
            />
            <MenuItem
              icon={menuSession.archived ? <ArchiveRestore size={13} /> : <Archive size={13} />}
              label={menuSession.archived ? t("session.unarchive") : t("session.archive")}
              onClick={() => void applyPatch(menuSession, { archived: !menuSession.archived })}
            />
            <MenuItem icon={<Copy size={13} />} label={t("session.duplicate")} onClick={() => void handleDuplicate(menuSession)} />
            <MenuItem
              icon={menuSession.history_searchable ? <Eye size={13} /> : <EyeOff size={13} />}
              label={menuSession.history_searchable ? t("session.historySearchOn") : t("session.historySearchOff")}
              onClick={() => { setMenuSession(null); onToggleHistorySearchable(menuSession); }}
            />
            <div className="my-1 border-t border-[var(--border-subtle)]" />
            <MenuItem
              icon={<Trash2 size={13} />}
              label={t("session.deleteSession")}
              danger
              onClick={() => { setMenuSession(null); setDeleteTarget(menuSession); }}
            />
          </FloatingMenu>
        )}
        {/* Archived sessions — collapsed by default; load on expand. */}
        <div className="border-t border-[var(--border-subtle)]">
          <button
            onClick={() => void toggleArchivedSection()}
            className="w-full flex items-center gap-1.5 px-3 py-1.5 text-[11px] text-[var(--text-tertiary)] hover:text-[var(--text-secondary)] hover:bg-[var(--bg-tertiary)]/60 transition-colors"
          >
            {showArchived ? <ChevronDown size={12} /> : <ChevronRight size={12} />}
            <Archive size={12} />
            {t("session.archivedSection")}
            {showArchived && archivedSessions.length > 0 && (
              <span className="ml-auto text-[10px] font-mono">{archivedSessions.length}</span>
            )}
          </button>
          {showArchived && (
            archivedLoading ? (
              <div className="px-3 py-2 text-[11px] text-[var(--text-tertiary)] flex items-center gap-1.5">
                <Loader2 size={11} className="animate-spin" /> {t("common.loading")}
              </div>
            ) : archivedSessions.length === 0 ? (
              <div className="px-3 py-2 text-[11px] text-[var(--text-tertiary)]">{t("session.noArchived")}</div>
            ) : (
              archivedSessions.map((s) => (
                <div
                  key={s.session_id}
                  onClick={() => handleSelect(s)}
                  className="group flex items-center justify-between gap-2 px-3 py-1.5 cursor-pointer border-l-2 border-l-transparent hover:bg-[var(--bg-tertiary)]/60 transition-colors"
                >
                  <div className="min-w-0 flex-1">
                    <div className={cn(
                      "truncate text-sm flex items-center gap-1.5",
                      activeId === s.session_id ? "text-[var(--text-primary)] font-medium" : "text-[var(--text-tertiary)]",
                    )}>
                      {s.pinned && <Pin size={11} className="shrink-0 text-[var(--brand)]" />}
                      <span className="truncate">{s.title || `(${t("session.untitled")})`}</span>
                    </div>
                    <div title={s.updated_at || undefined} className="text-[11px] mt-0.5 text-[var(--text-tertiary)] tabular-nums">
                      {stamp(s.updated_at)}
                    </div>
                  </div>
                  {/* Archived rows: restore or delete only — no pin/rename here. */}
                  <div className="flex items-center gap-0.5">
                    <button
                      onClick={(e) => { e.stopPropagation(); void unarchive(s); }}
                      title={t("session.unarchive")}
                      className="shrink-0 p-1 rounded text-[var(--text-tertiary)] hover:text-[var(--brand)] hover:bg-[var(--bg-tertiary)]"
                    >
                      <ArchiveRestore size={12} />
                    </button>
                    <button
                      onClick={(e) => { e.stopPropagation(); setDeleteTarget(s); }}
                      title={t("session.deleteSession")}
                      className="shrink-0 p-1 rounded text-[var(--text-tertiary)] hover:text-[var(--danger)] hover:bg-[var(--danger-bg)]"
                    >
                      <Trash2 size={12} />
                    </button>
                  </div>
                </div>
              ))
            )
          )}
        </div>
      </div>

      {/* Footer toolbar */}
      <div className="px-3 py-2 border-t border-[var(--border-subtle)] flex items-center relative">
        {/* Quick action trigger */}
        {onQuickAction && (
          <div ref={quickMenuRef} className="relative">
            <button
              onClick={() => setQuickMenuOpen((v) => !v)}
              className={cn(
                "p-1.5 rounded-lg transition-colors",
                quickMenuOpen
                  ? "text-[var(--brand)] bg-[var(--brand-bg)]"
                  : "text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)]",
              )}
              title={t("quickAction.title", "Quick actions")}
            >
              <Zap size={15} />
            </button>
            {quickMenuOpen && (
              <FloatingMenu
                open={quickMenuOpen}
                anchorRef={quickMenuRef}
                menuRef={quickMenuPanelRef}
                placement="top-start"
                gap={4}
                className="w-40 rounded-lg border border-[var(--border)] bg-[var(--bg-elevated)] shadow-[var(--shadow-lg)] py-1 animate-scale-in"
              >
                <button
                  onClick={() => { onQuickAction("digest"); setQuickMenuOpen(false); }}
                  className="w-full flex items-center gap-2 px-3 py-2 text-xs text-[var(--text-secondary)] hover:bg-[var(--bg-tertiary)] hover:text-[var(--text-primary)] transition-colors"
                >
                  <BarChart3 size={13} className="text-[var(--brand)]" />
                  {t("quickAction.digest")}
                </button>
                <button
                  onClick={() => { onQuickAction("remind"); setQuickMenuOpen(false); }}
                  className="w-full flex items-center gap-2 px-3 py-2 text-xs text-[var(--text-secondary)] hover:bg-[var(--bg-tertiary)] hover:text-[var(--text-primary)] transition-colors"
                >
                  <Bell size={13} className="text-[var(--warning)]" />
                  {t("quickAction.remind")}
                </button>
                <button
                  onClick={() => { onQuickAction("inbox"); setQuickMenuOpen(false); }}
                  className="w-full flex items-center gap-2 px-3 py-2 text-xs text-[var(--text-secondary)] hover:bg-[var(--bg-tertiary)] hover:text-[var(--text-primary)] transition-colors"
                >
                  <Inbox size={13} className="text-[var(--accent)]" />
                  {t("quickAction.inbox")}
                </button>
              </FloatingMenu>
            )}
          </div>
        )}

        {/* Spacer */}
        <div className="flex-1" />

        {/* Tool icons — unified hover style */}
        <div className="flex items-center gap-0.5">
          <button
            onClick={onOpenTasks}
            title={t("task.title")}
            className="p-1.5 rounded-lg text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)] transition-colors"
          >
            <ListTodo size={15} />
          </button>
          <button
            onClick={onOpenEmail}
            title={t("email.title")}
            className="p-1.5 rounded-lg text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)] transition-colors"
          >
            <Mail size={15} />
          </button>
          <button
            onClick={onOpenMcpServers}
            title={t("mcp.title")}
            className="p-1.5 rounded-lg text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)] transition-colors"
          >
            <Plug size={15} />
          </button>
          <button
            onClick={onOpenSkills}
            title="Skills"
            className="p-1.5 rounded-lg text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)] transition-colors"
          >
            <Sparkles size={15} />
          </button>
          <button
            onClick={onOpenScheduledTasks}
            title={t("scheduledTask.title")}
            className="p-1.5 rounded-lg text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)] transition-colors"
          >
            <Clock size={15} />
          </button>
          <button
            onClick={onOpenProviders}
            title={t("provider.title")}
            className="p-1.5 rounded-lg text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)] transition-colors"
          >
            <SettingsIcon size={15} />
          </button>
        </div>
      </div>

      <ConfirmDialog
        open={!!deleteTarget}
        onOpenChange={(o) => !o && setDeleteTarget(null)}
        title={t("session.deleteConfirm", { title: deleteTarget?.title || t("session.untitled") })}
        description=""
        confirmText={t("common.delete")}
        tone="danger"
        onConfirm={handleDelete}
      />
    </div>
  );

  return (
    <>
      {!mobileOpen && (
        <div className="hidden md:contents">{sidebar}</div>
      )}
      {mobileOpen && (
        <>
          <div
            className="md:hidden fixed inset-0 z-40 bg-[var(--bg-overlay)] backdrop-blur-sm animate-fade-in"
            onClick={onMobileClose}
          />
          <div className="md:hidden fixed top-0 left-0 bottom-0 z-50 w-72 max-w-[85vw] animate-slide-up shadow-[var(--shadow-lg)]">
            {sidebar}
          </div>
        </>
      )}
    </>
  );
}

/** One entry in the per-row "..." menu. */
function MenuItem({
  icon,
  label,
  onClick,
  danger,
}: {
  icon: React.ReactNode;
  label: string;
  onClick: () => void;
  danger?: boolean;
}) {
  return (
    <button
      onClick={onClick}
      className={cn(
        "w-full flex items-center gap-2 px-3 py-1.5 text-xs transition-colors text-left",
        danger
          ? "text-[var(--danger)] hover:bg-[var(--danger-bg)]"
          : "text-[var(--text-secondary)] hover:bg-[var(--bg-tertiary)] hover:text-[var(--text-primary)]",
      )}
    >
      <span className="shrink-0">{icon}</span>
      {label}
    </button>
  );
}
