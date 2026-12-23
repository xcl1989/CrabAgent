import { ManagementHeader } from "./ManagementHeader";
import { FolderGit2, GitPullRequest, ArrowRightLeft, FilePenLine, Plus, UsersRound } from "lucide-react";
import { ListSearch } from "./ListSearch";
import { useEffect, useRef, useState } from "react";
import { api } from "../api/client";
import { Button, Input, Textarea, toast } from "../components/ui";

interface Project { id: number; name: string; workspace: string }
interface Entry { id: number; session_id: string; branch_id: string; kind: string; scope: string; content: string; state: string; created_at: string }

export default function CollaborationPage({ sessionId, onBindingChange }: { sessionId: string | null; onBindingChange?: (enabled: boolean) => void }) {
  const [creating, setCreating] = useState(false);
  const [projects, setProjects] = useState<Project[]>([]);
  const [selected, setSelected] = useState<number | null>(null);
  const [entries, setEntries] = useState<Entry[]>([]);
  const [name, setName] = useState("");
  const [workspace, setWorkspace] = useState("");
  const [scope, setScope] = useState("");
  const [content, setContent] = useState("");
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const [filter, setFilter] = useState("all");
  const [query, setQuery] = useState("");
  const [loading, setLoading] = useState(true);
  const [reading, setReading] = useState(false);
  const [readError, setReadError] = useState(false);
  const drafts = useRef(new Map<number, { scope: string; content: string }>());
  const version = useRef(0);
  const lastSeen = useRef<number | null>(null);
  const choose = (id: number) => {
    if (selected === id) return;
    if (selected !== null) drafts.current.set(selected, { scope, content });
    const draft = drafts.current.get(id);
    setScope(draft?.scope ?? ""); setContent(draft?.content ?? "");
    ++version.current;
    lastSeen.current = null;
    setSelected(id); setEntries([]); setReadError(false); setReading(true);
    setFilter("all"); setQuery(""); setError("");
  };
  const loadProjects = async () => {
    setLoading(true);
    try {
      const rows = await api.get<Project[]>("/collaboration/projects");
      setProjects(rows);
      if (selected === null && rows.length) choose(rows[0].id);
    } finally { setLoading(false); }
  };
  const loadEntries = async (id: number, background = false) => {
    const request = ++version.current;
    if (!background) setReading(true);
    try {
      const data = await api.get<Entry[]>(`/collaboration/projects/${id}/entries`);
      if (request !== version.current) return;
      const seen = lastSeen.current;
      if (seen !== null && data.some(entry => entry.id > seen && entry.session_id !== sessionId)) {
        toast.info("项目有新的协作记录或文件变更");
      }
      lastSeen.current = Math.max(seen ?? 0, data[0]?.id ?? 0);
      setEntries(data); setReadError(false);
    } catch {
      if (request === version.current) setReadError(true);
    } finally {
      if (request === version.current) setReading(false);
    }
  };
  useEffect(() => { loadProjects().catch(e => setError(String(e))); }, []);
  useEffect(() => {
    if (selected === null) return;
    let active = true;
    let timer: ReturnType<typeof setTimeout>;
    let cycle = 0;
    const refresh = async () => {
      const round = ++cycle;
      clearTimeout(timer);
      if (document.hidden) return;
      await loadEntries(selected, lastSeen.current !== null);
      if (active && round === cycle && !document.hidden) timer = setTimeout(refresh, 10000);
    };
    void refresh();
    document.addEventListener("visibilitychange", refresh);
    return () => {
      active = false; ++version.current; clearTimeout(timer);
      document.removeEventListener("visibilitychange", refresh);
    };
  }, [selected, sessionId]);
  const term = query.trim().toLocaleLowerCase();
  const visible = entries.filter(entry => {
    if (filter === "active" && (entry.kind !== "claim" || entry.state !== "active")) return false;
    if (filter === "handoff" && entry.kind !== "handoff") return false;
    if (filter === "mine" && entry.session_id !== sessionId) return false;
    return [entry.content, entry.scope, entry.session_id, entry.branch_id].some(text => text?.toLocaleLowerCase().includes(term));
  });
  const perform = async (action: () => Promise<void>) => {
    if (busy) return;
    setBusy(true);
    try { setError(""); await action(); } catch (e) { setError(e instanceof Error ? e.message : String(e)); } finally { setBusy(false); }
  };
  const project = projects.find(p => p.id === selected);
  return <div className="flex h-full flex-col overflow-hidden bg-[var(--bg-primary)] text-[var(--text-primary)] md:flex-row">
    <aside className="shrink-0 overflow-y-auto border-b border-[var(--border)] bg-[var(--bg-secondary)] p-3 max-md:max-h-[42%] md:w-60 md:border-b-0 md:border-r lg:w-64">
      <ManagementHeader className="management-header--compact" title="项目协作" icon={<UsersRound size={19} />}>
        <span className="text-xs tabular-nums text-[var(--text-secondary)]">{projects.length}</span>
        <button hidden={!projects.length} aria-label={creating ? "收起新建项目" : "新建项目"} title={creating ? "收起新建项目" : "新建项目"} aria-expanded={creating} onClick={() => setCreating(!creating)}
          className="ml-auto grid size-8 place-items-center rounded-lg text-[var(--brand)] hover:bg-[var(--brand-bg)] [&[hidden]]:hidden"><Plus size={18} className={creating ? "rotate-45" : undefined} /></button>
      </ManagementHeader>
      {(!loading && (!projects.length || creating)) && (
      <section className="mb-3 grid gap-2 border-b border-[var(--border)] pb-3">
        <div className="min-w-0"><Input aria-label="项目名称" placeholder="项目名称" value={name} onChange={(e) => setName(e.target.value)} /></div>
        <div className="min-w-0"><Input aria-label="工作区路径" placeholder="工作区绝对路径" value={workspace} onChange={(e) => setWorkspace(e.target.value)} /></div>
        <Button variant="brand" loading={busy} disabled={loading || !name.trim() || !workspace.trim()} onClick={() => perform(async () => { const p = await api.post<Project>("/collaboration/projects", { name: name.trim(), workspace: workspace.trim() }); setName(""); setWorkspace(""); await loadProjects(); choose(p.id); setCreating(false); toast.success("项目已创建"); })}>创建项目</Button>
      </section>
      )}
      <nav aria-label="协作项目" className="flex gap-1 overflow-x-auto md:flex-col md:pt-3">
        {loading ? <span role="status" className="text-sm">正在加载项目…</span> : projects.length === 0 ? (
          <p className="text-xs text-[var(--text-tertiary)]">{error ? <button className="underline" onClick={() => perform(loadProjects)}>重新加载项目</button> : "暂无协作项目，请先创建一个项目。"}</p>
        ) : (
          projects.map(p => <button key={p.id} disabled={busy} aria-pressed={selected === p.id} title={p.workspace}
            onClick={() => choose(p.id)} className="flex shrink-0 items-center gap-2 rounded-lg border border-transparent px-3 py-2 text-left text-sm text-[var(--text-secondary)] hover:bg-[var(--bg-tertiary)]/70 aria-pressed:border-[var(--border-subtle)] aria-pressed:bg-[var(--bg-elevated)] aria-pressed:font-medium aria-pressed:text-[var(--text-primary)] aria-pressed:shadow-[var(--shadow-sm)] max-md:max-w-60">
            <FolderGit2 size={15} className="shrink-0" /><span className="truncate">{p.name}</span>
          </button>)
        )}
      </nav>
    </aside>
    <main className="min-h-0 min-w-0 flex-1 overflow-auto" key={selected}>
      <div className="mx-auto max-w-5xl space-y-5 px-4 py-5 sm:px-8 sm:py-7">
      {error && <div role="alert" className="rounded-lg bg-[var(--danger-bg)] border border-[var(--danger-border)] text-[var(--danger)] p-3 text-sm">{error}</div>}
      {selected === null && !loading && <div className="mx-auto max-w-md py-16 text-center">
        <FolderGit2 className="mx-auto mb-4 text-[var(--brand)]" size={32} />
        <h2 className="text-lg font-semibold">从一个工作区开始协作</h2>
        <p className="mt-2 text-sm text-[var(--text-secondary)]">创建项目并绑定对话后，就能按文件认领工作、跟踪变更和发布交接。</p>
      </div>}
      {selected !== null && <>
        <header className="flex flex-wrap items-center justify-between gap-3 border-b border-[var(--border)] pb-4">
          <div className="min-w-0"><h2 className="break-words text-xl font-semibold">{project?.name}</h2>
            <div className="mt-1 break-all font-mono text-xs text-[var(--text-secondary)]">{project?.workspace}</div>
          </div>
        <div className="flex flex-wrap gap-2">
          <Button variant="secondary" size="sm" disabled={!sessionId || busy} onClick={() => perform(async () => { await api.post(`/collaboration/projects/${selected}/bind`, { session_id: sessionId }); onBindingChange?.(true); toast.success("已绑定当前对话"); })}>绑定当前对话{!sessionId && "（请先选择对话）"}</Button>
          <Button variant="ghost" size="sm" disabled={!sessionId || busy} onClick={() => perform(async () => { await api.post(`/collaboration/projects/${selected}/unbind`, { session_id: sessionId }); onBindingChange?.(false); toast.info("已解除绑定"); })}>解除当前对话绑定</Button>
        </div>
        </header>
        <section className="rounded-xl border border-[var(--border)] bg-[var(--bg-secondary)] p-4 space-y-3">
          <h2 className="font-semibold text-sm">发布认领或交接</h2>
          <p className="text-xs text-[var(--text-secondary)]">认领不会锁定文件。多人可并行编辑，保存时检查版本。</p>
          <Input disabled={busy} aria-label="文件或模块范围" placeholder="文件或模块范围（可选）" value={scope} onChange={(e) => setScope(e.target.value)} />
          <Textarea disabled={busy} aria-label="协作内容" placeholder="正在处理什么，或交接已完成事项和风险" value={content} onChange={(e) => setContent(e.target.value)} minRows={3} />
          <div className="flex gap-2">{(["claim", "handoff"] as const).map((kind) => <Button key={kind} variant={kind === "claim" ? "brand" : "secondary"} size="sm" disabled={!sessionId || !content.trim() || busy} onClick={() => perform(async () => { const result = await api.post<{ overlapping_claims: number[] }>(`/collaboration/projects/${selected}/entries`, { session_id: sessionId, kind, scope: scope.trim(), content: content.trim() }); setScope(""); setContent(""); await loadEntries(selected); if (result.overlapping_claims.length) toast.info(`已发布意向；另有 ${result.overlapping_claims.length} 条重叠意向，可继续编辑。`); else toast.success(kind === "claim" ? "已发布认领" : "已发布交接"); })}>{kind === "claim" ? "发布认领" : "发布交接"}</Button>)}</div>
        </section>
        <section className="space-y-2">
          <div className="flex flex-wrap items-center gap-3">
            <h2 className="text-sm font-semibold">协作记录 <span role="status" className="text-xs font-normal tabular-nums text-[var(--text-secondary)]">{visible.length} / {entries.length}</span></h2>
            <div className="flex min-w-[12rem] flex-1"><ListSearch value={query} label="搜索内容、范围、会话或分支" onChange={setQuery} /></div>
            <Button variant="secondary" size="sm" disabled={reading || busy} onClick={() => loadEntries(selected)}>{reading ? "刷新中…" : "刷新"}</Button>
          </div>
          <div className="flex flex-wrap gap-1">
            {[["all", "全部"], ["active", "进行中的认领"], ["handoff", "交接"], ["mine", "当前对话"]].map(([key, label]) => (
              <button key={key} disabled={key === "mine" && !sessionId} aria-pressed={filter === key} onClick={() => setFilter(key)}
                className="rounded-lg border border-transparent px-3 py-1.5 text-xs text-[var(--text-secondary)] hover:bg-[var(--bg-tertiary)] aria-pressed:border-[var(--border-subtle)] aria-pressed:bg-[var(--bg-elevated)] aria-pressed:text-[var(--text-primary)] aria-pressed:shadow-[var(--shadow-sm)] disabled:opacity-40">{label}</button>
            ))}
          </div>
          {readError && <p role="alert" className="text-xs text-[var(--danger)]">记录未能更新，请点击刷新重试。</p>}
          {visible.length === 0 ? (
            <p className="py-6 text-center text-sm text-[var(--text-secondary)]">{reading ? "正在加载记录…" : entries.length ? <>没有匹配记录 <button className="text-[var(--brand)]" onClick={() => { setQuery(""); setFilter("all"); }}>清除筛选</button></> : !readError && "暂无协作记录"}</p>
          ) : (
            <div className="ml-3 border-l border-[var(--border-strong)] pl-6">
              {visible.map(e => {
                const claim = e.kind === "claim";
                const handoff = e.kind === "handoff";
                const Icon = claim ? GitPullRequest : handoff ? ArrowRightLeft : FilePenLine;
                const date = new Date(e.created_at);
                return <article key={e.id} className="relative border-b border-[var(--border)] py-4 last:border-0 [overflow-wrap:anywhere]">
                  <span className={`absolute -left-[37px] top-3 grid size-6 place-items-center rounded-full bg-[var(--bg-primary)] ${claim ? "text-[var(--brand)]" : handoff ? "text-[var(--accent)]" : "text-[var(--text-secondary)]"}`}><Icon size={16} /></span>
                  <div className="flex flex-wrap items-center gap-2 text-xs text-[var(--text-secondary)]">
                    <strong className="text-[var(--text-primary)]">{claim ? "认领" : handoff ? "交接" : "文件变更"}</strong>
                    <span className="truncate max-w-48 font-mono" title={e.session_id}>{e.session_id === sessionId ? "当前对话" : e.session_id}</span>
                    <span className="rounded bg-[var(--bg-tertiary)] px-1.5 py-0.5">{e.branch_id}</span>
                    <time className="ml-auto tabular-nums" title={e.created_at}>{Number.isNaN(date.getTime()) ? e.created_at : date.toLocaleString()}</time>
                  </div>
                  {e.scope && <div className="mt-2 font-mono text-xs text-[var(--accent)]">{e.scope}</div>}
                  <p className="mt-2 whitespace-pre-wrap text-sm leading-relaxed">{e.content}</p>
                  {e.kind === "claim" && e.state === "active" && <button disabled={busy} className="mt-2 text-xs text-[var(--brand)] hover:underline disabled:opacity-50" onClick={() => perform(async () => { await api.post(`/collaboration/projects/${selected}/entries/${e.id}/close`, {}); await loadEntries(selected); })}>结束认领</button>}{e.state === "closed" && <span className="text-xs text-[var(--text-tertiary)]">已结束</span>}
                </article>;
              })}
            </div>
          )}
        </section>
      </>}
      </div>
    </main>
  </div>;
}
