import { memo, useState, type ReactNode } from "react";
import { useTranslation } from "react-i18next";
import {
  AlertTriangle,
  CheckCircle2,
  ChevronRight,
  FileCode2,
  FilePlus2,
  Loader2,
  X,
} from "lucide-react";
import { cn } from "../lib/cn";
import {
  formatActivityDigest,
  type ActivityGroupEntry,
  type ActivityItem,
  type FileChangeSummary,
} from "../lib/turnActivity";

interface Props {
  group: ActivityGroupEntry;
  /** True when this group is the active tail of a currently streaming turn. */
  isTailActive?: boolean;
  renderItem: (item: ActivityItem, index: number) => ReactNode;
  onToggle?: () => void;
}

const MAX_DIFF_LINES_PER_HUNK = 40;

function InlineDiffPreview({
  file,
  onClose,
}: {
  file: FileChangeSummary;
  onClose: () => void;
}) {
  const { t } = useTranslation();
  return (
    <div className="mt-2 rounded-xl border border-[var(--code-border)] bg-[var(--code-bg)] overflow-hidden animate-fade-in">
      <div className="flex items-center justify-between gap-2 px-3 py-1.5 border-b border-[var(--border-subtle)] text-[11px]">
        <div className="flex items-center gap-2 min-w-0">
          {file.isNew ? (
            <FilePlus2 size={12} className="text-[var(--success)] shrink-0" />
          ) : (
            <FileCode2 size={12} className="text-[var(--text-tertiary)] shrink-0" />
          )}
          <span className="font-mono text-[var(--text-secondary)] truncate" title={file.filePath}>
            {file.filePath}
          </span>
        </div>
        <div className="flex items-center gap-2 shrink-0 tabular-nums font-mono">
          {file.added > 0 && <span className="text-[var(--success)]">+{file.added}</span>}
          {file.removed > 0 && <span className="text-[var(--danger)]">-{file.removed}</span>}
          <button
            type="button"
            onClick={onClose}
            aria-label={t("common.close")}
            className="p-0.5 rounded text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)] transition-colors"
          >
            <X size={12} />
          </button>
        </div>
      </div>

      <div className="max-h-72 overflow-y-auto font-mono text-[11.5px] leading-[1.55] divide-y divide-[var(--border-subtle)]">
        {file.hunks.length === 0 ? (
          <div className="px-3 py-2 text-[var(--text-tertiary)] font-sans text-xs">
            {t("chatPanel.noPreview")}
          </div>
        ) : (
          file.hunks.map((hunk, hi) => {
            const oldLines = hunk.oldText ? hunk.oldText.replace(/\n$/, "").split("\n") : [];
            const newLines = hunk.newText ? hunk.newText.replace(/\n$/, "").split("\n") : [];
            const oldTrunc = oldLines.length > MAX_DIFF_LINES_PER_HUNK;
            const newTrunc = newLines.length > MAX_DIFF_LINES_PER_HUNK;
            const visibleOld = oldTrunc ? oldLines.slice(0, MAX_DIFF_LINES_PER_HUNK) : oldLines;
            const visibleNew = newTrunc ? newLines.slice(0, MAX_DIFF_LINES_PER_HUNK) : newLines;

            return (
              <div key={hi} className="py-1">
                {visibleOld.map((line, li) => (
                  <div
                    key={`o-${li}`}
                    className="flex px-3 gap-2"
                    style={{ background: "var(--danger-bg)" }}
                  >
                    <span className="select-none text-[var(--danger)] opacity-75 w-3 shrink-0">-</span>
                    <span className="text-[var(--danger)] whitespace-pre-wrap break-all">{line}</span>
                  </div>
                ))}
                {oldTrunc && (
                  <div className="px-3 py-0.5 text-[10px] text-[var(--text-tertiary)]">
                    … {t("chatPanel.hiddenRemoved", { total: oldLines.length - MAX_DIFF_LINES_PER_HUNK })}
                  </div>
                )}
                {visibleNew.map((line, li) => (
                  <div
                    key={`n-${li}`}
                    className="flex px-3 gap-2"
                    style={{ background: "var(--success-bg)" }}
                  >
                    <span className="select-none text-[var(--success)] opacity-75 w-3 shrink-0">+</span>
                    <span className="text-[var(--success)] whitespace-pre-wrap break-all">{line}</span>
                  </div>
                ))}
                {newTrunc && (
                  <div className="px-3 py-0.5 text-[10px] text-[var(--text-tertiary)]">
                    … {t("chatPanel.hiddenAdded", { total: newLines.length - MAX_DIFF_LINES_PER_HUNK })}
                  </div>
                )}
              </div>
            );
          })
        )}
      </div>
    </div>
  );
}

export const TurnActivityGroup = memo(function TurnActivityGroup({
  group,
  isTailActive = false,
  renderItem,
  onToggle,
}: Props) {
  const { i18n } = useTranslation();
  const [userExpanded, setUserExpanded] = useState<boolean | null>(null);
  const [selectedFile, setSelectedFile] = useState<string | null>(null);

  const live = isTailActive;
  const incomplete = !live && group.hasUnresolvedActivity;
  const expanded = userExpanded !== null ? userExpanded : live || incomplete || group.counts.errors > 0;
  const isZh = (i18n.language || "zh-CN").toLowerCase().startsWith("zh");
  const digest = formatActivityDigest(group.counts, i18n.language || "zh-CN");

  const headerText = live
    ? group.activeLabel
      ? expanded ? (isZh ? "正在执行" : "Working") : group.activeLabel
      : isZh
        ? "正在思考与执行…"
        : "Working…"
    : incomplete ? `${isZh ? "未完成" : "Incomplete"} · ${digest}` : digest;

  const screenshots = expanded ? 0 : group.items.filter(item => Array.isArray(item) && item[1].toolVisual).length;
  const activeDiffFile = selectedFile
    ? group.fileChanges.find((f) => f.filePath === selectedFile) ?? null
    : null;

  const handleToggle = () => {
    const next = !expanded;
    setUserExpanded(next);
    if (next) onToggle?.();
  };

  return (
    <div className="mb-3">
      {/* Compact timeline header */}
      <button
        type="button"
        aria-expanded={expanded}
        onClick={handleToggle}
        className={cn(
          "group/act w-full flex items-center gap-2 py-1.5 px-2 -mx-2 rounded-lg text-xs text-left select-none transition-colors",
          "text-[var(--text-secondary)] hover:bg-[var(--bg-secondary)]/85",
        )}
      >
        {live ? (
          <Loader2 size={13} className="animate-spin text-[var(--brand)] shrink-0" />
        ) : incomplete || group.counts.errors > 0 ? (
          <AlertTriangle size={13} className="text-[var(--warning)] shrink-0" />
        ) : (
          <CheckCircle2 size={13} className="text-[var(--text-tertiary)] shrink-0" />
        )}

        <span className={cn("font-medium truncate", live && "agent-shimmer-text")}>
          {headerText}
        </span>

        {screenshots > 0 && (
          <span className="shrink-0 text-[11px] text-[var(--text-tertiary)]">
            {isZh ? `${screenshots} 项含截图` : `${screenshots} with images`}
          </span>
        )}
        {group.counts.totalTools > 0 && live && (
          <span className="text-[11px] text-[var(--text-tertiary)] tabular-nums shrink-0">
            · {isZh ? `${group.counts.totalTools} 步` : `${group.counts.totalTools} steps`}
          </span>
        )}

        <ChevronRight
          size={12}
          className={cn(
            "ml-auto text-[var(--text-tertiary)] transition-transform shrink-0",
            expanded && "rotate-90",
          )}
        />
      </button>

      {/* Expanded vertical-rail timeline */}
      {expanded && (
        <div className="mt-1 ml-1.5 pl-3.5 border-l border-[var(--border)] space-y-0.5">
          {group.items.map((item, idx) => renderItem(item, idx))}
        </div>
      )}

      {/* First-class Changed Files & Diff summary strip (always visible even when steps collapse) */}
      {expanded && group.fileChanges.length > 0 && (
        <div className="mt-1.5">
          <div className="flex items-center gap-1.5 flex-wrap">
            <span className="text-[11px] text-[var(--text-tertiary)]">
              {isZh ? "操作预览 · 累计行数，非最终差异" : "Operation preview · cumulative lines, not a final diff"}
            </span>
            {group.fileChanges.map((file) => {
              const active = selectedFile === file.filePath;
              return (
                <button
                  key={file.filePath}
                  type="button"
                  onClick={() => {
                    const next = active ? null : file.filePath;
                    setSelectedFile(next);
                    if (next) onToggle?.();
                  }}
                  title={file.filePath}
                  className={cn(
                    "inline-flex items-center gap-1.5 px-2 py-1 rounded-lg text-[11.5px] border transition-colors",
                    active
                      ? "bg-[var(--bg-elevated)] border-[var(--border-strong)] text-[var(--text-primary)] shadow-[var(--shadow-sm)]"
                      : "bg-[var(--bg-secondary)]/75 border-[var(--border)] text-[var(--text-secondary)] hover:text-[var(--text-primary)] hover:border-[var(--border-strong)]",
                  )}
                >
                  {file.isNew ? (
                    <FilePlus2 size={12} className="text-[var(--success)] shrink-0" />
                  ) : (
                    <FileCode2 size={12} className="text-[var(--text-tertiary)] shrink-0" />
                  )}
                  <span className="font-mono truncate max-w-[200px]">{file.fileName}</span>
                  {(file.added > 0 || file.removed > 0) && (
                    <span className="inline-flex items-center gap-1 font-mono text-[10.5px] tabular-nums">
                      {file.added > 0 && (
                        <span className="px-1 py-px rounded bg-[var(--success-bg)] text-[var(--success)]">
                          +{file.added}
                        </span>
                      )}
                      {file.removed > 0 && (
                        <span className="px-1 py-px rounded bg-[var(--danger-bg)] text-[var(--danger)]">
                          -{file.removed}
                        </span>
                      )}
                    </span>
                  )}
                </button>
              );
            })}
          </div>

          {activeDiffFile && (
            <InlineDiffPreview
              file={activeDiffFile}
              onClose={() => setSelectedFile(null)}
            />
          )}
        </div>
      )}
    </div>
  );
});
