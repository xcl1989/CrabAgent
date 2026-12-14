import { FileCollaboration } from "./FileCollaboration";
import { useState, useCallback, useEffect, useRef } from "react";
import { X, Download, RefreshCw, Eye, Clock, FileText, Maximize2, Minimize2, FileSpreadsheet, Presentation, Gauge } from "lucide-react";
import { useTranslation } from "react-i18next";
import { cn } from "../lib/cn";
import { toast } from "./ui/Toast";
import { DocumentTimeline, DocOpEvent } from "./DocumentTimeline";
import { DocumentPreview } from "./DocumentPreview";
import { DocOutline, OutlineItem } from "./DocOutline";
import { DocToolbar, EditElementStyle } from "./DocToolbar";
import * as documentsApi from "../api/documents";
import type { TableOp, StructureOp } from "./DocToolbar";

type Tab = "preview" | "timeline";

export interface DocState {
  /** Display name (e.g. "report.pptx") */
  fileName: string;
  /** Full path for display */
  filePath: string;
  /** Whether the AI is currently operating on this doc */
  busy: boolean;
  /** Latest HTML preview content */
  previewHtml: string | null;
  version?: string;
  /** Preview loading state */
  previewLoading: boolean;
  /** Preview error message */
  previewError: string | null;
  /** Operation events for timeline */
  events: DocOpEvent[];
  /** Workspace for file operations */
  workspace?: string;
}

interface Props {
  doc: DocState | null;
  sessionId?: string;
  collaborationEnabled?: boolean;
  collaborationBranch?: string;
  onClose: () => void;
  onDownload?: () => void;
  onRefreshPreview?: () => void;
  /** Whether the panel is in maximized (full-width) mode */
  maximized?: boolean;
  /** Toggle maximize / restore */
  onToggleMaximize?: () => void;
  className?: string;
  /** Work mode: show outline + toolbar */
  workMode?: boolean;
  /** Notify parent to scroll to an AI highlight target */
  pendingHighlight?: { path?: string; text?: string } | null;
  /** Notify parent when user wants AI to edit text */
  onAIEdit?: (instruction: string, selectedText: string) => void;
}

export function DocumentPanel({
  doc,
  sessionId,
  collaborationEnabled,
  collaborationBranch,
  onClose,
  onDownload,
  onRefreshPreview,
  maximized,
  onToggleMaximize,
  className,
  workMode,
  pendingHighlight,
  onAIEdit,
}: Props) {
  const { t } = useTranslation();
  const [tab, setTab] = useState<Tab>("preview");
  const [editing, setEditing] = useState(false);
  // Local preview override from quick-edit, cleared on next refresh
  const [localPreviewHtml, setLocalPreviewHtml] = useState<string | null>(null);
  // Outline state
  const [outlineItems, setOutlineItems] = useState<OutlineItem[]>([]);
  const [outlineActive, setOutlineActive] = useState<number>(0);
  // Toolbar state
  const [editElementActive, setEditElementActive] = useState(false);
  const [editElementStyle, setEditElementStyle] = useState<EditElementStyle | undefined>();
  const documentVersion = useRef<string | undefined>(doc?.version);
  useEffect(() => { documentVersion.current = doc?.version; }, [doc?.filePath, doc?.version]);
  const docBusyRef = useRef(Boolean(doc?.busy));
  docBusyRef.current = Boolean(doc?.busy);
  useEffect(() => {
    if (!doc?.filePath) return;
    let active = true;
    let warnedVersion = "";
    const check = async () => {
      if (!documentVersion.current || docBusyRef.current || document.visibilityState === "hidden") return;
      const checkedVersion = documentVersion.current;
      try {
        const current = await documentsApi.getDocumentVersion(doc.filePath, doc.workspace || "");
        if (active && !docBusyRef.current && checkedVersion === documentVersion.current && current !== checkedVersion && warnedVersion !== current) {
          warnedVersion = current;
          toast.warning("文档已被其他程序修改", { description: "请刷新预览后再编辑；此提醒不能阻止外部写入。" });
        }
      } catch { /* Retry on the next poll. */ }
    };
    const timer = window.setInterval(check, 5000);
    window.addEventListener("focus", check);
    return () => { active = false; window.clearInterval(timer); window.removeEventListener("focus", check); };
  }, [doc?.filePath, doc?.workspace]);
  const iframeRef = useRef<HTMLDivElement>(null);
  const highlightRef = useRef<typeof pendingHighlight>(null);
  const [cellRange, setCellRange] = useState<string | null>(null);
  const [activeSheet, setActiveSheet] = useState<string>("Sheet1");
  const [perfSummary, setPerfSummary] = useState<string>("");

  const handleQuickEdit = useCallback(async (oldText: string, newText: string) => {
    if (!doc?.filePath) return;
    if (!documentVersion.current) {
      toast.error("请先刷新文档预览，再进行文字编辑");
      return;
    }
    setEditing(true);
    try {
      const result = await documentsApi.quickEditText({
        path: doc.filePath,
        old_text: oldText,
        new_text: newText,
        expected_version: documentVersion.current,
        workspace: doc.workspace || "",
        session_id: sessionId,
      });
      documentVersion.current = result.version;
      if (result.preview_html) {
        setLocalPreviewHtml(result.preview_html);
      } else {
        onRefreshPreview?.();
      }
      if (result.status === "no_match") {
        console.warn("Quick edit: text not found:", oldText);
      }
    } catch (e: any) {
      console.error("Quick edit failed:", e);
      toast.error("文档编辑未完成", { description: e?.message || "请刷新文档后重试" });
      onRefreshPreview?.();
    } finally {
      setEditing(false);
    }
  }, [doc?.filePath, doc?.workspace, onRefreshPreview, sessionId]);

  const handleStyleEdit = useCallback(async (element: string, props: Record<string, string | number | boolean>) => {
    if (!doc?.filePath) return;
    if (!documentVersion.current) { toast.error("请先刷新文档预览"); return; }
    try {
      const result = await documentsApi.quickEditStyle({
        path: doc.filePath,
        workspace: doc.workspace || "",
        session_id: sessionId,
        expected_version: documentVersion.current,
        changes: [{ element, props }],
      });
      if (result.status !== "ok") {
        toast.error("部分样式修改未完成", { description: result.results.filter((item) => !item.success).map((item) => item.error).join("; ") });
      }
      if (result.version) documentVersion.current = result.version;
      if (result.preview_html) {
        setLocalPreviewHtml(result.preview_html);
      }
      // 不调 onRefreshPreview——API 已返回最新预览，
      // 再调服务器刷新会让 useEffect 清掉 localPreviewHtml 导致闪回
    } catch (e: any) {
      console.error("Style edit failed:", e);
      toast.error("文档编辑未完成", { description: e?.message || "请刷新文档后重试" });
    }
  }, [doc?.filePath, doc?.workspace, sessionId]);

  const handleTableOp = useCallback(async (op: TableOp) => {
    if (!doc?.filePath) return;
    if (!documentVersion.current) { toast.error("请先刷新文档预览"); return; }
    try {
      const params = { ...op.params };
      if ((op.operation === "merge_cells" || op.operation === "unmerge_cells") && cellRange) {
        params.range = cellRange;
      }
      if (op.operation === "set_formula" && cellRange && !cellRange.includes(":")) {
        params.cell = cellRange;
      }
      const result = await documentsApi.quickEditTableOp({
        path: doc.filePath,
        workspace: doc.workspace || "",
        session_id: sessionId,
        expected_version: documentVersion.current,
        operation: op.operation,
        sheet: activeSheet,
        params,
      });
      if (result.status !== "ok") toast.error("表格编辑未完成", { description: result.error || result.message });
      if (result.version) documentVersion.current = result.version;
      if (result.preview_html) {
        setLocalPreviewHtml(result.preview_html);
      } else {
        onRefreshPreview?.();
      }
    } catch (e: any) {
      console.error("Table op failed:", e);
      toast.error("文档编辑未完成", { description: e?.message || "请刷新文档后重试" });
    }
  }, [doc?.filePath, doc?.workspace, cellRange, onRefreshPreview, activeSheet, sessionId]);

  const handleCellEdit = useCallback(async (path: string, newText: string) => {
    if (!doc?.filePath) return;
    if (!documentVersion.current) { toast.error("请先刷新文档预览"); return; }
    try {
      const m = path.match(/\/([^/]+)\/([A-Z]+\d+)$/);
      if (!m) return;
      const sheet = m[1];
      const cell = m[2];
      const result = await documentsApi.quickEditTableOp({
        path: doc.filePath,
        workspace: doc.workspace || "",
        session_id: sessionId,
        expected_version: documentVersion.current,
        operation: "set_cell_style",
        sheet,
        params: { cell, props: { value: newText } },
      });
      if (result.status !== "ok") toast.error("单元格编辑未完成", { description: result.error || result.message });
      if (result.version) documentVersion.current = result.version;
      if (result.preview_html) {
        setLocalPreviewHtml(result.preview_html);
      } else {
        onRefreshPreview?.();
      }
    } catch (e: any) {
      console.error("Cell edit failed:", e);
      toast.error("文档编辑未完成", { description: e?.message || "请刷新文档后重试" });
    }
  }, [doc?.filePath, doc?.workspace, onRefreshPreview, sessionId]);

  const handleStructureOp = useCallback(async (op: StructureOp) => {
    if (!doc?.filePath) return;
    if (!documentVersion.current) { toast.error("请先刷新文档预览"); return; }
    try {
      const result = await documentsApi.quickEditStructure({
        path: doc.filePath,
        workspace: doc.workspace || "",
        session_id: sessionId,
        expected_version: documentVersion.current,
        operations: op.operations,
      });
      if (result.status !== "ok") toast.error("部分结构编辑未完成", { description: result.results.filter((item) => !item.success).map((item) => item.error).join("; ") });
      if (result.version) documentVersion.current = result.version;
      if (result.preview_html) {
        setLocalPreviewHtml(result.preview_html);
      } else {
        onRefreshPreview?.();
      }
    } catch (e: any) {
      console.error("Structure edit failed:", e);
      toast.error("文档编辑未完成", { description: e?.message || "请刷新文档后重试" });
    }
  }, [doc?.filePath, doc?.workspace, onRefreshPreview, sessionId]);

  // Clear local preview when doc changes
  useEffect(() => {
    setLocalPreviewHtml(null);
    setOutlineItems([]);
    setOutlineActive(0);
  }, [doc?.previewHtml]);

  // Send highlight message to iframe when pendingHighlight changes
  useEffect(() => {
    if (!pendingHighlight || !iframeRef.current) return;
    const iframe = iframeRef.current.querySelector("iframe");
    if (!iframe || !iframe.contentWindow) return;
    // Wait a bit for iframe to load new content
    const timer = setTimeout(() => {
      iframe.contentWindow?.postMessage({
        type: "highlight-element",
        path: pendingHighlight.path,
        text: pendingHighlight.text,
      }, "*");
    }, 500);
    return () => clearTimeout(timer);
  }, [pendingHighlight, localPreviewHtml, doc?.previewHtml]);

  const handleOutlineScroll = useCallback((index: number) => {
    const iframe = iframeRef.current?.querySelector("iframe");
    iframe?.contentWindow?.postMessage({ type: "doc-outline-scroll", index }, "*");
  }, []);

  const handleStyleChange = useCallback(async (props: Record<string, string | number | boolean>) => {
    if (!doc?.filePath) return;
    if (!documentVersion.current) { toast.error("请先刷新文档预览"); return; }
    const elementPath = highlightRef.current?.path || "";

    // 1. Instant visual update in iframe
    const iframe = iframeRef.current?.querySelector("iframe");
    iframe?.contentWindow?.postMessage({ type: "apply-style", props }, "*");

    // 2. Update toolbar toggle states
    setEditElementStyle((prev) => {
      if (!prev) return prev;
      const next = { ...prev };
      if ("bold" in props) next.bold = !!props.bold;
      if ("italic" in props) next.italic = !!props.italic;
      if ("underline" in props) next.underline = !!props.underline;
      if ("size" in props) next.fontSize = props.size + "pt";
      if ("color" in props) next.color = String(props.color);
      return next;
    });

    // 3. Persist to backend via API
    if (!elementPath) return;
    try {
      const result = await documentsApi.quickEditStyle({
        path: doc.filePath,
        workspace: doc.workspace || "",
        session_id: sessionId,
        expected_version: documentVersion.current,
        changes: [{ element: elementPath, props }],
      });
      if (result.version) documentVersion.current = result.version;
      if (result.preview_html) {
        setLocalPreviewHtml(result.preview_html);
      }
    } catch (e: any) {
      console.error("Style edit failed:", e);
      toast.error("文档编辑未完成", { description: e?.message || "请刷新文档后重试" });
    }
  }, [doc?.filePath, doc?.workspace, sessionId]);

  const handleDownload = useCallback(() => {
    onDownload?.();
  }, [onDownload]);

  const handleLoadPerf = useCallback(async () => {
    try {
      const { getOfficeCliPerf } = await import("../api/officecli");
      const perf = await getOfficeCliPerf();
      const stats = Object.entries(perf.stats || {});
      if (stats.length === 0) {
        setPerfSummary("暂无 OfficeCLI 性能数据");
        return;
      }
      const text = stats
        .map(([name, info]) => `${name}: avg ${info.avg_ms}ms / min ${info.min_ms}ms / max ${info.max_ms}ms (${info.count})`)
        .join(" | ");
      setPerfSummary(text);
    } catch (e) {
      console.error("Load perf failed:", e);
      setPerfSummary("读取 OfficeCLI 性能数据失败");
    }
  }, []);

  if (!doc) {
    return (
      <div className={cn("flex flex-col h-full", className)}>
        <Header fileName="" onClose={onClose} maximized={maximized} onToggleMaximize={onToggleMaximize} />
        <div className="flex-1 flex items-center justify-center text-[var(--text-tertiary)] text-xs gap-2">
          <FileText size={24} opacity={0.3} />
          <span>{t("document.noDocument")}</span>
        </div>
      </div>
    );
  }

  return (
    <div className={cn("flex flex-col h-full", className)}>
      {/* Header (omitted in Work mode since the Work toolbar already shows filename & close) */}
      {!workMode && (
        <Header fileName={doc.fileName} onClose={onClose} maximized={maximized} onToggleMaximize={onToggleMaximize} />
      )}

      <FileCollaboration sessionId={sessionId} path={doc.filePath} enabled={collaborationEnabled} branch={collaborationBranch} />

      {/* Status bar */}
      {doc.busy && (
        <div className="px-3 py-1.5 text-xs text-[var(--accent)] bg-[var(--accent-bg)] flex items-center gap-1.5 border-b border-[var(--border)]">
          <span className="w-1.5 h-1.5 rounded-full bg-[var(--accent)] animate-pulse" />
          AI is editing...
        </div>
      )}

      {/* Tabs */}
      <div className="flex gap-1 px-2 pt-2 border-b border-[var(--border)]">
        {(["preview", "timeline"] as Tab[]).map((tabId) => (
          <button
            key={tabId}
            onClick={() => setTab(tabId)}
            className={cn(
              "flex items-center gap-1 px-2.5 py-1.5 rounded-t-md text-xs font-medium transition-all",
              tab === tabId
                ? "bg-[var(--bg-secondary)] text-[var(--text-primary)] border border-[var(--border)] border-b-transparent -mb-px"
                : "text-[var(--text-tertiary)] hover:text-[var(--text-secondary)]",
            )}
          >
            {tabId === "preview" ? <Eye size={12} /> : <Clock size={12} />}
            {tabId === "preview" ? t("document.tabPreview") : t("document.tabTimeline")}
            {tabId === "timeline" && doc.events.length > 0 && (
              <span className="ml-1 w-4 h-4 flex items-center justify-center rounded-full bg-[var(--accent-bg)] text-[10px] text-[var(--accent)]">
                {doc.events.length}
              </span>
            )}
          </button>
        ))}
      </div>

      {/* Status bar during edit */}
      {editing && (
        <div className="px-3 py-1 text-xs text-[var(--success)] bg-[var(--success-bg)] flex items-center gap-1.5 border-b border-[var(--border)]">
          <span className="w-1.5 h-1.5 rounded-full bg-[var(--success)] animate-pulse" />
          Applying edit...
        </div>
      )}

      {/* Content */}
      <div className="flex-1 overflow-hidden flex">
        {workMode && tab === "preview" && !doc.fileName.toLowerCase().endsWith(".xlsx") && !doc.fileName.toLowerCase().endsWith(".pptx") && (
          <DocOutline
            items={outlineItems}
            activeIndex={outlineActive}
            onSelect={handleOutlineScroll}
          />
        )}
        <div className="flex-1 flex flex-col overflow-hidden" ref={iframeRef}>
          {workMode && tab === "preview" && (
            <DocToolbar
              active={editElementActive}
              style={editElementStyle}
              onStyleChange={handleStyleChange}
              onAIEdit={(instruction) => {
                const selectedText = highlightRef.current?.text || "";
                onAIEdit?.(instruction, selectedText);
              }}
              fileType={doc.fileName.split(".").pop()?.toLowerCase()}
              onTableOp={handleTableOp}
              onThemeEdit={async (props) => {
                if (!doc?.filePath) return;
                if (!documentVersion.current) { toast.error("请先刷新文档预览"); return; }
                try {
                  const result = await documentsApi.quickEditTheme(
                    doc.filePath,
                    props,
                    doc.workspace || "",
                    documentVersion.current,
                    sessionId,
                  );
                  if (result.version) documentVersion.current = result.version;
                  if (result.preview_html) {
                    setLocalPreviewHtml(result.preview_html);
                  } else {
                    onRefreshPreview?.();
                  }
                } catch (e: any) {
                  console.error("Theme edit failed:", e);
                  toast.error("文档编辑未完成", { description: e?.message || "请刷新文档后重试" });
                }
              }}
              onStructureOp={handleStructureOp}
            />
          )}
          {tab === "preview" ? (
            <DocumentPreview
              html={localPreviewHtml ?? doc.previewHtml}
              loading={doc.previewLoading}
              error={doc.previewError || undefined}
              className="h-full"
              onQuickEdit={handleQuickEdit}
              onStyleEdit={handleStyleEdit}
              onOutlineChange={setOutlineItems}
              onOutlineActive={setOutlineActive}
              onCellEdit={handleCellEdit}
              onCellRangeSelect={(range, sheet) => {
                setCellRange(range);
                if (sheet) setActiveSheet(sheet);
              }}
              onEditElement={(info) => {
                if (!info) {
                  // Deselected — deactivate toolbar
                  setEditElementActive(false);
                  setEditElementStyle(undefined);
                  highlightRef.current = null;
                  return;
                }
                setEditElementActive(true);
                const s = info.style as Record<string, string>;
                setEditElementStyle({
                  bold: s?.fontWeight ? Number(s.fontWeight) >= 600 : false,
                  italic: s?.fontStyle === "italic",
                  underline: typeof s?.textDecoration === "string" && s.textDecoration.includes("underline") || false,
                  fontSize: s?.fontSize || "14px",
                  color: s?.color || "#000000",
                });
                highlightRef.current = { path: info.path, text: info.text };
              }}
            />
          ) : (
            <DocumentTimeline events={doc.events} className="h-full overflow-y-auto" />
          )}
        </div>
      </div>

      {perfSummary && (
        <div className="flex items-start justify-between gap-2 px-3 py-1.5 text-[11px] text-[var(--text-secondary)] border-t border-[var(--border)] bg-[var(--bg-secondary)] whitespace-pre-wrap">
          <span className="flex-1 min-w-0">{perfSummary}</span>
          <button
            type="button"
            onClick={() => setPerfSummary("")}
            aria-label={t("common.close", "Close")}
            className="p-0.5 rounded text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)] shrink-0"
          >
            <X size={12} />
          </button>
        </div>
      )}

      {/* Bottom actions */}
      <div className="flex items-center gap-1 px-2 py-1.5 border-t border-[var(--border)] bg-[var(--bg-tertiary)]">
        <button
          onClick={handleDownload}
          className="flex items-center gap-1 px-2 py-1 rounded text-xs text-[var(--text-secondary)] hover:bg-[var(--bg-secondary)] transition-colors"
          title={t("document.download")}
        >
          <Download size={12} />
          {t("document.download")}
        </button>
        <button
          onClick={() => {
            setLocalPreviewHtml(null);
            onRefreshPreview?.();
          }}
          className="flex items-center gap-1 px-2 py-1 rounded text-xs text-[var(--text-secondary)] hover:bg-[var(--bg-secondary)] transition-colors"
          title={t("document.refresh")}
        >
          <RefreshCw size={12} />
          {t("document.refresh")}
        </button>
        <button
          onClick={handleLoadPerf}
          className="flex items-center gap-1 px-2 py-1 rounded text-xs text-[var(--text-secondary)] hover:bg-[var(--bg-secondary)] transition-colors"
          title="OfficeCLI 性能"
        >
          <Gauge size={12} />
          性能
        </button>
      </div>
    </div>
  );
}

function Header({ fileName, onClose, maximized, onToggleMaximize }: {
  fileName: string;
  onClose: () => void;
  maximized?: boolean;
  onToggleMaximize?: () => void;
}) {
  const { t } = useTranslation();
  return (
    <div className="flex items-center justify-between px-3 py-2 border-b border-[var(--border)]">
      <div className="flex items-center gap-2 min-w-0">
        <FileIcon fileName={fileName} />
        <span className="text-sm font-medium truncate">
          {fileName || t("document.title")}
        </span>
      </div>
      <div className="flex items-center gap-0.5 shrink-0">
        {onToggleMaximize && (
          <button
            onClick={onToggleMaximize}
            className="p-1 rounded hover:bg-[var(--bg-tertiary)] text-[var(--text-tertiary)] hover:text-[var(--text-primary)] transition-colors"
            title={maximized ? t("document.restore") : t("document.maximize")}
          >
            {maximized ? <Minimize2 size={14} /> : <Maximize2 size={14} />}
          </button>
        )}
        <button
          onClick={onClose}
          className="p-1 rounded hover:bg-[var(--bg-tertiary)] text-[var(--text-tertiary)] hover:text-[var(--text-primary)] transition-colors"
        >
          <X size={14} />
        </button>
      </div>
    </div>
  );
}

function FileIcon({ fileName }: { fileName: string }) {
  const ext = fileName?.toLowerCase().split(".").pop() || "";
  if (ext === "xlsx") return <FileSpreadsheet size={16} style={{ color: "#217346" }} />;
  if (ext === "pptx") return <Presentation size={16} style={{ color: "#d04525" }} />;
  if (ext === "docx") return <FileText size={16} style={{ color: "#2b579a" }} />;
  return <FileText size={16} style={{ color: "var(--text-tertiary)" }} />;
}


