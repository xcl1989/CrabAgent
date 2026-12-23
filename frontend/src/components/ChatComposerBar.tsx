import { FileTypeIcon } from "./FileTypeIcon";
import type { WorkspaceReference } from "../pages/workspaceReferences";
import type { RefObject } from "react";
import { useTranslation } from "react-i18next";
import { Check, ChevronDown, FolderOpen, FileText, Loader2, X } from "lucide-react";
import type { AcpModelCatalogue, AgentProfile } from "../api/agents";
import type { ProviderModels } from "../hooks/useModelSelector";
import type { ChatMessage } from "./MessageItem";
import ChatInput from "./ChatInput";
import { PendingActionDock } from "./PendingActionDock";
import { SessionStatsBar } from "./SessionStatsBar";
import ModelSelector from "./ModelSelector";
import AcpModelPicker from "./AcpModelPicker";
import FloatingMenu from "./ui/FloatingMenu";
import { cn } from "../lib/cn";

export interface PendingFileItem {
  name: string;
  path: string;
  size: number;
}

interface Props {
  sessionId: string | null;
  messages: ChatMessage[];
  sending: boolean;
  replaying: boolean;
  statsTick: number;
  hasGoal: boolean;
  draftText: string;
  onDraftTextChange: (text: string) => void;
  pendingImages: string[];
  onRemoveImage: (index: number) => void;
  pendingFiles: PendingFileItem[];
  onRemoveFile: (index: number) => void;
  pendingReferences: WorkspaceReference[];
  onRemoveReference: (path: string) => void;
  onSend: (text: string) => void | boolean | Promise<void | boolean>;
  onAbort: () => void;
  onFileUpload: () => void;
  onFilePaste: (e: React.ClipboardEvent) => void;
  onDelegateOpen: () => void;
  onGoalOpen: () => void;
  onToolConfirm: (confirmId: string, approved: boolean) => void;
  onUserInput: (inputId: string, answer: string) => Promise<boolean> | void;
  onDrop: (e: React.DragEvent) => void;
  onDragOver: (e: React.DragEvent) => void;
  // Agent / model / effort state
  agentProfiles: AgentProfile[];
  selectedAgent: string;
  onSelectAgent: (name: string) => void;
  isAcp: boolean;
  acpCatalogue: AcpModelCatalogue | null;
  acpModel: string;
  onAcpModelChange: (modelId: string) => void;
  onVerifyAntigravity?: () => void;
  modelsLoading: boolean;
  modelsError: string | null;
  providerModels: ProviderModels[];
  selectedModel: string;
  selectedProvider: string | null;
  onModelChange: (modelId: string, providerName: string | null) => void;
  onModelInput: (modelId: string) => void;
  effortOptions: string[];
  activeEffort: string;
  onEffortChange: (effort: string) => void;
  openMenu: "agent" | "model" | "effort" | null;
  onOpenMenuChange: (next: "agent" | "model" | "effort" | null) => void;
  agentAnchorRef: RefObject<HTMLDivElement | null>;
  effortAnchorRef: RefObject<HTMLDivElement | null>;
  agentMenuRef: RefObject<HTMLDivElement | null>;
  effortMenuRef: RefObject<HTMLDivElement | null>;
  /** Narrow sidebar layout in split work mode vs centered main reading column. */
  compact?: boolean;
}

export function ChatComposerBar({
  sessionId,
  messages,
  sending,
  replaying,
  statsTick,
  hasGoal,
  draftText,
  onDraftTextChange,
  pendingImages,
  onRemoveImage,
  pendingFiles,
  onRemoveFile,
  pendingReferences,
  onRemoveReference,
  onSend,
  onAbort,
  onFileUpload,
  onFilePaste,
  onDelegateOpen,
  onGoalOpen,
  onToolConfirm,
  onUserInput,
  onDrop,
  onDragOver,
  agentProfiles,
  selectedAgent,
  onSelectAgent,
  isAcp,
  acpCatalogue,
  acpModel,
  onAcpModelChange,
  onVerifyAntigravity,
  modelsLoading,
  modelsError,
  providerModels,
  selectedModel,
  selectedProvider,
  onModelChange,
  onModelInput,
  effortOptions,
  activeEffort,
  onEffortChange,
  openMenu,
  onOpenMenuChange,
  agentAnchorRef,
  effortAnchorRef,
  agentMenuRef,
  effortMenuRef,
  compact = false,
}: Props) {
  const { t, i18n } = useTranslation();
  const zh = i18n.language.toLowerCase().startsWith("zh");
  const agentOpen = openMenu === "agent";
  const effortOpen = openMenu === "effort";

  const content = (
    <>
      <PendingActionDock
        key={sessionId}
        shortcutsBlocked={!!openMenu}
        messages={messages}
        onToolConfirm={onToolConfirm}
        onUserInput={onUserInput}
      />
      <ChatInput
        sending={sending}
        replaying={replaying}
        onSend={onSend}
        onAbort={onAbort}
        onFileUpload={onFileUpload}
        onFilePaste={onFilePaste}
        onDelegateOpen={onDelegateOpen}
        showDelegate={true}
        onGoalOpen={onGoalOpen}
        hasGoal={hasGoal}
        hasAttachments={pendingImages.length > 0 || pendingFiles.length > 0 || pendingReferences.length > 0}
        value={draftText}
        onValueChange={onDraftTextChange}
        topSlot={
          pendingImages.length > 0 || pendingFiles.length > 0 || pendingReferences.length > 0 ? (
            <div className="flex gap-2 flex-wrap max-h-[24dvh] overflow-y-auto p-1">
              {pendingReferences.map(ref => (
                <div key={ref.path} title={ref.path} className="relative flex items-center gap-1.5 px-2.5 py-1.5 rounded-lg border border-[var(--border)] bg-[var(--bg-secondary)] max-w-[200px]">
                  {ref.type === "directory" ? <FolderOpen size={14}/> : <FileTypeIcon name={ref.name}/>}
                  <span className="text-xs truncate">{ref.name} {ref.type === "directory" ? (zh ? "（目录）" : "(directory)") : ""}</span>
                  <button type="button" onClick={() => onRemoveReference(ref.path)} aria-label={zh ? `移除引用 ${ref.name}` : `Remove reference ${ref.name}`} className="shrink-0"><X size={12} /></button>
                </div>
              ))}
              {pendingImages.map((img, i) => (
                <div key={`img-${i}`} className="relative inline-block">
                  <img
                    src={img}
                    className="h-14 w-14 object-cover rounded-lg border border-[var(--border)]"
                    alt=""
                  />
                  <button
                    onClick={() => onRemoveImage(i)}
                    className="absolute -top-1.5 -right-1.5 w-4 h-4 rounded-full flex items-center justify-center bg-[var(--danger)] text-white hover:bg-[var(--danger-hover)] transition-colors"
                    aria-label={t("chatPage.removeImage")}
                  >
                    <X size={10} />
                  </button>
                </div>
              ))}
              {pendingFiles.map((f, i) => (
                <div
                  key={`file-${i}`}
                  className={cn(
                    "relative flex items-center gap-1.5 px-2.5 py-1.5 rounded-lg border border-[var(--border)] bg-[var(--bg-secondary)]",
                    compact ? "max-w-[180px]" : "max-w-[200px]",
                  )}
                >
                  <FileText size={13} className="shrink-0 text-[var(--accent)]" />
                  <div className="min-w-0">
                    <div className="text-xs text-[var(--text-primary)] truncate">{f.name}</div>
                    <div className="text-[10px] text-[var(--text-tertiary)] tabular-nums">
                      {(f.size / 1024).toFixed(0)}KB
                    </div>
                  </div>
                  <button
                    onClick={() => onRemoveFile(i)}
                    className="absolute -top-1.5 -right-1.5 w-4 h-4 rounded-full flex items-center justify-center bg-[var(--danger)] text-white hover:bg-[var(--danger-hover)] transition-colors"
                    aria-label="Remove file"
                  >
                    <X size={10} />
                  </button>
                </div>
              ))}
            </div>
          ) : undefined
        }
        toolbarLeft={
          <>
            {agentProfiles.length > 0 && (
              <div ref={agentAnchorRef} className="relative">
                <button
                  aria-expanded={agentOpen}
                  onClick={() => onOpenMenuChange(agentOpen ? null : "agent")}
                  className="flex items-center gap-1 text-xs h-7 pl-2 pr-1.5 rounded-lg bg-transparent text-[var(--text-secondary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)]/80 focus:outline-none focus-visible:ring-2 focus-visible:ring-[var(--brand)]/30 transition-colors"
                >
                  <span className={cn("truncate", compact ? "max-w-[80px]" : "max-w-[110px]")}>
                    {selectedAgent === "default"
                      ? "Default"
                      : (() => {
                          const p = agentProfiles.find((a) => a.name === selectedAgent);
                          return `${p?.icon || "🤖"} ${p?.display_name || selectedAgent}`;
                        })()}
                  </span>
                  <ChevronDown
                    size={12}
                    className={cn("text-[var(--text-tertiary)] transition-transform shrink-0", agentOpen && "rotate-180")}
                  />
                </button>
                {agentOpen && (
                  <FloatingMenu
                    open={agentOpen}
                    anchorRef={agentAnchorRef}
                    menuRef={agentMenuRef}
                    placement="top-start"
                    gap={6}
                    className="min-w-[168px] rounded-xl border border-[var(--border)] bg-[var(--bg-elevated)] shadow-[var(--shadow-lg)] py-1"
                  >
                    {[{ name: "default", icon: "🦀", display_name: "default" as const }, ...agentProfiles].map((a) => {
                      const isSelected = a.name === selectedAgent;
                      return (
                        <button
                          key={a.name}
                          onClick={() => {
                            onSelectAgent(a.name);
                            onOpenMenuChange(null);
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
              <AcpModelPicker
                variant="ghost"
                hideLabel
                catalogue={acpCatalogue}
                value={acpModel}
                open={openMenu === "model"}
                onOpenChange={(open) => onOpenMenuChange(open ? "model" : openMenu === "model" ? null : openMenu)}
                onChange={onAcpModelChange}
                label={t("chatPage.model")}
                onVerifyAccount={selectedAgent === "antigravity" ? onVerifyAntigravity : undefined}
              />
            ) : modelsLoading ? (
              <div className="flex items-center gap-1.5 px-2">
                <Loader2 size={12} className="animate-spin text-[var(--text-tertiary)]" />
                {!compact && <span className="text-[11px] text-[var(--text-tertiary)]">Loading…</span>}
              </div>
            ) : providerModels.length > 0 ? (
              <ModelSelector
                variant="ghost"
                providerModels={providerModels}
                selectedModel={selectedModel}
                selectedProvider={selectedProvider}
                onChange={onModelChange}
                open={openMenu === "model"}
                onOpenChange={(open) => onOpenMenuChange(open ? "model" : openMenu === "model" ? null : openMenu)}
                disabled={modelsLoading}
              />
            ) : (
              <div className="flex items-center gap-1">
                <input
                  type="text"
                  value={selectedModel}
                  onChange={(e) => onModelInput(e.target.value)}
                  placeholder={t("chatPage.modelPlaceholder")}
                  className={cn(
                    "text-xs h-7 px-2 rounded-lg bg-[var(--bg-secondary)] border border-[var(--border)] text-[var(--text-primary)] font-mono focus:outline-none focus:border-[var(--brand)] placeholder:text-[var(--text-tertiary)]",
                    compact ? "w-24" : "w-28 sm:w-40",
                  )}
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
            {effortOptions.length > 0 && (
              <div ref={effortAnchorRef} className="relative">
                <button
                  aria-expanded={effortOpen}
                  onClick={() => onOpenMenuChange(effortOpen ? null : "effort")}
                  className="flex items-center gap-1 text-xs h-7 pl-2 pr-1.5 rounded-lg bg-transparent text-[var(--text-secondary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)]/80 focus:outline-none focus-visible:ring-2 focus-visible:ring-[var(--brand)]/30 transition-colors"
                >
                  <span>
                    {activeEffort
                      ? t(`chatPage.reasoning${activeEffort.charAt(0).toUpperCase() + activeEffort.slice(1)}`, { defaultValue: activeEffort })
                      : t("chatPage.reasoningDefault", "默认")}
                  </span>
                  <ChevronDown
                    size={12}
                    className={cn("text-[var(--text-tertiary)] transition-transform shrink-0", effortOpen && "rotate-180")}
                  />
                </button>
                {effortOpen && (
                  <FloatingMenu
                    open={effortOpen}
                    anchorRef={effortAnchorRef}
                    menuRef={effortMenuRef}
                    placement="top-start"
                    gap={6}
                    className="min-w-[128px] rounded-xl border border-[var(--border)] bg-[var(--bg-elevated)] shadow-[var(--shadow-lg)] py-1"
                  >
                    {effortOptions.map((effort) => {
                      const label = t(`chatPage.reasoning${effort.charAt(0).toUpperCase() + effort.slice(1)}`, { defaultValue: effort });
                      const isSelected = effort === activeEffort;
                      return (
                        <button
                          key={effort}
                          onClick={() => {
                            onEffortChange(effort);
                            onOpenMenuChange(null);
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
            )}
          </>
        }
        toolbarRight={
          <SessionStatsBar
            sessionId={sessionId}
            refreshKey={statsTick * 2 + (sending ? 1 : 0)}
          />
        }
      />
    </>
  );

  return (
    <div
      className={cn("shrink-0", compact ? "px-2.5 pt-1" : "px-3 sm:px-6 pt-1.5")}
      style={{ paddingBottom: compact ? "max(0.625rem, env(safe-area-inset-bottom))" : "max(0.875rem, env(safe-area-inset-bottom))" }}
      onDrop={onDrop}
      onDragOver={onDragOver}
    >
      {compact ? content : <div className="w-full max-w-[780px] mx-auto">{content}</div>}
    </div>
  );
}
