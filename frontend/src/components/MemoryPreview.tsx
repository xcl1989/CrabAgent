import { useState } from "react";
import { ArrowUpRight, Loader2 } from "lucide-react";
import { previewMemory, type RecallPreview } from "../api/agents";
import { Button, Modal } from "./ui";

const lifecycleLabels = { preference: "长期偏好", decision: "项目知识", experience: "技术经验", temporary: "临时状态" };

interface Props {
  agents: string[];
  workspaces: string[];
  initialWorkspace: string;
  close: () => void;
  inspect: (item: RecallPreview["items"][number]) => void;
}

const field = "mt-1 block w-full rounded-lg border border-[var(--border)] bg-[var(--bg-primary)] px-3 py-2 text-sm text-[var(--text-primary)] focus-visible:outline-[var(--brand)]";

export default function MemoryPreview({ agents, workspaces, initialWorkspace, close, inspect }: Props) {
  const [workspace, setWorkspace] = useState(initialWorkspace);
  const [agent, setAgent] = useState("default");
  const [query, setQuery] = useState("");
  const [result, setResult] = useState<RecallPreview | null>(null);
  const [pending, setPending] = useState(false);
  const [failed, setFailed] = useState(false);

  function reset() {
    setResult(null);
    setFailed(false);
  }

  async function run() {
    if (!query.trim() || pending) return;
    reset();
    setPending(true);
    try { setResult(await previewMemory(query.trim(), workspace, agent)); }
    catch { setFailed(true); }
    finally { setPending(false); }
  }

  return (
    <Modal open onOpenChange={open => { if (!open) close(); }} size="xl" title="召回试查"
      description="模拟新会话的第一轮。不发送聊天消息，不增加记忆访问次数。">
      <fieldset disabled={pending} className="space-y-3 text-xs text-[var(--text-secondary)]">
        <div className="grid grid-cols-1 gap-3 sm:grid-cols-[2fr_1fr]">
          <label className="min-w-0">工作区
            <select className={field} value={workspace} onChange={e => { reset(); setWorkspace(e.target.value); }}>
              <option value="">不指定工作区</option>
              {workspaces.map(path => <option key={path} value={path}>{path}</option>)}
            </select>
          </label>
          <label className="min-w-0">Agent
            <select className={field} value={agent} onChange={e => { reset(); setAgent(e.target.value); }}>
              {[...new Set(["default", ...agents])].map(name => <option key={name}>{name}</option>)}
            </select>
          </label>
        </div>
        <label className="block">想问助手的问题
          <textarea className={field} rows={3} maxLength={2048} value={query}
            placeholder="例如：安装打包好的 DMG 时提示无法打开，怎么办？"
            onChange={e => { reset(); setQuery(e.target.value); }} />
        </label>
        <div className="flex items-center justify-between gap-2">
          <span>临时状态满 7 天降权，满 30 天不自动引用。精确指定标识或时效不明时除外。</span>
          <Button variant="brand" size="sm" disabled={!query.trim() || pending} onClick={run}>
            {pending && <Loader2 size={14} className="animate-spin" />}开始试查
          </Button>
        </div>
      </fieldset>
      <div aria-live="polite" className="mt-4 text-sm text-[var(--text-secondary)]">
        {failed && <p role="alert">试查失败，请稍后重试。</p>}
        {result && <div className="divide-y divide-[var(--border)] border-t border-[var(--border)]">
          <p className="py-3 font-medium">{!result.enabled ? "自动召回已关闭" : !result.items.length ? "没有匹配到足够相关的记忆" : `预计引用 ${result.items.length} 条记忆`}</p>
          {result.items.map((item, i) => (
            <button key={item.id} onClick={() => inspect(item)} className="flex w-full items-start gap-3 py-3 text-left hover:text-[var(--brand)]">
              <span className="font-mono text-[var(--brand)]">0{i + 1}</span>
              <span className="min-w-0 flex-1 [overflow-wrap:anywhere]">
                {item.summary || item.key}
                {item.lifecycle && <span className="mt-1 block text-xs">
                  {[lifecycleLabels[item.lifecycle], item.age_days != null && `创建于 ${item.age_days} 天前`,
                    item.time_weight === 0.5 && "临时状态已降权 50%",
                    item.mixed_status && "包含历史状态，使用前需核实",
                    item.lifecycle === "temporary" && item.exact && "精确指定，不降权"].filter(Boolean).join(" · ")}
                </span>}
                <span className="mt-1 block text-xs text-[var(--text-tertiary)]">
                  {[item.exact && "标识精确匹配", !!item.terms.length && `关键词：${item.terms.join("、")}`,
                    item.similarity !== null && `语义相似度 ${item.similarity.toFixed(3)}`].filter(Boolean).join(" · ")}
                </span>
              </span>
              <ArrowUpRight aria-label="定位记忆" size={16} />
            </button>
          ))}
        </div>}
      </div>
    </Modal>
  );
}
