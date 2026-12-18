/// <reference lib="es2022.intl" />
import { useEffect, useState } from "react";
import { getMemoryHistory, resolveMemoryConflict, reviseMemory, type MemoryEntry, type MemoryTimeline } from "../api/agents";
import { ApiError } from "../api/client";
import { Button, Modal, toast } from "./ui";

interface Props {
  entry: MemoryEntry;
  entries: MemoryEntry[];
  close: () => void;
  refresh: () => void;
}

// Local suggestions only. Similar wording alone is not evidence of a contradiction.
const segmenter = typeof Intl.Segmenter === "function" ? new Intl.Segmenter("zh", { granularity: "word" }) : null;
function topics(text: string) {
  const source = text.slice(0, 500).toLowerCase();
  if (!segmenter) return new Set(source.match(/[a-z0-9]{3,}|[\u3400-\u9fff]{2,}/g) || []);
  return new Set([...segmenter.segment(source)].filter(w => w.isWordLike && w.segment.length > 1).map(w => w.segment));
}

function candidates(current: MemoryEntry, entries: MemoryEntry[], search: string) {
  const terms = topics(current.content);
  const active = (e: MemoryEntry) => ["", "always", "query_only"].includes(e.recall_policy || "");
  return entries.filter(e => active(e) && e.memory_uid && e.id !== current.id && e.scope === current.scope &&
    e.workspace_path === current.workspace_path && (["global", "workspace"].includes(e.scope || "") || e.agent_name === current.agent_name) &&
    `${e.key} ${e.content}`.toLowerCase().includes(search.trim().toLowerCase()))
    .map(e => {
      if (search.trim()) return { e, score: 1 };
      const words = topics(e.content);
      const hits = [...words].filter(w => terms.has(w)).length;
      return { e, score: hits / Math.max(1, words.size + terms.size - hits) };
    }).filter(row => search.trim() || row.score >= 0.16).sort((a,b) => b.score - a.score).slice(0, 12);
}

function Body({ entry, content }: { entry: MemoryEntry; content: string }) {
  return <div className="min-w-0 rounded-lg bg-[var(--bg-primary)] p-3">
    <div className="mb-2 break-all text-xs text-[var(--text-tertiary)]">{entry.key}</div>
    <p className="whitespace-pre-wrap text-sm leading-relaxed [overflow-wrap:anywhere]">{content}</p>
  </div>;
}

export default function MemoryHistory({entry, entries, close, refresh}: Props) {
  const [data, setData] = useState<MemoryTimeline>();
  const [compare, setCompare] = useState(false);
  const [search, setSearch] = useState("");
  const [other, setOther] = useState<MemoryEntry>();
  const [version, setVersion] = useState<number>();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  useEffect(() => {
    let stale = false;
    getMemoryHistory(entry).then(value => { if (!stale) setData(value); })
      .catch(() => { if (!stale) setError("无法读取历史，请关闭后重试。"); });
    return () => { stale = true; };
  }, [entry]);
  const current = data?.current;
  const past = data?.history.find(v => v.revision === version) ?? data?.history[0];
  const suggestions = data?.suggestions ?? [];
  const choices: { e: MemoryEntry; label?: string }[] = [];
  if (compare && current && !other) {
    const term = search.trim().toLowerCase();
    for (const { entry: e, similarity } of suggestions) {
      if (term && !`${e.key} ${e.content}`.toLowerCase().includes(term)) continue;
      choices.push({ e, label: e.key === current.key ? "同一标识" : `语义相似度 ${similarity?.toFixed(3)}` });
    }
    for (const {e} of candidates(current, entries, search)) {
      if (choices.length < 12 && !choices.some(c => c.e.id === e.id)) choices.push({e});
    }
  }

  async function save() {
    if (!current || busy) return;
    setBusy(true);
    try {
      if (compare && other) await resolveMemoryConflict(current, other);
      else if (!compare && past) await reviseMemory(current, {restore: past.revision});
      else return;
      toast.success(compare ? "已记录替代关系，恢复旧记忆将解除该关系" : "已将历史正文保存为新版本");
      refresh(); close();
    } catch (err) {
      setError(err instanceof ApiError && err.status === 409 ? "记录已变化，请关闭后重新核对。" : "保存失败，请重新核对记录。");
      refresh();
    } finally { setBusy(false); }
  }

  return <Modal open onOpenChange={open => { if (!open && !busy) close(); }} size="xl" title="版本与冲突"
    description="只保留最近 20 次正文变更。恢复不会改变可见范围或暂停状态。"
    footer={<>
      {error && <span role="alert" className="mr-auto text-xs text-[var(--danger)]">{error}</span>}
      <Button variant="ghost" disabled={busy} onClick={close}>关闭</Button>
      {current && (compare ? !!other : !!past) && <Button variant="brand" disabled={busy || !!error || (!compare && past?.content === current.content)} onClick={save}>
        {compare ? "用当前记忆替代对照记忆" : `恢复 v${past?.revision} 正文`}
      </Button>}
    </>}>
    {!current && !error && <p role="status">正在读取版本…</p>}
    {current && <div className="space-y-3 text-sm text-[var(--text-secondary)]">
      <div className="flex gap-4 border-b border-[var(--border)]">
        {["正文历史", "对照其他记忆"].map((label,i) => <button key={label} disabled={busy} aria-pressed={compare === !!i} onClick={() => setCompare(!!i)}
          className="border-b-2 border-transparent pb-2 aria-pressed:border-[var(--brand)] aria-pressed:text-[var(--brand)]">{label}</button>)}
      </div>
      <p className="font-medium text-[var(--brand)]">当前 · v{current.revision}</p>
      <Body entry={current} content={current.content} />
      {data?.relations?.map(link => <p className="text-xs break-all" key={link.id}>
        {link.direction === "successor" ? "已被替代，恢复自动召回将解除此关系。替代者" : "已替代"}：#{link.id} · {link.key}
      </p>)}
      {!compare && (!past ? <p>尚无历史正文。启用版本记录后的下一次修改会保留此版本。</p> : <>
        <select aria-label="历史版本" disabled={busy} value={past.revision} onChange={e => setVersion(Number(e.target.value))} className="w-full rounded-lg bg-[var(--bg-tertiary)] p-2">
          {data?.history.map(v => <option key={v.revision} value={v.revision}>v{v.revision} · {new Date(v.replaced_at).toLocaleString()} 被替换</option>)}
        </select>
        <Body entry={current} content={past.content} />
        <p className="text-xs">恢复会生成新版本，当前正文仍留在历史中。</p>
      </>)}
      {compare && (current.recall_policy === "manual" ? <p>请先恢复当前记忆的自动召回，再进行对照。</p> : other ? <>
        <div className="flex justify-between"><span className="text-amber-600">对照 · 确认后保留原文并暂停自动召回</span>
          <button disabled={busy} onClick={() => setOther(undefined)}>重新选择</button></div>
        <Body entry={other} content={other.content} />
      </> : <>
        <p>优先显示同范围的同标识或高相似记忆，缺少向量时按措辞推荐。相似不代表冲突，请核对两条正文。</p>
        <input value={search} onChange={e => setSearch(e.target.value)} aria-label="搜索对照记忆" placeholder="按正文或标识搜索其他记忆" className="w-full rounded-lg bg-[var(--bg-tertiary)] p-2" />
        {!choices.length && <p>没有找到候选，可换个关键词搜索。</p>}
        {choices.map(({e, label}) => <button key={e.id} onClick={() => setOther(e)} className="block w-full border-t border-[var(--border)] pt-2 text-left hover:text-[var(--brand)]">
          {label && <span className="block text-xs text-[var(--brand)]">{label}</span>}
          <span className="line-clamp-2 [overflow-wrap:anywhere]">{e.content}</span><span className="block truncate text-xs opacity-75">{e.key}</span>
        </button>)}
      </>)}
    </div>}
  </Modal>;
}
