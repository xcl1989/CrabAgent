import { createPortal } from "react-dom";
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { useTranslation } from "react-i18next";
import {
  Check,
  ChevronDown,
  ChevronRight,
  Copy,
  ExternalLink,
  Folder,
  FolderOpen,
  FolderPlus,
  Loader2,
  Ellipsis,
  MessageSquarePlus,
  Pencil,
  Star,
  Trash2,
  X,
} from "lucide-react";
import {
  FileEntry,
  createEntry,
  deleteFile,
  getDownloadUrl,
  getMediaKind,
  getTree,
  moveEntries,
  renameFile,
} from "../api/files";
import { cn } from "../lib/cn";
import { ConfirmDialog, toast } from "./ui";
import { FileTypeIcon } from "./FileTypeIcon";
import {
  dragEntries,
  expansionKey,
  gitMark,
  rangeSelection,
  readExpansion,
  sortVisible,
  visibleEntries,
  writeExpansion,
} from "./fileTreeHelper";

interface Props {
  entries: FileEntry[];
  onSelect: (path: string) => void;
  onClearSelection?: () => void;
  selectedPath: string | null;
  depth?: number;
  absolute?: boolean;
  rootPath?: string;
  onOpenDoc?: (path: string, name: string) => void;
  onRefresh?: () => void;
  reveal?: { path: string };
  showCaches?: boolean;
  collapseKey?: number;
  createRequest?: { id: number; type: "file" | "directory" };
  gitMarks?: ReadonlyMap<string, string>;
  favorites?: FileEntry[];
  onFavorite?: (entry: FileEntry) => void;
  onReference?: (entries: FileEntry[]) => void;
}
const extensions = new Set(
  ".xlsx .docx .pptx .html .md .py .ts .tsx .js .jsx .json .go .rs .java .c .cpp .h .css .scss .vue .svelte .sh .bash .yaml .yml .toml .sql .txt .xml".split(
    " ",
  ),
);
const join = (parent: string, name: string) => (parent ? `${parent.replace(/\/$/, "")}/${name}` : name);
const parent = (path: string) => {
  const i = path.lastIndexOf("/");
  return i === 0 ? "/" : i < 0 ? "" : path.slice(0, i);
};

export default function FileTree({
  entries,
  onSelect,
  onClearSelection,
  selectedPath,
  absolute = false,
  rootPath = "",
  onOpenDoc,
  onRefresh,
  showCaches = false,
  collapseKey,
  createRequest,
  reveal,
  gitMarks,
  favorites = [],
  onFavorite,
  onReference,
}: Props) {
  const { i18n } = useTranslation();
  const en = i18n.language?.toLowerCase().startsWith("en");
  const t = (zh: string, english: string) => (en ? english : zh);
  const key = expansionKey(rootPath, absolute);
  // A keyed inner instance prevents old workspace requests and persistence effects crossing roots.
  return (
    <TreeRoot
      key={key}
      {...{
        entries,
        onSelect,
        onClearSelection,
        selectedPath,
        absolute,
        rootPath,
        onOpenDoc,
        onRefresh,
        showCaches,
        collapseKey,
        createRequest,
        reveal,
        gitMarks,
        favorites,
        onFavorite,
        onReference,
        storageKey: key,
        t,
      }}
    />
  );
}

type InnerProps = Props & {
  absolute: boolean;
  rootPath: string;
  showCaches: boolean;
  favorites: FileEntry[];
  storageKey: string;
  t: (zh: string, en: string) => string;
};
function TreeRoot({
  entries,
  onSelect,
  onClearSelection,
  selectedPath,
  absolute,
  rootPath,
  onOpenDoc,
  onRefresh,
  showCaches,
  collapseKey,
  createRequest,
  reveal,
  gitMarks,
  favorites,
  onFavorite,
  onReference,
  storageKey,
  t,
}: InnerProps) {
  const [expanded, setExpanded] = useState(() => readExpansion(storageKey));
  const treeRef = useRef<HTMLDivElement>(null);
  const pendingReveal = useRef<string | null>(null);
  useEffect(() => {
    if (!reveal) return;
    pendingReveal.current = reveal.path;
    setExpanded((old) => {
      const next = new Set(old);
      for (let path = reveal.path; path && path !== rootPath; path = parent(path)) {
        next.add(path);
        if (path === parent(path)) break;
      }
      return next;
    });
    setSelected(new Set([reveal.path]));
  }, [reveal, rootPath]);
  const expandedRef = useRef(expanded);
  expandedRef.current = expanded;
  const [children, setChildren] = useState<Map<string, FileEntry[]>>(new Map());
  const childrenRef = useRef(children);
  childrenRef.current = children;
  const [loading, setLoading] = useState<Set<string>>(new Set());
  const [errors, setErrors] = useState<Map<string, string>>(new Map());
  const requests = useRef(new Map<string, AbortController>());
  const [selected, setSelected] = useState<Set<string>>(new Set());
  const anchor = useRef<string | null>(null);
  const [creating, setCreating] = useState<{ path: string; type: "file" | "directory" } | null>(null);
  const [name, setName] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [dragged, setDragged] = useState<string[]>([]);
  const [dragOver, setDragOver] = useState<string | null>(null);
  const [deleteTarget, setDeleteTarget] = useState<string | null>(null);
  const [menu, setMenu] = useState<{ entry: FileEntry; x: number; y: number } | null>(null);
  const [rename, setRename] = useState<{ entry: FileEntry; value: string } | null>(null);
  const collapseSeen = useRef(collapseKey);
  const createSeen = useRef(createRequest?.id);
  useEffect(() => {
    writeExpansion(storageKey, expanded);
  }, [storageKey, expanded]);
  useEffect(() => {
    if (collapseSeen.current !== collapseKey) {
      collapseSeen.current = collapseKey;
      setExpanded(new Set());
      setSelected(new Set());
      setCreating(null);
      if (treeRef.current?.parentElement) treeRef.current.parentElement.scrollTop = 0;
    }
  }, [collapseKey]);
  useEffect(() => {
    if (createRequest && createSeen.current !== createRequest.id) {
      createSeen.current = createRequest.id;
      if (treeRef.current?.parentElement) treeRef.current.parentElement.scrollTop = 0;
      setCreating({ path: rootPath, type: createRequest.type });
      setName("");
      setError(null);
    }
  }, [createRequest, rootPath]);
  useEffect(
    () => () => {
      requests.current.forEach((c) => c.abort());
      requests.current.clear();
    },
    [],
  );
  useEffect(() => {
    if (!menu) return;
    const close = () => setMenu(null);
    const closeOnScroll = (e: Event) => {
      if (!(e.target instanceof Element && e.target.closest('[role="menu"]'))) close();
    };
    const escape = (e: KeyboardEvent) => {
      if (e.key === "Escape") {
        e.preventDefault();
        e.stopPropagation();
        close();
      }
    };
    document.addEventListener("keydown", escape);
    window.addEventListener("click", close);
    window.addEventListener("scroll", closeOnScroll, true);
    window.addEventListener("resize", close);
    return () => {
      document.removeEventListener("keydown", escape);
      window.removeEventListener("click", close);
      window.removeEventListener("scroll", closeOnScroll, true);
      window.removeEventListener("resize", close);
    };
  }, [menu]);
  const load = useCallback(
    async (path: string) => {
      requests.current.get(path)?.abort();
      const controller = new AbortController();
      requests.current.set(path, controller);
      setLoading((s) => new Set(s).add(path));
      setErrors((s) => {
        const n = new Map(s);
        n.delete(path);
        return n;
      });
      try {
        const data = await getTree(path, 1, absolute, controller.signal);
        if (requests.current.get(path) !== controller || controller.signal.aborted) return;
        setChildren((s) => new Map(s).set(path, data));
      } catch (cause) {
        if (requests.current.get(path) === controller && !controller.signal.aborted)
          setErrors((s) =>
            new Map(s).set(path, cause instanceof Error ? cause.message : t("加载失败", "Load failed")),
          );
      } finally {
        if (requests.current.get(path) === controller) {
          requests.current.delete(path);
          setLoading((s) => {
            const n = new Set(s);
            n.delete(path);
            return n;
          });
        }
      }
    },
    [absolute],
  ); // language is only a fallback for non-Error throws
  // Entries with children are authoritative; refresh lazy-loaded expanded directories too.
  useEffect(() => {
    const supplied = new Map<string, FileEntry[]>();
    const collect = (items: FileEntry[]) =>
      items.forEach((e) => {
        if (e.type === "directory" && e.children !== undefined) {
          supplied.set(e.path, e.children);
          collect(e.children);
        }
      });
    collect(entries);
    supplied.forEach((_v, path) => {
      requests.current.get(path)?.abort();
      requests.current.delete(path);
    });
    setLoading((s) => {
      const n = new Set(s);
      supplied.forEach((_v, path) => n.delete(path));
      return n;
    });
    setChildren((old) => {
      const next = new Map(old);
      supplied.forEach((v, k) => next.set(k, v));
      return next;
    });
    // Reload only previously loaded lazy directories that are still expanded.
    expandedRef.current.forEach((path) => {
      if (!supplied.has(path) && childrenRef.current.has(path)) void load(path);
    });
  }, [entries, load]);
  const visible = useMemo(
    () => visibleEntries(entries, expanded, children, showCaches),
    [entries, expanded, children, showCaches],
  );
  useEffect(() => {
    visible.forEach((e) => {
      if (
        e.type === "directory" &&
        expanded.has(e.path) &&
        !children.has(e.path) &&
        e.children === undefined &&
        !loading.has(e.path) &&
        !errors.has(e.path)
      )
        void load(e.path);
    });
  }, [visible, expanded, children, loading, errors, load]);
  useEffect(() => {
    if (!pendingReveal.current) return;
    const row = Array.from(treeRef.current?.querySelectorAll<HTMLElement>("[data-tree-path]") ?? []).find(
      (el) => el.dataset.treePath === pendingReveal.current,
    );
    if (row) {
      row.scrollIntoView?.({ block: "nearest" });
      pendingReveal.current = null;
    }
  }, [visible, reveal]);
  const toggle = (path: string) =>
    setExpanded((old) => {
      const next = new Set(old);
      next.has(path) ? next.delete(path) : next.add(path);
      return next;
    });
  const choose = (entry: FileEntry, event: React.MouseEvent) => {
    const isMedia = entry.type === "file" && !!getMediaKind(entry.name);
    const clear =
      !isMedia &&
      !event.metaKey &&
      !event.ctrlKey &&
      !event.shiftKey &&
      selected.size === 1 &&
      selected.has(entry.path);
    if (event.shiftKey) setSelected(rangeSelection(visible, anchor.current, entry.path));
    else if (event.metaKey || event.ctrlKey) {
      setSelected((old) => {
        const n = new Set(old);
        n.has(entry.path) ? n.delete(entry.path) : n.add(entry.path);
        return n;
      });
      anchor.current = entry.path;
    } else {
      setSelected(clear ? new Set() : new Set([entry.path]));
      anchor.current = entry.path;
    }
    if (clear || event.shiftKey || event.metaKey || event.ctrlKey) onClearSelection?.();
    else if (entry.type === "file") onSelect(entry.path);
  };
  const selectedEntries = visible.filter((e) => selected.has(e.path));
  const startCreate = (path: string, type: "file" | "directory") => {
    setCreating({ path, type });
    setName("");
    setError(null);
    if (path !== rootPath) setExpanded((s) => new Set(s).add(path));
  };
  const refresh = (path?: string) => {
    onRefresh?.();
    if (path !== undefined && path !== rootPath) void load(path);
  };
  const validName = (value: string) => value !== "." && value !== ".." && !/[\\/\x00-\x1f]/.test(value);
  const create = async () => {
    if (!creating || !name.trim() || busy) return;
    if (!validName(name.trim())) {
      setError(t("名称不能包含路径", "Enter a name, not a path"));
      return;
    }
    setBusy(true);
    setError(null);
    try {
      await createEntry(join(creating.path, name.trim()), creating.type, absolute);
      const path = creating.path;
      const created = join(path, name.trim());
      pendingReveal.current = created;
      setSelected(new Set([created]));
      if (creating.type === "file") onSelect(created);
      setCreating(null);
      setName("");
      refresh(path);
    } catch (e) {
      setError(e instanceof Error ? e.message : t("创建失败", "Create failed"));
    } finally {
      setBusy(false);
    }
  };
  const move = async (destination: string) => {
    const paths = dragged;
    if (
      !paths.length ||
      paths.some((p) => destination === p || destination.startsWith(`${p}/`)) ||
      paths.every((p) => parent(p) === destination)
    )
      return;
    setBusy(true);
    try {
      await moveEntries(paths, destination, absolute);
      setSelected(new Set());
      refresh(destination);
      paths.forEach((p) => {
        const dir = parent(p);
        if (dir !== destination && dir !== rootPath && expandedRef.current.has(dir)) void load(dir);
      });
    } catch (e) {
      setError(e instanceof Error ? e.message : t("移动失败", "Move failed"));
    } finally {
      setBusy(false);
      setDragged([]);
    }
  };
  const input = (
    <div className="flex items-center gap-1 px-2 py-1">
      <input
        autoFocus
        value={name}
        disabled={busy}
        onChange={(e) => setName(e.target.value)}
        onKeyDown={(e) => {
          if (e.nativeEvent.isComposing) return;
          if (e.key === "Enter") {
            e.preventDefault();
            void create();
          }
          if (e.key === "Escape") {
            e.stopPropagation();
            setCreating(null);
          }
        }}
        placeholder={creating?.type === "file" ? t("文件名称", "File name") : t("文件夹名称", "Folder name")}
        className="min-w-0 flex-1 rounded border border-[var(--brand)] bg-[var(--bg-primary)] px-1.5 py-0.5 text-xs outline-none"
      />
      <button type="button" disabled={busy || !name.trim()} onClick={create} title={t("创建", "Create")}>
        <Check size={14} />
      </button>
      <button type="button" onClick={() => setCreating(null)} title={t("取消", "Cancel")}>
        <X size={14} />
      </button>
    </div>
  );
  const render = (items: FileEntry[], depth: number): React.ReactNode =>
    sortVisible(items, showCaches).map((entry) => {
      const dir = entry.type === "directory",
        open = expanded.has(entry.path),
        mark = gitMark(entry, gitMarks);
      return (
        <div key={entry.path}>
          <div
            data-tree-path={entry.path}
            draggable={!busy && !rename}
            onDragStart={(e) => {
              const list = selected.has(entry.path) ? selectedEntries : [entry];
              setDragged(list.map((x) => x.path));
              e.dataTransfer.effectAllowed = "copyMove";
              e.dataTransfer.setData("application/x-crab-paths", JSON.stringify(dragEntries(list)));
            }}
            onDragEnd={() => {
              setDragged([]);
              setDragOver(null);
            }}
            onDragOver={(e) => {
              if (dir && !dragged.includes(entry.path)) {
                e.preventDefault();
                e.stopPropagation();
                e.dataTransfer.dropEffect = "move";
                setDragOver(entry.path);
              }
            }}
            onDragLeave={() => setDragOver(null)}
            onDrop={(e) => {
              e.preventDefault();
              e.stopPropagation();
              if (dir) {
                setDragOver(null);
                void move(entry.path);
              }
            }}
            onContextMenu={(e) => {
              e.preventDefault();
              e.stopPropagation();
              setMenu({ entry, x: e.clientX, y: e.clientY });
            }}
            onClick={(e) => {
              choose(entry, e);
              if (dir && !e.metaKey && !e.ctrlKey && !e.shiftKey) toggle(entry.path);
            }}
            title={entry.path}
            style={{ paddingLeft: 8 + depth * 14 }}
            className={cn(
              "group flex cursor-pointer items-center gap-1.5 rounded-md py-1 pr-2 text-xs",
              dragOver === entry.path
                ? "bg-[var(--brand-bg)] ring-2 ring-inset ring-[var(--brand)]"
                : selected.has(entry.path) || selectedPath === entry.path
                  ? "bg-[var(--brand-bg)] text-[var(--brand)]"
                  : "text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)]",
            )}
          >
            <span className="w-3 shrink-0 text-[var(--text-tertiary)]">
              {dir && (open ? <ChevronDown size={12} /> : <ChevronRight size={12} />)}
            </span>
            {dir ? (
              open ? (
                <FolderOpen size={13} className="shrink-0 text-[var(--warning)]" />
              ) : (
                <Folder size={13} className="shrink-0 text-[var(--warning)]" />
              )
            ) : (
              <FileTypeIcon name={entry.name} />
            )}
            {rename?.entry.path === entry.path ? (
              <input
                autoFocus
                value={rename.value}
                onClick={(e) => e.stopPropagation()}
                onChange={(e) => setRename({ ...rename, value: e.target.value })}
                onKeyDown={(e) => {
                  if (e.nativeEvent.isComposing) return;
                  if (e.key === "Enter") {
                    e.preventDefault();
                    e.currentTarget.blur();
                  }
                  if (e.key === "Escape") {
                    e.stopPropagation();
                    setRename(null);
                  }
                }}
                onBlur={async () => {
                  const value = rename.value.trim();
                  setRename(null);
                  if (!value || value === entry.name) return;
                  if (!validName(value)) {
                    toast.error(t("名称不能包含路径", "Enter a name, not a path"));
                    return;
                  }
                  try {
                    await renameFile(entry.path, join(parent(entry.path), value), absolute);
                    refresh(parent(entry.path));
                  } catch (e) {
                    toast.error(e instanceof Error ? e.message : t("重命名失败", "Rename failed"));
                  }
                }}
                className="min-w-0 flex-1 rounded border border-[var(--brand)] bg-[var(--bg-primary)] px-1 text-xs"
              />
            ) : (
              <span className="min-w-0 flex-1 truncate">{entry.name}</span>
            )}
            {mark && (
              <span
                className={cn(
                  "shrink-0 font-mono text-[11px]",
                  ["A", "?"].includes(mark)
                    ? "text-[var(--success)]"
                    : ["D", "!"].includes(mark)
                      ? "text-[var(--danger)]"
                      : "text-[var(--warning)]",
                )}
                title={t("Git 变更", "Git change")}
              >
                {dir ? "●" : mark}
              </span>
            )}
            {!dir &&
              onOpenDoc &&
              extensions.has(entry.name.slice(entry.name.lastIndexOf(".")).toLowerCase()) && (
                <button
                  type="button"
                  onClick={(e) => {
                    e.stopPropagation();
                    onOpenDoc(entry.path, entry.name);
                  }}
                  className="hidden rounded p-0.5 group-hover:inline"
                  title={t("在工作区打开", "Open in workspace")}
                >
                  <ExternalLink size={12} />
                </button>
              )}
            {onReference && (
              <button
                type="button"
                onClick={(e) => {
                  e.stopPropagation();
                  onReference([entry]);
                }}
                className="hidden rounded p-0.5 hover:text-[var(--brand)] group-hover:inline"
                title={t("添加到对话", "Add to chat")}
                aria-label={t("添加到对话", "Add to chat")}
              >
                <MessageSquarePlus size={12} />
              </button>
            )}
            {dir && (
              <button
                type="button"
                onClick={(e) => {
                  e.stopPropagation();
                  startCreate(entry.path, "directory");
                }}
                className="hidden p-0.5 group-hover:inline"
                title={t("新建文件夹", "New folder")}
              >
                <FolderPlus size={12} />
              </button>
            )}
            <button
              type="button"
              className="md:hidden shrink-0 px-1.5 py-1"
              aria-label={t("更多操作", "More actions")}
              onClick={(e) => {
                e.stopPropagation();
                setMenu({ entry, x: e.clientX, y: e.clientY });
              }}
            >
              <Ellipsis size={15} />
            </button>
            <button
              type="button"
              onClick={(e) => {
                e.stopPropagation();
                setDeleteTarget(entry.path);
              }}
              className="hidden p-0.5 hover:text-[var(--danger)] group-hover:inline"
              title={t("删除", "Delete")}
            >
              <Trash2 size={12} />
            </button>
          </div>
          {dir && open && (
            <div>
              {loading.has(entry.path) && (
                <div className="flex items-center gap-1 px-3 py-1 text-xs text-[var(--text-tertiary)]">
                  <Loader2 size={11} className="animate-spin" />
                  {t("加载中", "Loading")}
                </div>
              )}
              {errors.has(entry.path) && (
                <button
                  type="button"
                  className="px-3 text-xs text-[var(--danger)]"
                  onClick={() => void load(entry.path)}
                >
                  {t("加载失败，点击重试", "Load failed, retry")}: {errors.get(entry.path)}
                </button>
              )}
              {render(children.get(entry.path) ?? entry.children ?? [], depth + 1)}
              {creating?.path === entry.path && input}
            </div>
          )}
        </div>
      );
    });
  async function copyPath(path: string) {
    try {
      if (navigator.clipboard?.writeText) return await navigator.clipboard.writeText(path);
      const input = document.createElement("textarea");
      input.value = path;
      input.style.cssText = "position:fixed;opacity:0";
      document.body.appendChild(input);
      try {
        input.select();
        if (!document.execCommand("copy")) throw new Error();
      } finally {
        input.remove();
      }
    } catch {
      toast.error(t("复制失败", "Copy failed"));
    }
  }
  const menuButton = (label: string, icon: React.ReactNode, action: () => void, danger = false) => (
    <button
      type="button"
      onClick={() => {
        setMenu(null);
        action();
      }}
      className={cn(
        "flex w-full items-center gap-2 px-3 py-1.5 text-left text-xs hover:bg-[var(--bg-tertiary)]",
        danger && "text-[var(--danger)]",
      )}
    >
      {icon}
      {label}
    </button>
  );
  return (
    <div
      ref={treeRef}
      className={cn(
        selectedEntries.length >= 2 ? "" : "pb-1",
        dragOver === rootPath && "bg-[var(--brand-bg)] ring-2 ring-inset ring-[var(--brand)]",
      )}
      onDragOver={(e) => {
        if (dragged.length) {
          e.preventDefault();
          e.dataTransfer.dropEffect = "move";
          setDragOver(rootPath);
        }
      }}
      onDragLeave={(e) => {
        if (!e.currentTarget.contains(e.relatedTarget as Node)) setDragOver(null);
      }}
      onDrop={(e) => {
        e.preventDefault();
        setDragOver(null);
        void move(rootPath);
      }}
      onContextMenu={(e) => {
        if (e.target === e.currentTarget) {
          e.preventDefault();
          setMenu({
            entry: { name: rootPath.split("/").pop() || rootPath, path: rootPath, type: "directory" },
            x: e.clientX,
            y: e.clientY,
          });
        }
      }}
    >
      {error && (
        <div className="mx-2 rounded bg-[var(--danger-bg)] px-2 py-1 text-xs text-[var(--danger)]">
          {error}
        </div>
      )}
      {creating?.path === rootPath && input}
      {visible.length ? (
        render(entries, 0)
      ) : (
        <div className="p-3 text-center text-xs italic text-[var(--text-tertiary)]">
          {t("空文件夹", "Empty folder")}
        </div>
      )}
      {selectedEntries.length >= 2 && (
        <div
          data-selection-bar
          className="sticky bottom-0 z-10 mt-1 flex items-center gap-2 border-t border-[var(--border)] bg-[var(--bg-secondary)]/95 backdrop-blur-sm px-2.5 py-1.5 text-xs text-[var(--text-secondary)] shadow-[0_-2px_8px_rgba(0,0,0,0.06)]"
        >
          <span className="font-medium tabular-nums">
            {t(`已选择 ${selectedEntries.length} 项`, `${selectedEntries.length} selected`)}
          </span>
          {onReference && (
            <button
              type="button"
              onClick={() => onReference(selectedEntries)}
              className="inline-flex items-center gap-1 rounded px-1.5 py-0.5 font-medium text-[var(--brand)] hover:bg-[var(--brand-bg)] transition-colors"
            >
              <MessageSquarePlus size={12} />
              {t("添加到对话", "Add to chat")}
            </button>
          )}
          <button
            type="button"
            onClick={() => {
              setSelected(new Set());
              onClearSelection?.();
            }}
            className="ml-auto rounded px-1.5 py-0.5 text-[var(--text-tertiary)] hover:bg-[var(--bg-tertiary)] hover:text-[var(--text-primary)] transition-colors"
          >
            {t("取消选择", "Clear")}
          </button>
        </div>
      )}
      {menu &&
        createPortal(
          <div
            role="menu"
            className="max-h-[85dvh] overflow-y-auto fixed z-[100] min-w-40 rounded-lg border border-[var(--border)] bg-[var(--bg-elevated)] py-1 text-[var(--text-primary)] shadow-[var(--shadow-lg)]"
            style={{
              left: Math.max(0, Math.min(menu.x, window.innerWidth - 180)),
              top: Math.max(0, Math.min(menu.y, window.innerHeight - 300)),
            }}
            onClick={(e) => e.stopPropagation()}
          >
            {menu.entry.type === "file" &&
              onOpenDoc &&
              extensions.has(menu.entry.name.slice(menu.entry.name.lastIndexOf(".")).toLowerCase()) &&
              menuButton(t("在工作区打开", "Open in workspace"), <ExternalLink size={13} />, () =>
                onOpenDoc(menu.entry.path, menu.entry.name),
              )}
            {absolute &&
              menu.entry.path.startsWith(rootPath.replace(/\/$/, "") + "/") &&
              menuButton(t("复制相对路径", "Copy relative path"), <Copy size={13} />, () =>
                copyPath(menu.entry.path.slice(rootPath.replace(/\/$/, "").length + 1)),
              )}
            {menuButton(t("复制路径", "Copy path"), <Copy size={13} />, () => copyPath(menu.entry.path))}
            {menu.entry.type === "file" &&
              menuButton(t("下载", "Download"), <ExternalLink size={13} />, () => {
                const a = document.createElement("a");
                a.href = getDownloadUrl(menu.entry.path, absolute);
                a.download = menu.entry.name;
                a.click();
              })}
            {menu.entry.path !== rootPath &&
              menuButton(t("重命名", "Rename"), <Pencil size={13} />, () =>
                setRename({ entry: menu.entry, value: menu.entry.name }),
              )}
            {menu.entry.type === "directory" && (
              <>
                {menuButton(t("新建文件", "New file"), <FolderPlus size={13} />, () =>
                  startCreate(menu.entry.path, "file"),
                )}
                {menuButton(t("新建文件夹", "New folder"), <FolderPlus size={13} />, () =>
                  startCreate(menu.entry.path, "directory"),
                )}
              </>
            )}
            {onFavorite &&
              menuButton(
                favorites.some((e) => e.path === menu.entry.path)
                  ? t("取消收藏", "Remove favorite")
                  : t("收藏", "Favorite"),
                <Star size={13} />,
                () => onFavorite(menu.entry),
              )}
            {onReference &&
              menuButton(t("添加到对话", "Add to chat"), <MessageSquarePlus size={13} />, () =>
                onReference(selected.has(menu.entry.path) ? selectedEntries : [menu.entry]),
              )}
            {menu.entry.path !== rootPath &&
              menuButton(
                t("删除", "Delete"),
                <Trash2 size={13} />,
                () => setDeleteTarget(menu.entry.path),
                true,
              )}
          </div>,
          document.body,
        )}
      <ConfirmDialog
        open={!!deleteTarget}
        onOpenChange={(open) => {
          if (!open) setDeleteTarget(null);
        }}
        title={t("删除项目", "Delete item")}
        description={
          deleteTarget
            ? t(
                `确定删除 ${deleteTarget.split("/").pop()} 吗？此操作无法撤销。`,
                `Delete ${deleteTarget.split("/").pop()}? This cannot be undone.`,
              )
            : ""
        }
        confirmText={t("删除", "Delete")}
        tone="danger"
        onConfirm={async () => {
          if (!deleteTarget) return;
          try {
            await deleteFile(deleteTarget, absolute);
            const dir = parent(deleteTarget);
            setDeleteTarget(null);
            setSelected(new Set());
            onClearSelection?.();
            refresh(dir);
          } catch (e) {
            toast.error(e instanceof Error ? e.message : t("删除失败", "Delete failed"));
          }
        }}
      />
    </div>
  );
}
