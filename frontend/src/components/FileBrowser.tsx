import { useState, useEffect, useRef, useMemo } from "react";
import {
  PanelRightClose,
  X,
  RefreshCw,
  ChevronDown,
  ChevronRight,
  Search,
  Folder,
  FileText,
  ImageIcon,
  Copy,
  Check,
  FilePlus,
  FolderPlus,
  ChevronsUp,
  Eye,
  EyeOff,
  Star,
  Trash2,
} from "lucide-react";
import { useTranslation } from "react-i18next";
import i18n from "../i18n";
import { FileEntry, FileContent } from "../api/files";
import { getTree, readFile, searchFiles, isImageFile, getImageUrl } from "../api/files";
import FileTree from "./FileTree";
import { isCacheEntry } from "./fileTreeHelper";
import MoltTimeline from "./MoltTimeline";
import GitChanges, { useGitStatus } from "./GitChanges";
import { FileTypeIcon } from "./FileTypeIcon";
import { readPreferences, writePreferences, uniqueEntries, gitMarks } from "./fileBrowserHelpers";
import type { BrowserPreferences } from "./fileBrowserHelpers";
import { Modal } from "./ui";
import { cn } from "../lib/cn";

interface Props {
  collapsed: boolean;
  onToggle: () => void;
  sessionId: string | null;
  workspace?: string;
  onOpenDoc?: (path: string, name: string) => void;
  refreshTrigger?: number;
  onReference?: (entries: FileEntry[]) => void;
}

function useIsDesktop(): boolean {
  const [isDesktop, setIsDesktop] = useState(() =>
    typeof window !== "undefined" && typeof window.matchMedia === "function"
      ? window.matchMedia("(min-width: 768px)").matches
      : true,
  );
  useEffect(() => {
    if (typeof window === "undefined" || typeof window.matchMedia !== "function") return;
    const mq = window.matchMedia("(min-width: 768px)");
    const onChange = (e: MediaQueryListEvent) => setIsDesktop(e.matches);
    setIsDesktop(mq.matches);
    mq.addEventListener("change", onChange);
    return () => mq.removeEventListener("change", onChange);
  }, []);
  return isDesktop;
}

function useFileTree(workspace?: string, enabled: boolean = true) {
  const [entries, setEntries] = useState<FileEntry[]>([]);
  const [selectedPath, setSelectedPath] = useState<string | null>(null);
  const [fileContent, setFileContent] = useState<string | null>(null);
  const [fileError, setFileError] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [refreshKey, setRefreshKey] = useState(0);
  const [treeError, setTreeError] = useState(false);
  const request = useRef(0);
  const currentWorkspace = useRef(workspace);
  if (currentWorkspace.current !== workspace) {
    currentWorkspace.current = workspace;
    request.current++;
  }
  useEffect(
    () => () => {
      request.current++;
    },
    [],
  );

  const isAbsolute = !!workspace;
  const rootPath = workspace || "";

  useEffect(() => {
    if (!enabled) return;
    const controller = new AbortController();
    setTreeError(false);
    setLoading(true);
    getTree(rootPath, 2, isAbsolute, controller.signal)
      .then((data) => {
        if (!controller.signal.aborted) setEntries(data);
      })
      .catch(() => {
        if (!controller.signal.aborted) setTreeError(true);
      })
      .finally(() => {
        if (!controller.signal.aborted) setLoading(false);
      });
    return () => controller.abort();
  }, [workspace, rootPath, isAbsolute, refreshKey, enabled]);

  useEffect(() => {
    setEntries([]);
    setSelectedPath(null);
    setFileContent(null);
    setFileError(null);
  }, [workspace]);

  const refresh = () => setRefreshKey((k) => k + 1);

  const clearSelected = () => {
    request.current++;
    setSelectedPath(null);
    setFileContent(null);
    setFileError(null);
  };

  const handleSelect = async (path: string) => {
    const id = ++request.current;
    setSelectedPath(path);
    setFileContent(null);
    setFileError(null);
    // 图片走 /files/image 预览，不需要读文本内容；否则二进制文件 read 必然 400
    if (isImageFile(path)) return;
    try {
      const result: FileContent = await readFile(path, isAbsolute);
      if (id !== request.current) return;
      if (result.truncated) {
        setFileContent(result.message || "(truncated)");
      } else {
        setFileContent(result.content);
      }
    } catch (e: unknown) {
      if (id !== request.current) return;
      // ApiError 的 message 即后端 detail，透传便于排查
      const detail = e instanceof Error && e.message && e.message !== "Unauthorized" ? e.message : null;
      setFileError(
        detail ? `${i18n.t("fileBrowser.readFailed")}: ${detail}` : i18n.t("fileBrowser.readFailed"),
      );
    }
  };

  return {
    entries,
    selectedPath,
    fileContent,
    fileError,
    loading,
    treeError,
    handleSelect,
    clearSelected,
    refresh,
    absolute: isAbsolute,
  };
}

// --- Collapsible Section ---
function CollapsibleSection({
  title,
  icon,
  defaultOpen = true,
  extra,
  children,
}: {
  title: string;
  icon?: React.ReactNode;
  defaultOpen?: boolean;
  extra?: React.ReactNode;
  children: React.ReactNode;
}) {
  const [open, setOpen] = useState(defaultOpen);
  return (
    <div className="border-t border-[var(--border)]">
      <div
        onClick={() => setOpen((o) => !o)}
        className="flex items-center justify-between px-2 py-1 cursor-pointer hover:bg-[var(--bg-tertiary)] transition-colors select-none"
      >
        <div className="flex items-center gap-1.5">
          {open ? (
            <ChevronDown size={11} className="text-[var(--text-tertiary)]" />
          ) : (
            <ChevronRight size={11} className="text-[var(--text-tertiary)]" />
          )}
          {icon}
          <span className="text-[11px] font-semibold uppercase tracking-wider text-[var(--text-secondary)]">
            {title}
          </span>
        </div>
        {extra}
      </div>
      {open && children}
    </div>
  );
}

function FilePreview({
  selectedPath,
  fileContent,
  fileError,
  absolute,
  onRetry,
}: {
  selectedPath: string | null;
  fileContent: string | null;
  fileError: string | null;
  absolute: boolean;
  onRetry: () => void;
}) {
  const { t } = useTranslation();
  const [previewImage, setPreviewImage] = useState<string | null>(null);
  const [copied, setCopied] = useState(false);
  const [imageError, setImageError] = useState(false);
  const [imageVersion, setImageVersion] = useState(0);
  useEffect(() => {
    setImageError(false);
    setPreviewImage(null);
  }, [selectedPath, absolute]);
  const copyContent = async () => {
    if (fileContent === null) return;
    await navigator.clipboard.writeText(fileContent);
    setCopied(true);
    window.setTimeout(() => setCopied(false), 1500);
  };
  if (!selectedPath) return null;

  return (
    <>
      <div className="border-t border-[var(--border)] flex flex-col" style={{ maxHeight: "30%" }}>
        <div className="flex items-center gap-1 border-b border-[var(--border)] p-2 text-xs font-medium text-[var(--accent)]">
          <span className="min-w-0 flex-1 truncate">{selectedPath}</span>
          {fileContent !== null && (
            <button
              type="button"
              onClick={copyContent}
              className="inline-flex shrink-0 items-center gap-1 rounded px-1.5 py-0.5 text-[var(--text-secondary)] hover:bg-[var(--bg-tertiary)] hover:text-[var(--text-primary)]"
              title={i18n.language.startsWith("zh") ? "复制全部内容" : "Copy all"}
            >
              {copied ? <Check size={13} className="text-[var(--success)]" /> : <Copy size={13} />}
              {copied
                ? i18n.language.startsWith("zh")
                  ? "已复制"
                  : "Copied"
                : i18n.language.startsWith("zh")
                  ? "复制全部"
                  : "Copy all"}
            </button>
          )}
        </div>
        <div className="overflow-y-auto p-2 flex-1">
          {fileError ? (
            <div className="text-xs text-[var(--danger)]">
              {fileError}{" "}
              <button className="underline" onClick={onRetry}>
                {i18n.language.startsWith("zh") ? "重试" : "Retry"}
              </button>
            </div>
          ) : isImageFile(selectedPath) && imageError ? (
            <div className="text-xs text-[var(--danger)]">
              {t("fileBrowser.readFailed")}{" "}
              <button
                className="underline"
                onClick={() => {
                  setImageError(false);
                  setImageVersion((v) => v + 1);
                }}
              >
                {i18n.language.startsWith("zh") ? "重试" : "Retry"}
              </button>
            </div>
          ) : isImageFile(selectedPath) ? (
            <img
              key={imageVersion}
              onError={() => setImageError(true)}
              src={`${getImageUrl(selectedPath, absolute)}&previewRetry=${imageVersion}`}
              alt={selectedPath}
              className="max-w-full max-h-[200px] object-contain rounded-lg mx-auto cursor-zoom-in"
              onClick={() => setPreviewImage(getImageUrl(selectedPath, absolute))}
            />
          ) : fileContent !== null ? (
            <pre className="text-xs leading-relaxed whitespace-pre-wrap text-[var(--text-primary)] font-mono">
              {fileContent}
            </pre>
          ) : (
            <div className="text-xs text-[var(--text-secondary)]">{t("common.loading")}</div>
          )}
        </div>
      </div>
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
    </>
  );
}

// --- File Search Results (flat list) ---
function SearchResults({
  results,
  busy,
  query,
  onSelect,
  selectedPath,
  onOpenDoc,
}: {
  results: FileEntry[];
  busy: boolean;
  query: string;
  onSelect: (path: string) => void;
  selectedPath: string | null;
  onOpenDoc?: (path: string, name: string) => void;
}) {
  const WORKSPACE_EXTS = new Set([
    ".xlsx",
    ".docx",
    ".pptx",
    ".html",
    ".md",
    ".py",
    ".ts",
    ".tsx",
    ".js",
    ".jsx",
    ".json",
    ".go",
    ".rs",
    ".java",
    ".c",
    ".cpp",
    ".h",
    ".css",
    ".scss",
    ".vue",
    ".svelte",
    ".sh",
    ".bash",
    ".yaml",
    ".yml",
    ".toml",
    ".sql",
    ".txt",
    ".xml",
  ]);
  const isWorkspaceFile = (name: string) => {
    const ext = name.split(".").pop()?.toLowerCase();
    return ext ? WORKSPACE_EXTS.has("." + ext) : false;
  };

  if (busy) {
    return (
      <div className="text-xs p-3 text-[var(--text-secondary)] flex items-center gap-1.5">
        <RefreshCw size={11} className="animate-spin" />
        搜索中…
      </div>
    );
  }

  if (results.length === 0) {
    return (
      <div className="text-xs p-3 text-center text-[var(--text-tertiary)] italic">
        未找到匹配 "{query}" 的文件
      </div>
    );
  }

  return (
    <div>
      <div className="text-[10px] px-2 py-1 text-[var(--text-tertiary)] uppercase tracking-wider">
        {results.length} 个结果
      </div>
      {results.map((entry) => {
        const isDir = entry.type === "directory";
        const isSelected = selectedPath === entry.path;
        return (
          <div
            key={entry.path}
            onClick={() => onSelect(entry.path)}
            title={entry.path}
            className={cn(
              "group flex items-center gap-1.5 pr-2 py-1 cursor-pointer text-xs rounded-md transition-colors mx-0.5",
              isSelected
                ? "bg-[var(--brand-bg)] text-[var(--brand)]"
                : "text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)]",
            )}
          >
            <span className="shrink-0 ml-1">
              {isDir ? (
                <Folder size={13} className="text-[var(--warning)]" />
              ) : isImageFile(entry.name) ? (
                <ImageIcon size={13} className="text-[var(--accent)]" />
              ) : (
                <FileText size={13} className="text-[var(--text-tertiary)]" />
              )}
            </span>
            <span className="flex-1 truncate">
              <span className="font-medium">{entry.name}</span>
              <span className="text-[var(--text-tertiary)] ml-1 text-[10px]">
                {entry.path.includes("/") ? entry.path.substring(0, entry.path.lastIndexOf("/")) : ""}
              </span>
            </span>
            {!isDir && onOpenDoc && isWorkspaceFile(entry.name) && (
              <button
                onClick={(e) => {
                  e.stopPropagation();
                  onOpenDoc(entry.path, entry.name);
                }}
                className="opacity-100 md:opacity-0 md:group-hover:opacity-100 shrink-0 p-0.5 rounded text-[var(--accent)] hover:bg-[var(--accent-bg)] transition-all mr-1"
              >
                <FileText size={12} />
              </button>
            )}
          </div>
        );
      })}
    </div>
  );
}

// --- File Search Bar ---
function FileSearchBar({ value, onChange }: { value: string; onChange: (v: string) => void }) {
  return (
    <div className="px-2 py-1.5 border-b border-[var(--border)]">
      <div className="relative">
        <Search
          size={12}
          className="absolute left-2 top-1/2 -translate-y-1/2 text-[var(--text-tertiary)] pointer-events-none"
        />
        <input
          type="text"
          value={value}
          onChange={(e) => onChange(e.target.value)}
          placeholder="搜索文件… (至少2字)"
          className="w-full text-xs pl-7 pr-7 py-1.5 rounded-md border border-[var(--border)] bg-[var(--bg-primary)] text-[var(--text-primary)] placeholder:text-[var(--text-tertiary)] outline-none focus:border-[var(--brand)] focus:ring-1 focus:ring-[var(--brand)]/30 transition-all"
        />
        {value && (
          <button
            onClick={() => onChange("")}
            className="absolute right-1.5 top-1/2 -translate-y-1/2 p-0.5 rounded text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)] transition-colors"
          >
            <X size={12} />
          </button>
        )}
      </div>
    </div>
  );
}

export default function FileBrowser(props: Props) {
  return <WorkspaceBrowser key={props.workspace || ""} {...props} />;
}

function WorkspaceBrowser({
  collapsed,
  onToggle,
  sessionId,
  workspace,
  onOpenDoc,
  refreshTrigger,
  onReference,
}: Props) {
  const { t } = useTranslation();
  const isDesktop = useIsDesktop();
  const tree = useFileTree(workspace, !collapsed);
  const git = useGitStatus(workspace, !!sessionId && !collapsed);
  const marks = useMemo(() => gitMarks(git.status, workspace), [git.status, workspace]);
  const [preferenceState, setPreferenceState] = useState(() => ({
    workspace,
    value: readPreferences(workspace),
  }));
  const preferences =
    preferenceState.workspace === workspace ? preferenceState.value : readPreferences(workspace);
  const updatePreferences = (update: (value: BrowserPreferences) => BrowserPreferences) => {
    const next = update(preferences);
    writePreferences(workspace, next);
    setPreferenceState({ workspace, value: next });
  };
  useEffect(() => {
    if (!collapsed) setPreferenceState({ workspace, value: readPreferences(workspace) });
  }, [collapsed, workspace]);
  const [reveal, setReveal] = useState<{ path: string }>();
  const [collapseKey, setCollapseKey] = useState(0);
  const [createRequest, setCreateRequest] = useState<{ id: number; type: "file" | "directory" }>();
  const zh = i18n.language.startsWith("zh");
  const label = (cn: string, en: string) => (zh ? cn : en);
  const toggleFavorite = (entry: FileEntry) =>
    updatePreferences((p) => ({
      ...p,
      favorites: p.favorites.some((e) => e.path === entry.path)
        ? p.favorites.filter((e) => e.path !== entry.path)
        : uniqueEntries([entry, ...p.favorites]),
    }));
  const remember = (path: string) => {
    const entry: FileEntry = { path, name: path.split("/").pop() || path, type: "file" };
    updatePreferences((p) => ({ ...p, recent: uniqueEntries([entry, ...p.recent]).slice(0, 20) }));
  };
  const openDocument =
    onOpenDoc &&
    ((path: string, name: string) => {
      remember(path);
      onOpenDoc(path, name);
    });
  const select = (path: string) => {
    if (searchResults?.some((e) => e.path === path && e.type === "directory")) return;
    remember(path);
    void tree.handleSelect(path);
  };
  // ── File search ──
  const [searchQuery, setSearchQuery] = useState("");
  const [searchResults, setSearchResults] = useState<FileEntry[] | null>(null);
  const [searchBusy, setSearchBusy] = useState(false);
  const isAbsolute = !!workspace;

  const toolbar = (
    <>
      {(
        [
          [
            FilePlus,
            label("新建文件", "New file"),
            () => setCreateRequest((r) => ({ id: (r?.id || 0) + 1, type: "file" })),
          ],
          [
            FolderPlus,
            label("新建文件夹", "New folder"),
            () => setCreateRequest((r) => ({ id: (r?.id || 0) + 1, type: "directory" })),
          ],
          [
            ChevronsUp,
            label("全部折叠", "Collapse all"),
            () => {
              setReveal(undefined);
              setCollapseKey((k) => k + 1);
            },
          ],
          [
            preferences.showCaches ? EyeOff : Eye,
            preferences.showCaches ? label("隐藏缓存", "Hide caches") : label("显示缓存", "Show caches"),
            () => updatePreferences((p) => ({ ...p, showCaches: !p.showCaches })),
          ],
        ] as const
      ).map(([Icon, title, action]) => (
        <button
          key={title}
          type="button"
          disabled={!!searchResults || tree.loading}
          title={title}
          aria-label={title}
          onClick={action}
          className="p-1 rounded text-[var(--text-secondary)] hover:bg-[var(--bg-tertiary)]"
        >
          <Icon size={14} />
        </button>
      ))}
    </>
  );
  const lists = (
    <>
      {(
        [
          [label("收藏", "Favorites"), preferences.favorites, true],
          [label("最近打开", "Recent"), preferences.recent, false],
        ] as const
      ).map(
        ([title, entries, favorite]) =>
          entries.length > 0 && (
            <CollapsibleSection
              key={title}
              defaultOpen={false}
              title={`${title} · ${entries.length}`}
              extra={
                !favorite && entries.length > 0 ? (
                  <button
                    title={label("清空最近", "Clear recent")}
                    aria-label={label("清空最近", "Clear recent")}
                    onClick={(e) => {
                      e.stopPropagation();
                      updatePreferences((p) => ({ ...p, recent: [] }));
                    }}
                  >
                    <Trash2 size={12} />
                  </button>
                ) : undefined
              }
            >
              {entries.map((entry) => (
                <div
                  key={entry.path}
                  className="group flex items-center gap-1 px-3 py-1 text-xs hover:bg-[var(--bg-tertiary)]"
                >
                  <button
                    className="flex flex-1 min-w-0 items-center gap-1 text-left text-[var(--text-primary)]"
                    title={entry.path}
                    onClick={() => {
                      if (entry.type === "directory") {
                        setSearchQuery("");
                        if (
                          entry.path
                            .split("/")
                            .some((name) => isCacheEntry({ name, path: name, type: "directory" }))
                        )
                          updatePreferences((p) => ({ ...p, showCaches: true }));
                        setReveal({ path: entry.path });
                      } else select(entry.path);
                    }}
                  >
                    {entry.type === "directory" ? (
                      <Folder size={14} className="text-[var(--warning)]" />
                    ) : (
                      <FileTypeIcon name={entry.name} />
                    )}
                    <span className="truncate">{entry.name}</span>
                  </button>
                  {favorite && (
                    <button
                      title={label("取消收藏", "Remove favorite")}
                      aria-label={label("取消收藏", "Remove favorite")}
                      onClick={() => toggleFavorite(entry)}
                    >
                      <Star size={12} className="text-[var(--warning)]" />
                    </button>
                  )}
                </div>
              ))}
            </CollapsibleSection>
          ),
      )}
    </>
  );

  // Debounced search with request cancellation
  useEffect(() => {
    const q = searchQuery.trim();
    if (q.length < 2) {
      // Need at least 2 chars — clear results and show hint for single char
      setSearchResults(null);
      setSearchBusy(false);
      return;
    }
    setSearchBusy(true);

    const controller = new AbortController();

    const timer = setTimeout(async () => {
      try {
        const results = await searchFiles(q, isAbsolute, 200, workspace || undefined, controller.signal);
        setSearchResults(results);
      } catch (err) {
        // Ignore abort errors — a newer request is in flight
        if (err instanceof DOMException && err.name === "AbortError") return;
        setSearchResults([]);
      } finally {
        // Only clear busy if this request wasn't aborted
        if (!controller.signal.aborted) {
          setSearchBusy(false);
        }
      }
    }, 150);

    return () => {
      controller.abort();
      clearTimeout(timer);
    };
  }, [searchQuery, isAbsolute, workspace]);

  // Auto-refresh when parent triggers (e.g. AI created/modified files)
  useEffect(() => {
    if (refreshTrigger !== undefined && refreshTrigger > 0) {
      tree.refresh();
      void git.load();
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [refreshTrigger]);

  if (collapsed) return null;

  if (isDesktop) {
    return (
      /* Desktop: inline sidebar */
      <div className="hidden md:flex flex-col border-l border-[var(--border)] bg-[var(--bg-secondary)] w-80 shrink-0 overflow-y-auto">
        {/* Header */}
        <div className="p-2 flex items-center justify-between border-b border-[var(--border)]">
          <span className="text-xs font-semibold text-[var(--text-primary)]">{t("fileBrowser.files")}</span>
          <div className="flex items-center gap-0.5">
            {toolbar}
            <button
              onClick={() => {
                tree.refresh();
                void git.load();
              }}
              className="p-1 rounded text-[var(--text-secondary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)] transition-colors"
              title={i18n.t("fileBrowser.refresh")}
            >
              <RefreshCw size={14} />
            </button>
            <button
              onClick={onToggle}
              className="p-1 rounded text-[var(--text-secondary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)] transition-colors"
              title={i18n.t("fileBrowser.close")}
            >
              <PanelRightClose size={14} />
            </button>
          </div>
        </div>

        {/* Search bar */}
        <FileSearchBar value={searchQuery} onChange={setSearchQuery} />

        {/* Files / Search results */}
        <div className="overflow-y-auto" style={{ flex: "1 1 auto" }}>
          {lists}
          {tree.treeError && (
            <div className="p-2 text-xs text-[var(--danger)]">
              {label("加载失败", "Loading failed")}{" "}
              <button
                className="underline"
                onClick={() => {
                  tree.refresh();
                  void git.load();
                }}
              >
                {label("重试", "Retry")}
              </button>
            </div>
          )}
          {searchResults ? (
            <SearchResults
              results={searchResults}
              busy={searchBusy}
              query={searchQuery.trim()}
              onSelect={select}
              selectedPath={tree.selectedPath}
              onOpenDoc={openDocument}
            />
          ) : tree.loading && tree.entries.length === 0 ? (
            <div className="text-xs p-3 text-[var(--text-secondary)]">{t("common.loading")}</div>
          ) : (
            <FileTree
              key={workspace || ""}
              entries={tree.entries}
              onSelect={select}
              onClearSelection={tree.clearSelected}
              selectedPath={tree.selectedPath}
              absolute={tree.absolute}
              rootPath={workspace || ""}
              onOpenDoc={openDocument}
              onRefresh={() => {
                tree.refresh();
                void git.load();
              }}
              reveal={reveal}
              showCaches={preferences.showCaches}
              collapseKey={collapseKey}
              createRequest={createRequest}
              gitMarks={marks}
              favorites={preferences.favorites}
              onFavorite={toggleFavorite}
              onReference={
                onReference &&
                ((entries) => {
                  onReference(entries);
                  if (!isDesktop) onToggle();
                })
              }
            />
          )}
        </div>

        {/* File preview */}
        <FilePreview
          selectedPath={tree.selectedPath}
          fileContent={tree.fileContent}
          fileError={tree.fileError}
          absolute={tree.absolute}
          onRetry={() => tree.selectedPath && tree.handleSelect(tree.selectedPath)}
        />

        {/* Git Changes */}
        <ErrorBoundary>
          {sessionId && <GitChanges workspace={workspace} collapsible sharedStatus={git} />}
        </ErrorBoundary>

        {/* Molts */}
        <ErrorBoundary>{sessionId && <MoltTimeline sessionId={sessionId} collapsible />}</ErrorBoundary>
      </div>
    );
  }

  return (
    /* Mobile: overlay drawer */
    <div className="md:hidden">
      <div
        className="fixed inset-0 z-40 bg-[var(--bg-overlay)] backdrop-blur-sm animate-fade-in"
        onClick={onToggle}
      />
      <div className="fixed bottom-0 left-0 right-0 z-50 bg-[var(--bg-secondary)] border-t border-[var(--border)] rounded-t-2xl shadow-[var(--shadow-lg)] animate-slide-up max-h-[75vh] flex flex-col">
        <div className="flex items-center justify-between px-4 py-3 border-b border-[var(--border-subtle)]">
          <span className="text-sm font-semibold text-[var(--text-primary)]">{t("fileBrowser.files")}</span>
          <div className="flex items-center gap-1">
            {toolbar}
            <button
              onClick={() => {
                tree.refresh();
                void git.load();
              }}
              className="p-1.5 rounded-lg text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)] transition-colors"
              title={i18n.t("fileBrowser.refresh")}
            >
              <RefreshCw size={15} />
            </button>
            <button
              onClick={onToggle}
              className="p-1.5 rounded-lg text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)] transition-colors"
            >
              <X size={16} />
            </button>
          </div>
        </div>
        <FileSearchBar value={searchQuery} onChange={setSearchQuery} />
        <div className="flex-1 overflow-y-auto">
          {/* Mobile: show search results or file tree */}
          {lists}
          {tree.treeError && (
            <div className="p-2 text-xs text-[var(--danger)]">
              {label("加载失败", "Loading failed")}{" "}
              <button
                className="underline"
                onClick={() => {
                  tree.refresh();
                  void git.load();
                }}
              >
                {label("重试", "Retry")}
              </button>
            </div>
          )}
          {searchResults ? (
            <SearchResults
              results={searchResults}
              busy={searchBusy}
              query={searchQuery.trim()}
              onSelect={select}
              selectedPath={tree.selectedPath}
              onOpenDoc={openDocument}
            />
          ) : tree.loading && tree.entries.length === 0 ? (
            <div className="text-xs p-3 text-[var(--text-secondary)]">{t("common.loading")}</div>
          ) : (
            <FileTree
              key={workspace || ""}
              entries={tree.entries}
              onSelect={select}
              onClearSelection={tree.clearSelected}
              selectedPath={tree.selectedPath}
              absolute={tree.absolute}
              rootPath={workspace || ""}
              onOpenDoc={openDocument}
              onRefresh={() => {
                tree.refresh();
                void git.load();
              }}
              reveal={reveal}
              showCaches={preferences.showCaches}
              collapseKey={collapseKey}
              createRequest={createRequest}
              gitMarks={marks}
              favorites={preferences.favorites}
              onFavorite={toggleFavorite}
              onReference={
                onReference &&
                ((entries) => {
                  onReference(entries);
                  if (!isDesktop) onToggle();
                })
              }
            />
          )}
          <FilePreview
            selectedPath={tree.selectedPath}
            fileContent={tree.fileContent}
            fileError={tree.fileError}
            absolute={tree.absolute}
            onRetry={() => tree.selectedPath && tree.handleSelect(tree.selectedPath)}
          />
          <ErrorBoundary>
            {sessionId && <GitChanges workspace={workspace} sharedStatus={git} />}
          </ErrorBoundary>
          <ErrorBoundary>{sessionId && <MoltTimeline sessionId={sessionId} />}</ErrorBoundary>
        </div>
      </div>
    </div>
  );
}

// Minimal error boundary
import { Component, ReactNode } from "react";
interface EBState {
  hasError: boolean;
}
class ErrorBoundary extends Component<{ children: ReactNode }, EBState> {
  state: EBState = { hasError: false };
  static getDerivedStateFromError(): EBState {
    return { hasError: true };
  }
  render() {
    if (this.state.hasError) return null;
    return this.props.children;
  }
}
