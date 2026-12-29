import { useVoiceAssistant } from './VoiceAssistant';
import { VoiceToggleButton } from './VoiceButton';
import { LayoutDashboard, MessageSquare, Users, Brain, Settings, Sun, Moon, LogOut, Globe, Coins, Calendar, PanelTop, FolderGit2, MoreHorizontal, Search } from "lucide-react";
import { useTheme } from "../lib/theme";
import { cn } from "../lib/cn";
import { useEffect, useRef, useState } from "react";
import { useTranslation } from "react-i18next";
import { Modal, Button } from "./ui";
import FloatingMenu from "./ui/FloatingMenu";
import { toast } from "./ui/Toast";
import type { PageId } from "../App";
import { SUPPORTED_LANGUAGES, type LanguageCode } from "../i18n";

interface NavItem {
  id: PageId;
  labelKey: string;
  icon: React.ReactNode;
}

const primaryItems: NavItem[] = [
  { id: "chat", labelKey: "nav.chat", icon: <MessageSquare size={14} strokeWidth={1.75} /> },
  { id: "apps", labelKey: "nav.apps", icon: <LayoutDashboard size={14} strokeWidth={1.75} /> },
  { id: "browser", labelKey: "nav.browser", icon: <PanelTop size={14} strokeWidth={1.75} /> },
  { id: "agents", labelKey: "nav.agents", icon: <Users size={14} strokeWidth={1.75} /> },
  { id: "memory", labelKey: "nav.memory", icon: <Brain size={14} strokeWidth={1.75} /> },
  { id: "settings", labelKey: "nav.settings", icon: <Settings size={14} strokeWidth={1.75} /> },
];

const overflowItems: NavItem[] = [
  { id: "calendar", labelKey: "nav.calendar", icon: <Calendar size={14} strokeWidth={1.75} /> },
  { id: "collaboration", labelKey: "nav.collaboration", icon: <FolderGit2 size={14} strokeWidth={1.75} /> },
  { id: "usage", labelKey: "nav.usage", icon: <Coins size={14} strokeWidth={1.75} /> },
];

function ThemeToggle() {
  const { theme, toggleTheme } = useTheme();
  const { t } = useTranslation();
  return (
    <button
      onClick={toggleTheme}
      aria-label={theme === "dark" ? t("nav.switchToLight") : t("nav.switchToDark")}
      title={theme === "dark" ? t("nav.switchToLight") : t("nav.switchToDark")}
      className={cn(
        "p-1.5 rounded-lg transition-colors",
        "text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)]",
        "focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[var(--brand)]",
      )}
    >
      {theme === "dark" ? <Sun size={15} /> : <Moon size={15} />}
    </button>
  );
}

export function LanguageSwitcher({ sessionId }: { sessionId?: string | null }) {
  const { i18n, t } = useTranslation();
  const [showConfirm, setShowConfirm] = useState(false);
  const [pendingLang, setPendingLang] = useState<LanguageCode>("en");

  const currentLang = i18n.language;

  const handleLangClick = (code: LanguageCode) => {
    if (code === currentLang) return;
    setPendingLang(code);
    setShowConfirm(true);
  };

  const handleConfirm = async () => {
    i18n.changeLanguage(pendingLang);
    localStorage.setItem("crabagent-language", pendingLang);
    let syncFailed = false;
    // Notify backend: update both AppSetting and User.locale
    try {
      const { updateSettings } = await import("../api/settings");
      await updateSettings({ language: pendingLang });
    } catch (e) {
      console.error("[i18n] Failed to update settings:", e);
      syncFailed = true;
    }
    try {
      const { api } = await import("../api/client");
      await api.patch("/auth/user", { locale: pendingLang });
    } catch (e) {
      console.error("[i18n] Failed to update user locale:", e);
      syncFailed = true;
    }
    // Reset cached system prompt for current session so next message uses new locale
    if (sessionId) {
      try {
        const { api } = await import("../api/client");
        await api.post(`/sessions/${sessionId}/reset-system-prompt`, {});
      } catch (e) {
        console.error("[i18n] Failed to reset system prompt:", e);
        syncFailed = true;
      }
    }
    if (syncFailed) toast.error(t("language.syncFailed"));
    setShowConfirm(false);
  };

  return (
    <>
      <button
        className={cn(
          "flex items-center gap-0.5 p-1.5 rounded-lg transition-colors",
          "text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)]",
          "focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[var(--brand)]",
        )}
        title={t("language.title")}
        aria-label={t("language.title")}
        onClick={() => {
          // Quick cycle through languages
          const idx = SUPPORTED_LANGUAGES.findIndex((l) => l.code === currentLang);
          const next = SUPPORTED_LANGUAGES[(idx + 1) % SUPPORTED_LANGUAGES.length];
          handleLangClick(next.code);
        }}
      >
        <Globe size={15} />
        <span className="text-[10px] font-semibold ml-0.5 text-[var(--text-tertiary)]">
          {currentLang === "zh-CN" ? "中" : "EN"}
        </span>
      </button>

      <Modal
        open={showConfirm}
        onOpenChange={setShowConfirm}
        title={t("language.switchTitle")}
        description={t("language.switchDesc")}
        size="sm"
        footer={
          <>
            <Button variant="ghost" onClick={() => setShowConfirm(false)}>
              {t("common.cancel")}
            </Button>
            <Button variant="brand" onClick={handleConfirm}>
              {t("language.switchConfirm")}
            </Button>
          </>
        }
      >
        <div className="text-sm text-[var(--text-secondary)]">
          {SUPPORTED_LANGUAGES.find((l) => l.code === pendingLang)?.label}
          <p className="mt-2 text-xs text-[var(--text-tertiary)]">
            {t("language.currentSession")}
          </p>
        </div>
      </Modal>
    </>
  );
}

export function NavBar({
  currentPage,
  onNavigate,
  onLogout,
  sessionId,
  indexing,
  onOpenCommandPalette,
}: {
  currentPage: PageId;
  onNavigate: (page: PageId) => void;
  onLogout?: () => void;
  sessionId?: string | null;
  indexing?: React.ReactNode;
  onOpenCommandPalette?: () => void;
}) {
  const { t } = useTranslation();
  const assistant = useVoiceAssistant();
  const [showLogoutConfirm, setShowLogoutConfirm] = useState(false);
  const [moreOpen, setMoreOpen] = useState(false);
  const moreAnchorRef = useRef<HTMLDivElement>(null);
  const moreMenuRef = useRef<HTMLDivElement>(null);
  const activeOverflow = overflowItems.find((item) => item.id === currentPage);
  const isMacElectron =
    typeof window !== "undefined" &&
    (window as unknown as { electronAPI?: { platform?: string } }).electronAPI?.platform === "darwin";
  const isMac =
    isMacElectron ||
    (typeof navigator !== "undefined" && /Mac|iPhone|iPad/i.test(navigator.platform || navigator.userAgent));

  useEffect(() => {
    if (!moreOpen) return;
    const onPointerDown = (event: MouseEvent) => {
      const target = event.target as Node;
      if (!moreAnchorRef.current?.contains(target) && !moreMenuRef.current?.contains(target)) {
        setMoreOpen(false);
      }
    };
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key === "Escape") setMoreOpen(false);
    };
    document.addEventListener("mousedown", onPointerDown);
    document.addEventListener("keydown", onKeyDown);
    return () => {
      document.removeEventListener("mousedown", onPointerDown);
      document.removeEventListener("keydown", onKeyDown);
    };
  }, [moreOpen]);

  return (
    <header
      className={cn(
        "app-titlebar-drag sticky top-0 z-30 flex items-center gap-2 pr-3 sm:pr-4 min-h-11 min-w-0",
        isMacElectron ? "pl-[78px]" : "pl-3 sm:pl-4",
        "backdrop-blur-md bg-[var(--bg-secondary)]/92",
        "border-b border-[var(--border)]",
      )}
      style={{
        paddingTop: "env(safe-area-inset-top, 0px)",
        height: "calc(2.75rem + env(safe-area-inset-top, 0px))",
      }}
    >
      <button
        onClick={() => onNavigate("chat")}
        className="app-titlebar-no-drag flex shrink-0 items-center gap-2 mr-1 lg:mr-3 group"
      >
        <span className="w-6 h-6 rounded-md flex items-center justify-center text-sm bg-[var(--bg-elevated)] border border-[var(--border)] shadow-[var(--shadow-sm)]">
          🦀
        </span>
        <span className="hidden lg:inline font-semibold text-[13px] tracking-[-0.01em] text-[var(--text-primary)] group-hover:text-[var(--brand)] transition-colors">
          CrabAgent
        </span>
      </button>

      <nav aria-label="Primary navigation" className="app-titlebar-no-drag flex h-full min-w-0 flex-1 items-center gap-1 overflow-x-auto overflow-y-hidden overscroll-x-contain [scrollbar-width:none]">
        {primaryItems.map((item) => {
          const isActive = currentPage === item.id;
          return (
            <button
              key={item.id}
              onClick={() => onNavigate(item.id)}
              title={t(item.labelKey)}
              aria-label={t(item.labelKey)}
              aria-current={isActive ? "page" : undefined}
              className={cn(
                "flex shrink-0 items-center gap-1.5 px-2.5 py-1 rounded-lg text-[13px] font-medium transition-all border",
                isActive
                  ? "text-[var(--text-primary)] bg-[var(--bg-elevated)] border-[var(--border-subtle)] shadow-[var(--shadow-sm)]"
                  : "border-transparent text-[var(--text-secondary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)]/75",
              )}
            >
              <span className={cn(isActive ? "text-[var(--text-primary)]" : "text-[var(--text-tertiary)]")}>
                {item.icon}
              </span>
              <span className="hidden md:inline">{t(item.labelKey)}</span>
            </button>
          );
        })}

        <div ref={moreAnchorRef} className="relative shrink-0">
          <button
            type="button"
            onClick={() => setMoreOpen((v) => !v)}
            aria-expanded={moreOpen}
            aria-label={t("common.more", "More")}
            title={t("common.more", "More")}
            className={cn(
              "flex shrink-0 items-center gap-1.5 px-2 py-1 rounded-lg text-[13px] font-medium transition-all border",
              activeOverflow || moreOpen
                ? "text-[var(--text-primary)] bg-[var(--bg-elevated)] border-[var(--border-subtle)] shadow-[var(--shadow-sm)]"
                : "border-transparent text-[var(--text-secondary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)]/75",
            )}
          >
            {activeOverflow ? (
              <>
                <span className="text-[var(--text-primary)]">{activeOverflow.icon}</span>
                <span className="hidden md:inline">{t(activeOverflow.labelKey)}</span>
              </>
            ) : (
              <MoreHorizontal size={15} />
            )}
          </button>
          {moreOpen && (
            <FloatingMenu
              open={moreOpen}
              anchorRef={moreAnchorRef}
              menuRef={moreMenuRef}
              placement="bottom-start"
              gap={6}
              className="w-44 rounded-xl border border-[var(--border)] bg-[var(--bg-elevated)] shadow-[var(--shadow-lg)] p-1 animate-scale-in"
            >
              {overflowItems.map((item) => {
                const isActive = currentPage === item.id;
                return (
                  <button
                    key={item.id}
                    type="button"
                    onClick={() => {
                      onNavigate(item.id);
                      setMoreOpen(false);
                    }}
                    aria-current={isActive ? "page" : undefined}
                    className={cn(
                      "w-full flex items-center gap-2 px-2.5 py-1.5 rounded-lg text-xs font-medium transition-colors text-left",
                      isActive
                        ? "bg-[var(--brand-bg)] text-[var(--brand)]"
                        : "text-[var(--text-secondary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)]",
                    )}
                  >
                    {item.icon}
                    <span>{t(item.labelKey)}</span>
                  </button>
                );
              })}
            </FloatingMenu>
          )}
        </div>
      </nav>

      <div className="app-titlebar-no-drag ml-auto flex shrink-0 items-center gap-1">
        {indexing}
        {onOpenCommandPalette && (
          <button
            type="button"
            onClick={onOpenCommandPalette}
            aria-label={t("commandPalette.open", "Command Palette")}
            title={`${t("commandPalette.open", "Command Palette")} (${isMac ? "⌘K" : "Ctrl+K"})`}
            className="inline-flex items-center gap-2 h-8 px-2 sm:h-7 sm:px-2.5 mr-1 rounded-lg text-xs bg-[var(--bg-primary)]/75 border border-[var(--border)] text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:border-[var(--border-strong)] transition-colors"
          >
            <Search size={12} />
            <span className="hidden xl:inline">{t("commandPalette.triggerHint", "搜索或命令…")}</span>
            <kbd className="hidden sm:inline text-[11px] font-mono px-1.5 py-px rounded bg-[var(--bg-tertiary)] text-[var(--text-secondary)] border border-[var(--border)]">
              {isMac ? "⌘K" : "Ctrl+K"}
            </kbd>
          </button>
        )}
        {assistant && <VoiceToggleButton voice={assistant.voice} />}
        {onLogout && (
          <button
            onClick={() => setShowLogoutConfirm(true)}
            aria-label={t("nav.logout")}
            title={t("nav.logout")}
            className={cn(
              "p-1.5 rounded-lg transition-colors",
              "text-[var(--text-tertiary)] hover:text-[var(--danger)] hover:bg-[var(--danger-bg)]",
            )}
          >
            <LogOut size={15} />
          </button>
        )}
        <LanguageSwitcher sessionId={sessionId} />
        <ThemeToggle />
      </div>

      {onLogout && (
        <Modal
          open={showLogoutConfirm}
          onOpenChange={setShowLogoutConfirm}
          title={t("nav.signOut")}
          description={t("nav.signOutDesc")}
          size="sm"
          footer={
            <>
              <Button variant="ghost" onClick={() => setShowLogoutConfirm(false)}>
                {t("common.cancel")}
              </Button>
              <Button variant="danger" onClick={onLogout}>
                {t("nav.signOutBtn")}
              </Button>
            </>
          }
        >
          <div className="text-center py-2">
            <LogOut size={32} className="mx-auto text-[var(--danger)] mb-2" />
          </div>
        </Modal>
      )}
    </header>
  );
}
