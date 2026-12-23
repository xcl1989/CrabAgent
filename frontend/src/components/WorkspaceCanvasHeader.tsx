import { useTranslation } from "react-i18next";
import {
  FileText,
  Globe,
  MessageSquare,
  NotebookPen,
  PanelRightClose,
  PanelRightOpen,
  Plus,
  X,
} from "lucide-react";
import type { AgentMonitorInfo } from "../api/monitor";
import WorkspaceSwitcher from "./WorkspaceSwitcher";
import { Button } from "./ui";
import { cn } from "../lib/cn";

export type CanvasTab = "workspace" | "meeting" | "browser";

interface Props {
  activeTab: CanvasTab;
  activeTitle?: string | null;
  workspace: string;
  onWorkspaceChange: (ws: string) => void;
  activeMonitors?: AgentMonitorInfo[];
  showFiles: boolean;
  onToggleFiles: () => void;
  onExitWorkMode: () => void;
  onNewSession: () => void;
  onSelectWorkspaceTab: () => void;
  onStartMeeting: () => void;
  onEnterBrowser: () => void;
  onCloseActiveItem?: () => void;
}

export function WorkspaceCanvasHeader({
  activeTab,
  activeTitle,
  workspace,
  onWorkspaceChange,
  activeMonitors,
  showFiles,
  onToggleFiles,
  onExitWorkMode,
  onNewSession,
  onSelectWorkspaceTab,
  onStartMeeting,
  onEnterBrowser,
  onCloseActiveItem,
}: Props) {
  const { t } = useTranslation();

  const tabBtn = (tab: CanvasTab, label: string, icon: React.ReactNode, onClick: () => void) => {
    const isActive = activeTab === tab;
    return (
      <button
        type="button"
        onClick={onClick}
        aria-pressed={isActive}
        className={cn(
          "inline-flex items-center gap-1.5 px-2.5 py-1 rounded-md text-xs font-medium transition-all shrink-0",
          isActive
            ? "bg-[var(--bg-elevated)] text-[var(--text-primary)] shadow-[var(--shadow-sm)] border border-[var(--border-subtle)]"
            : "border border-transparent text-[var(--text-secondary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)]/60",
        )}
      >
        <span className={cn(isActive ? "text-[var(--brand)]" : "text-[var(--text-tertiary)]")}>
          {icon}
        </span>
        <span>{label}</span>
      </button>
    );
  };

  return (
    <div className="flex items-center gap-2 px-3 h-10 overflow-x-auto overscroll-x-contain border-b border-[var(--border-subtle)] bg-[var(--bg-secondary)]/85 shrink-0">
      {/* Segmented Canvas Tabs */}
      <div className="flex items-center gap-0.5 p-0.5 rounded-lg bg-[var(--bg-tertiary)]/75 shrink-0">
        {tabBtn("workspace", t("workspaceCanvas.filesTab", "文档与代码"), <FileText size={12} />, onSelectWorkspaceTab)}
        {tabBtn("meeting", t("chat.startMeeting"), <NotebookPen size={12} />, onStartMeeting)}
        {tabBtn("browser", t("nav.browser", "协作浏览器"), <Globe size={12} />, onEnterBrowser)}
      </div>

      {/* Active file/doc pill */}
      {activeTitle && (
        <div className="flex items-center gap-1.5 px-2 py-0.5 rounded-md bg-[var(--bg-primary)]/80 border border-[var(--border)] text-xs text-[var(--text-primary)] max-w-[220px] shrink-0">
          <span className="truncate font-mono text-[11.5px]">{activeTitle}</span>
          {onCloseActiveItem && (
            <button
              type="button"
              onClick={onCloseActiveItem}
              aria-label={t("common.close")}
              className="p-0.5 rounded text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)] transition-colors"
            >
              <X size={11} />
            </button>
          )}
        </div>
      )}

      <div className="flex-1 min-w-0" />

      <div className="flex items-center gap-1 shrink-0">
        <WorkspaceSwitcher current={workspace} onChange={onWorkspaceChange} activeMonitors={activeMonitors} />
        <Button
          size="xs"
          variant="ghost"
          onClick={onNewSession}
          title={t("chat.startNewConversation")}
          className="h-7 px-2 text-[var(--text-secondary)] hover:text-[var(--text-primary)]"
        >
          <Plus size={13} />
          <span className="hidden lg:inline">{t("session.newChat")}</span>
        </Button>
        <Button
          size="icon"
          variant="ghost"
          onClick={onToggleFiles}
          title={showFiles ? t("fileTree.hide") : t("fileTree.show")}
          className={cn("h-7 w-7", showFiles ? "text-[var(--brand)] bg-[var(--brand-bg)]" : "")}
        >
          {showFiles ? <PanelRightClose size={14} /> : <PanelRightOpen size={14} />}
        </Button>
        <Button
          size="xs"
          variant="ghost"
          onClick={onExitWorkMode}
          title={t("document.chatMode")}
          className="h-7 px-2 text-[var(--text-secondary)] hover:text-[var(--text-primary)]"
        >
          <MessageSquare size={13} />
          <span className="hidden xl:inline">{t("document.chatMode")}</span>
        </Button>
      </div>
    </div>
  );
}
