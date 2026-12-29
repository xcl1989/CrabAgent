import * as Dialog from "@radix-ui/react-dialog";
import { useCallback, useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import { useTranslation } from "react-i18next";
import {
  Brain,
  Calendar,
  Clock,
  Coins,
  FolderGit2,
  FolderOpen,
  LayoutDashboard,
  ListTodo,
  MessageSquare,
  Moon,
  PanelTop,
  Plug,
  Plus,
  Search,
  Settings,
  Sparkles,
  Sun,
  Users,
} from "lucide-react";
import type { PageId } from "../App";
import { useTheme } from "../lib/theme";
import { cn } from "../lib/cn";
import { listSessions, listWorkspaces, searchSessions, type SearchResult, type Session, type WorkspaceInfo } from "../api/sessions";

export type CommandPaletteAction =
  | { type: "new_chat" }
  | { type: "open_providers" }
  | { type: "open_mcp" }
  | { type: "open_skills" }
  | { type: "open_tasks" }
  | { type: "open_scheduled" }
  | { type: "switch_workspace"; workspace: string }
  | { type: "open_session"; sessionId: string };

interface PaletteItem {
  id: string;
  section: string;
  label: string;
  hint?: string;
  snippet?: string;
  keywords?: string;
  icon: ReactNode;
  run: () => void;
}

interface Props {
  open: boolean;
  workspace?: string;
  onClose: () => void;
  onNavigate: (page: PageId) => void;
  onAction: (action: CommandPaletteAction) => void;
}

function workspaceBasename(ws: string): string {
  return ws.split("/").filter(Boolean).pop() || ws;
}

export function CommandPalette({ open, workspace, onClose, onNavigate, onAction }: Props) {
  const { t, i18n } = useTranslation();
  const [scope, setScope] = useState<"current" | "all">(workspace ? "current" : "all");
  const searchWorkspace = scope === "current" ? workspace : undefined;
  const isChinese = i18n?.language?.toLowerCase().startsWith("zh");
  const { theme, toggleTheme } = useTheme();
  const [query, setQuery] = useState("");
  const [activeIndex, setActiveIndex] = useState(0);
  const [workspaces, setWorkspaces] = useState<WorkspaceInfo[]>([]);
  const [sessions, setSessions] = useState<Session[]>([]);
  const inputRef = useRef<HTMLInputElement>(null);
  const listRef = useRef<HTMLDivElement>(null);
  const priorFocus = useRef<HTMLElement | null>(null);
  const composingRef = useRef(false);

  const term = query.trim();
  const [history, setHistory] = useState<{ term: string; workspace?: string; hits: SearchResult[]; failed?: boolean } | null>(null);
  const historyMatches = history?.term === term && history?.workspace === searchWorkspace;
  const searching = Boolean(term && !historyMatches);

  useEffect(() => {
    setScope(workspace ? "current" : "all");
    setHistory(null);
  }, [workspace, open]);

  useEffect(() => {
    if (!open || !term) {
      setHistory(null);
      return;
    }
    setHistory(null);
    let stale = false;
    const timer = window.setTimeout(async () => {
      try {
        const hits = await searchSessions(term, searchWorkspace);
        if (!stale) setHistory({ term, workspace: searchWorkspace, hits });
      } catch {
        if (!stale) setHistory({ term, workspace: searchWorkspace, hits: [], failed: true });
      }
    }, 200);
    return () => {
      stale = true;
      window.clearTimeout(timer);
    };
  }, [open, term, searchWorkspace]);

  // Load recent workspaces & sessions lazily whenever the palette opens.
  useEffect(() => {
    if (!open) return;
    setQuery("");
    setActiveIndex(0);
    composingRef.current = false;
    let cancelled = false;
    listWorkspaces()
      .then((ws) => { if (!cancelled) setWorkspaces(ws.filter((w) => !w.hidden)); })
      .catch(() => {});
    return () => { cancelled = true; };
  }, [open]);

  useEffect(() => {
    setSessions([]);
    if (!open) return;
    let cancelled = false;
    listSessions(searchWorkspace)
      .then((list) => { if (!cancelled) setSessions(list.filter((s) => s.history_searchable !== false).slice(0, 25)); })
      .catch(() => {});
    return () => {
      cancelled = true;
    };
  }, [open, searchWorkspace]);

  const exec = useCallback(
    (fn: () => void) => {
      onClose();
      fn();
    },
    [onClose],
  );

  const allItems = useMemo<PaletteItem[]>(() => {
    const quick: PaletteItem[] = [
      {
        id: "act:new-chat",
        section: t("commandPalette.quickActions", "快捷操作"),
        label: t("session.newChat", "新建会话"),
        hint: "⌘⇧N",
        keywords: "new chat thread conversation 新建 对话 会话",
        icon: <Plus size={14} />,
        run: () => exec(() => { onNavigate("chat"); onAction({ type: "new_chat" }); }),
      },
      {
        id: "act:theme",
        section: t("commandPalette.quickActions", "快捷操作"),
        label: theme === "dark" ? t("nav.switchToLight", "切换浅色模式") : t("nav.switchToDark", "切换深色模式"),
        keywords: "theme dark light 主题 浅色 深色 外观",
        icon: theme === "dark" ? <Sun size={14} /> : <Moon size={14} />,
        run: () => exec(() => toggleTheme()),
      },
      {
        id: "act:providers",
        section: t("commandPalette.quickActions", "快捷操作"),
        label: t("provider.title", "模型供应商"),
        keywords: "provider llm api key model 供应商 模型",
        icon: <Settings size={14} />,
        run: () => exec(() => { onNavigate("chat"); onAction({ type: "open_providers" }); }),
      },
      {
        id: "act:mcp",
        section: t("commandPalette.quickActions", "快捷操作"),
        label: t("mcp.title", "MCP 服务器"),
        keywords: "mcp server tools 插件 服务器",
        icon: <Plug size={14} />,
        run: () => exec(() => { onNavigate("chat"); onAction({ type: "open_mcp" }); }),
      },
      {
        id: "act:skills",
        section: t("commandPalette.quickActions", "快捷操作"),
        label: "Skills",
        keywords: "skills 技能 插件",
        icon: <Sparkles size={14} />,
        run: () => exec(() => { onNavigate("chat"); onAction({ type: "open_skills" }); }),
      },
      {
        id: "act:tasks",
        section: t("commandPalette.quickActions", "快捷操作"),
        label: t("task.title", "任务面板"),
        keywords: "tasks todo 任务",
        icon: <ListTodo size={14} />,
        run: () => exec(() => { onNavigate("chat"); onAction({ type: "open_tasks" }); }),
      },
      {
        id: "act:scheduled",
        section: t("commandPalette.quickActions", "快捷操作"),
        label: t("scheduledTask.title", "定时任务"),
        keywords: "schedule cron 定时 任务",
        icon: <Clock size={14} />,
        run: () => exec(() => { onNavigate("chat"); onAction({ type: "open_scheduled" }); }),
      },
    ];

    const nav: PaletteItem[] = [
      { id: "nav:chat", section: t("commandPalette.navigation", "页面导航"), label: t("nav.chat"), keywords: "chat 对话", icon: <MessageSquare size={14} />, run: () => exec(() => onNavigate("chat")) },
      { id: "nav:apps", section: t("commandPalette.navigation", "页面导航"), label: t("nav.apps"), keywords: "apps workbench dashboard 工作台 看板", icon: <LayoutDashboard size={14} />, run: () => exec(() => onNavigate("apps")) },
      { id: "nav:browser", section: t("commandPalette.navigation", "页面导航"), label: t("nav.browser"), keywords: "browser 协作浏览器", icon: <PanelTop size={14} />, run: () => exec(() => onNavigate("browser")) },
      { id: "nav:agents", section: t("commandPalette.navigation", "页面导航"), label: t("nav.agents"), keywords: "agents 智能体", icon: <Users size={14} />, run: () => exec(() => onNavigate("agents")) },
      { id: "nav:memory", section: t("commandPalette.navigation", "页面导航"), label: t("nav.memory"), keywords: "memory 记忆", icon: <Brain size={14} />, run: () => exec(() => onNavigate("memory")) },
      { id: "nav:calendar", section: t("commandPalette.navigation", "页面导航"), label: t("nav.calendar"), keywords: "calendar 日历", icon: <Calendar size={14} />, run: () => exec(() => onNavigate("calendar")) },
      { id: "nav:collaboration", section: t("commandPalette.navigation", "页面导航"), label: t("nav.collaboration"), keywords: "collaboration 协作 git", icon: <FolderGit2 size={14} />, run: () => exec(() => onNavigate("collaboration")) },
      { id: "nav:usage", section: t("commandPalette.navigation", "页面导航"), label: t("nav.usage"), keywords: "usage tokens 用量 统计", icon: <Coins size={14} />, run: () => exec(() => onNavigate("usage")) },
      { id: "nav:settings", section: t("commandPalette.navigation", "页面导航"), label: t("nav.settings"), keywords: "settings 设置 偏好", icon: <Settings size={14} />, run: () => exec(() => onNavigate("settings")) },
    ];

    const wsItems: PaletteItem[] = workspaces.map((ws) => ({
      id: `ws:${ws.workspace}`,
      section: t("commandPalette.workspaces", "切换工作区"),
      label: workspaceBasename(ws.workspace),
      hint: `${ws.session_count}`,
      keywords: `${ws.workspace} workspace folder project 工作区 目录`,
      icon: <FolderOpen size={14} />,
      run: () => exec(() => {
        onNavigate("chat");
        onAction({ type: "switch_workspace", workspace: ws.workspace });
      }),
    }));

    const sessionItems: PaletteItem[] = sessions.filter((s) => !searchWorkspace || s.workspace === searchWorkspace).map((s) => ({
      id: `sess:${s.session_id}`,
      section: t("commandPalette.sessions", "近期会话"),
      label: s.title || `(${t("session.untitled", "未命名")})`,
      hint: s.workspace ? workspaceBasename(s.workspace) : undefined,
      keywords: `${s.title} ${s.workspace} session thread 会话`,
      icon: <MessageSquare size={14} />,
      run: () => exec(() => {
        onNavigate("chat");
        onAction({ type: "open_session", sessionId: s.session_id });
      }),
    }));

    return [...quick, ...nav, ...wsItems, ...sessionItems];
  }, [t, theme, toggleTheme, workspaces, sessions, searchWorkspace, exec, onNavigate, onAction]);

  const filtered = useMemo(() => {
    const q = query.trim().toLowerCase();
    if (!q) {
      // Keep default unfiltered list crisp & scannable (top quick actions + nav + up to 5 workspaces + 6 sessions)
      return allItems.filter((item) => {
        if (item.id.startsWith("ws:")) return workspaces.findIndex((w) => `ws:${w.workspace}` === item.id) < 5;
        if (item.id.startsWith("sess:")) return sessions.findIndex((s) => `sess:${s.session_id}` === item.id) < 6;
        return true;
      });
    }
    const tokens = q.split(/\s+/).filter(Boolean);
    const local = allItems.filter((item) => {
      const hay = `${item.label} ${item.hint || ""} ${item.keywords || ""} ${item.section}`.toLowerCase();
      return tokens.every((tok) => hay.includes(tok));
    });
    if (!historyMatches || !history) return local;
    // Append asynchronous results so the selected command never changes under Enter.
    const seen = new Set(local.map((item) => item.id));
    const snippets = new Map(history.hits.map((hit) => [`sess:${hit.session_id}`, hit.snippet]));
    const merged: PaletteItem[] = local.map((item) => ({ ...item, snippet: snippets.get(item.id) }));
    for (const hit of history.hits) {
      const id = `sess:${hit.session_id}`;
      if (seen.has(id)) continue;
      seen.add(id);
      merged.push({
        id,
        section: t("commandPalette.history"),
        label: hit.title || t("session.untitled"),
        snippet: hit.snippet,
        icon: <MessageSquare size={14} />,
        run: () => exec(() => {
          onNavigate("chat");
          onAction({ type: "open_session", sessionId: hit.session_id });
        }),
      });
    }
    return merged;
  }, [allItems, query, workspaces, sessions, history, historyMatches, t, exec, onNavigate, onAction]);

  useEffect(() => {
    setActiveIndex(0);
    if (listRef.current) listRef.current.scrollTop = 0;
  }, [query, searchWorkspace]);

  useEffect(() => {
    if (!open || !listRef.current) return;
    const activeEl = listRef.current.querySelector<HTMLElement>(`[data-palette-idx="${activeIndex}"]`);
    if (activeEl && typeof activeEl.scrollIntoView === "function") {
      activeEl.scrollIntoView({ block: "nearest" });
    }
  }, [open, activeIndex]);

  if (!open) return null;

  // Group filtered items preserving order
  const sections: { title: string; items: { item: PaletteItem; flatIndex: number }[] }[] = [];
  filtered.forEach((item, flatIndex) => {
    const last = sections[sections.length - 1];
    if (last && last.title === item.section) {
      last.items.push({ item, flatIndex });
    } else {
      sections.push({ title: item.section, items: [{ item, flatIndex }] });
    }
  });

  const handleKeyDown = (e: React.KeyboardEvent) => {
    if (e.defaultPrevented || e.nativeEvent.isComposing || composingRef.current || e.nativeEvent.keyCode === 229) return;
    if (e.key === "ArrowDown") {
      inputRef.current?.focus();
      e.preventDefault();
      if (filtered.length > 0) setActiveIndex((i) => (i + 1) % filtered.length);
    } else if (e.key === "ArrowUp") {
      inputRef.current?.focus();
      e.preventDefault();
      if (filtered.length > 0) setActiveIndex((i) => (i - 1 + filtered.length) % filtered.length);
    } else if (e.key === "Enter" && e.target === inputRef.current) {
      e.preventDefault();
      filtered[activeIndex]?.run();
    }
  };

  const searchStatus = searching ? t("commandPalette.searching")
    : term && historyMatches && history?.failed ? t("commandPalette.failed") : "";

  return (
    <Dialog.Root open={open} onOpenChange={(next) => { if (!next) onClose(); }}>
      <Dialog.Portal>
        <Dialog.Overlay className="fixed inset-0 z-50 bg-[var(--bg-overlay)] backdrop-blur-[2px] animate-fade-in" />
        <Dialog.Content
          aria-describedby={undefined}
          className="fixed inset-x-4 top-[14dvh] mx-auto z-50 flex flex-col max-h-[80dvh] max-w-[540px] rounded-2xl border border-[var(--border)] bg-[var(--bg-elevated)] shadow-[var(--shadow-xl)] overflow-hidden animate-scale-in"
          onOpenAutoFocus={(event) => {
            event.preventDefault();
            priorFocus.current = document.activeElement instanceof HTMLElement ? document.activeElement : null;
            inputRef.current?.focus();
          }}
          onCloseAutoFocus={(event) => {
            event.preventDefault();
            priorFocus.current?.focus({ preventScroll: true });
          }}
          onEscapeKeyDown={(event) => {
            if (event.isComposing || composingRef.current || event.keyCode === 229) event.preventDefault();
          }}
          onKeyDown={handleKeyDown}
        >
        <Dialog.Title className="sr-only">{t("commandPalette.open")}</Dialog.Title>
          {/* Search input */}
          <div className="flex items-center gap-2.5 px-4 h-12 border-b border-[var(--border-subtle)]">
            <Search size={15} className="text-[var(--text-tertiary)] shrink-0" />
            <input
              ref={inputRef}
              type="text"
              value={query}
              onChange={(e) => setQuery(e.target.value)}
              onCompositionStart={() => { composingRef.current = true; }}
              onCompositionEnd={() => { composingRef.current = false; }}
              placeholder={t("commandPalette.placeholder", "输入命令、页面、工作区或会话名称…")}
              aria-label={t("commandPalette.placeholder")}
              className="min-w-0 flex-1 bg-transparent text-sm text-[var(--text-primary)] placeholder:text-[var(--text-tertiary)] outline-none"
            />
            <kbd className="text-[10px] font-mono px-1.5 py-0.5 rounded bg-[var(--bg-tertiary)] text-[var(--text-tertiary)] border border-[var(--border-subtle)]">
              Esc
            </kbd>
          </div>

          <div role="group" aria-label={isChinese ? "会话搜索范围" : "Session search scope"} className="flex gap-1 px-4 py-2 border-b border-[var(--border-subtle)]">
            {(["current", "all"] as const).map((value) => (
              <button
                key={value}
                type="button"
                disabled={value === "current" && !workspace}
                aria-pressed={scope === value && (value !== "current" || Boolean(workspace))}
                onClick={() => setScope(value)}
                className={cn("rounded px-2 py-1 text-xs disabled:opacity-40", scope === value ? "bg-[var(--bg-tertiary)] text-[var(--text-primary)]" : "text-[var(--text-tertiary)]")}
              >
                {value === "current" ? (isChinese ? "当前工作区" : "Current workspace") : (isChinese ? "全部" : "All")}
              </button>
            ))}
          </div>

          {/* Grouped results */}
          <div ref={listRef} className="max-h-[360px] overflow-y-auto p-1.5">
            {sections.length === 0 ? (
              <div className="py-10 text-center text-xs text-[var(--text-tertiary)]">
                {searchStatus || t("common.noResults", "没有匹配结果")}
              </div>
            ) : (
              sections.map((section) => (
                <div key={section.title} className="mb-1.5 last:mb-0">
                  <div className="px-2.5 py-1 text-[11px] font-medium text-[var(--text-tertiary)]">
                    {section.title}
                  </div>
                  {section.items.map(({ item, flatIndex }) => {
                    const selected = flatIndex === activeIndex;
                    return (
                      <button
                        key={item.id}
                        type="button"
                        data-palette-idx={flatIndex}
                        onFocus={() => setActiveIndex(flatIndex)}
                        onMouseEnter={() => { if (document.activeElement === inputRef.current) setActiveIndex(flatIndex); }}
                        onClick={item.run}
                        className={cn(
                          "w-full flex items-center gap-2.5 px-2.5 py-2 rounded-lg text-[13px] text-left transition-colors",
                          selected
                            ? "bg-[var(--bg-tertiary)] text-[var(--text-primary)]"
                            : "text-[var(--text-secondary)] hover:bg-[var(--bg-tertiary)]/60",
                        )}
                      >
                        <span className={cn("shrink-0", selected ? "text-[var(--brand)]" : "text-[var(--text-tertiary)]")}>
                          {item.icon}
                        </span>
                        <span className="min-w-0 flex-1">
                          <span className="block truncate font-medium">{item.label}</span>
                          {item.snippet && <span className="block truncate text-xs text-[var(--text-tertiary)]">{item.snippet}</span>}
                        </span>
                        {item.hint && (
                          <span className="max-w-[32%] truncate text-[11px] font-mono text-[var(--text-tertiary)] tabular-nums">
                            {item.hint}
                          </span>
                        )}
                      </button>
                    );
                  })}
                </div>
              ))
            )}
          </div>

          {/* Footer keyboard hints */}
          <div className="flex items-center justify-between px-3.5 py-2 border-t border-[var(--border-subtle)] bg-[var(--bg-secondary)]/60 text-[11px] text-[var(--text-tertiary)]">
            <div className="flex items-center gap-3">
              <span>↑↓ {t("commandPalette.select")}</span>
              <span>↵ {t("commandPalette.run")}</span>
              <span>Esc {t("common.close")}</span>
            </div>
            <span role="status" className="truncate tabular-nums">{searchStatus || t("commandPalette.total", { total: filtered.length })}</span>
          </div>
        </Dialog.Content>
      </Dialog.Portal>
    </Dialog.Root>
  );
}
