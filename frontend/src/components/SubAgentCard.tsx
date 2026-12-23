import {agentLabel, stepLabel, taskTitle} from '../lib/agentPresentation';
import {isResultError} from '../lib/turnActivity';
import { memo, useState } from "react";
import { useTranslation } from "react-i18next";
import {
  Search,
  Sparkles,
  Terminal,
  FileText,
  ListChecks,
  Bot,
  ChevronRight,
  CheckCircle2,
  Loader2,
  AlertTriangle,
  Wrench,
  Clock,
  Layers,
  Cpu,
} from "lucide-react";
import { cn } from "../lib/cn";

// ── Agent icon & color mapping ──────────────────────────────────────────

export const AGENT_ICONS: Record<string, React.ReactNode> = {
  researcher: <Search size={13} />,
  analyst: <Sparkles size={13} />,
  coder: <Terminal size={13} />,
  writer: <FileText size={13} />,
  plan_creater: <ListChecks size={13} />,
};

/** Returns the CSS var name for the agent's theme color, or undefined. */
export function agentColorVar(name?: string): string | undefined {
  if (!name) return undefined;
  return `var(--agent-${name})`;
}

// ── Segments (parsed from the live content stream) ──────────────────────

export interface SubAgentSegment {
  type: "text" | "tool_call" | "tool_result";
  content: string;
  name?: string;
}

export function parseSubAgentContent(raw: string): SubAgentSegment[] {
  const segments: SubAgentSegment[] = [];
  let remaining = /^[→←] /.test(raw) ? "\n" + raw : raw;
  while (remaining.length > 0) {
    const callIdx = remaining.indexOf("\n→ ");
    const resultIdx = remaining.indexOf("\n← ");
    const nextSpecial = Math.min(
      callIdx >= 0 ? callIdx : Infinity,
      resultIdx >= 0 ? resultIdx : Infinity,
    );
    if (nextSpecial === Infinity) {
      if (remaining.trim()) {
        segments.push({ type: "text", content: remaining.trim() });
      }
      break;
    }
    if (nextSpecial > 0) {
      const textPart = remaining.slice(0, nextSpecial).trim();
      if (textPart) segments.push({ type: "text", content: textPart });
    }
    const isCall = callIdx >= 0 && (resultIdx < 0 || callIdx <= resultIdx);
    const marker = isCall ? "\n→ " : "\n← ";
    const start = remaining.indexOf(marker);
    const end = remaining.indexOf("\n→ ", start + 1);
    const end2 = remaining.indexOf("\n← ", start + 1);
    const blockEnd = Math.min(
      end >= 0 ? end : Infinity,
      end2 >= 0 ? end2 : Infinity,
    );
    const block =
      blockEnd === Infinity
        ? remaining.slice(start + marker.length)
        : remaining.slice(start + marker.length, blockEnd);
    if (isCall) {
      const colonIdx = block.indexOf("(");
      const name = colonIdx >= 0 ? block.slice(0, colonIdx) : block;
      const args = colonIdx >= 0 ? block.slice(colonIdx) : "()";
      segments.push({ type: "tool_call", content: args, name: name.trim() });
    } else {
      const colonIdx = block.indexOf(":");
      const name = colonIdx >= 0 ? block.slice(0, colonIdx) : "";
      const result = colonIdx >= 0 ? block.slice(colonIdx + 1) : block;
      segments.push({
        type: "tool_result",
        content: result.trim(),
        name: name.trim(),
      });
    }
    remaining =
      blockEnd === Infinity ? "" : remaining.slice(blockEnd);
  }
  return segments;
}

// ── Stat badge ───────────────────────────────────────────────────────────

function StatBadge({ icon, label, kind }: { icon?: React.ReactNode; label: string; kind?: "model" }) {
  return (
    <span className={cn("subagent-stat-badge", kind === "model" && "subagent-stat-badge--model")}>
      {icon}
      {label}
    </span>
  );
}

// ── Timeline body (expanded view) ────────────────────────────────────────

function callLabel(seg: SubAgentSegment) {
  const args = seg.content.slice(1,-1);
  try { return stepLabel(seg.name || 'tool', JSON.parse(args)); }
  catch {
    // Older histories contain only the first 120 characters of the argument JSON.
    const part = args.match(/"(summary|command|file_path|path)"\s*:\s*"([^"\\]+)/);
    return part ? stepLabel(seg.name || 'tool', {[part[1]]:part[2]}) : seg.name;
  }
}
const TimelineBody = memo(function TimelineBody({ content, running }: { content: string; running: boolean }) {
  const zh = useTranslation().i18n.language.startsWith('zh');
  const segments = parseSubAgentContent(content);
  const result = !running && segments[0]?.type === 'text' ? segments.shift()?.content : '';
  const tools = segments.filter(s=>s.type==='tool_call').length;
  return <div className="py-3 space-y-2 text-xs text-[var(--text-secondary)]">
    {result && <div className="whitespace-pre-wrap leading-relaxed break-words max-h-64 overflow-auto overscroll-contain select-text">{result}</div>}
    {!segments.length && !result && <div>{running?(zh?'等待输出…':'Waiting…'):(zh?'无输出':'No output')}</div>}
    {segments.length>0 && <details open={running}>
      <summary className="cursor-pointer py-1 text-[11px] text-[var(--text-secondary)]">{zh?'执行过程':'Activity'}{tools>0 && ` · ${tools} ${zh?'次调用':'calls'}`}</summary>
      <div className="max-h-72 overflow-auto overscroll-contain divide-y divide-[var(--border-subtle)]">
        {segments.map((seg,i)=>{
          if(seg.type==='text') return <p key={i} className="whitespace-pre-wrap break-words py-2">{seg.content}</p>;
          const prev=segments[i-1], next=segments[i+1];
          if(seg.type==='tool_result' && prev?.type==='tool_call' && prev.name===seg.name) return null;
          const call=seg.type==='tool_call';
          const output=call?(next?.type==='tool_result' && next.name===seg.name?next.content:undefined):seg.content;
          const failed=!!output && isResultError(output);
          const Icon=failed?AlertTriangle:output!==undefined?CheckCircle2:Wrench;
          return <details key={i} className="py-1">
            <summary className="flex items-center gap-2 list-none cursor-pointer py-1 hover:text-[var(--text-primary)]">
              <Icon size={13} className="shrink-0" style={{color:failed?'var(--danger)':output!==undefined?'var(--success)':undefined}}/>
              <span className="truncate">{call?callLabel(seg):seg.name}</span>
              {failed && <span className="text-[var(--danger)] shrink-0">{zh?'异常':'Error'}</span>}
              <ChevronRight className="ml-auto shrink-0" size={12}/>
            </summary>
            <pre className="text-[11px] whitespace-pre-wrap break-all max-h-48 overflow-auto bg-[var(--bg-tertiary)] rounded-md p-2 select-text">{call && seg.content.slice(1,-1)}{output && output!=='[no output]' && '\n'+output}</pre>
          </details>;
        })}
      </div>
    </details>}
  </div>;
});

// ── Main card ────────────────────────────────────────────────────────────

export interface SubAgentCardProps {
  agentId?: string;
  agentName?: string;
  agentDisplay?: string;
  task?: string;
  status: "running" | "completed" | "error";
  model?: string;
  iterations?: number;
  elapsed?: number;
  tokens?: number;
  /** The raw live-streamed or persisted content (text + tool calls). */
  content: string;
  /** Controlled expanded state (optional). Uncontrolled when omitted. */
  expanded?: boolean;
  onToggleExpand?: () => void;
  onClick?: () => void;
  isActive?: boolean;
  /** Show the vertical connector line below this card (pipeline mode). */
  showConnector?: boolean;
}

export const SubAgentCard = memo(function SubAgentCard({
  agentId, agentName,
  agentDisplay,
  task,
  status,
  model,
  iterations,
  elapsed,
  tokens,
  content,
  expanded,
  onToggleExpand,
  onClick,
  isActive,
  showConnector,
}: SubAgentCardProps) {
  const { t } = useTranslation();
  const [internalExpanded, setInternalExpanded] = useState(false);
  const isExpanded = expanded !== undefined ? expanded : internalExpanded;

  const toggle = onToggleExpand || onClick || (()=>setInternalExpanded(v=>!v));
  const zh = useTranslation().i18n.language.startsWith('zh');
  const agentIcon = AGENT_ICONS[agentName || ""] || <Bot size={13} />;
  const colorVar = agentColorVar(agentName);

  const statusIcon =
    status === "completed" ? (
      <CheckCircle2 size={12} className="text-[var(--success)] shrink-0" />
    ) : status === "error" ? (
      <AlertTriangle size={12} className="text-[var(--danger)] shrink-0" />
    ) : (
      <Loader2 size={11} className="motion-safe:animate-spin text-[var(--brand)] shrink-0" />
    );

  const statusLabel =
    status === "completed"
      ? t("subAgent.completed")
      : status === "error"
        ? t("subAgent.failed")
        : t("subAgent.running");

  const label = agentLabel(agentDisplay || agentName);
  return <>
    <section data-agent-id={agentId} className={cn('subagent-card rounded-xl border mb-2 overflow-hidden',isActive?'border-[var(--brand)] bg-[var(--bg-elevated)]':'border-[var(--border)] bg-[var(--bg-primary)]')}
      onKeyDown={e=>{if(e.key==='Escape' && isExpanded){e.stopPropagation();toggle();}}}>
      <button type="button" aria-expanded={isExpanded} onClick={toggle} className="flex w-full gap-3 items-start px-3 py-2.5 text-left hover:bg-[var(--bg-secondary)] focus-visible:outline-offset-[-3px]">
        <span className="mt-0.5 flex items-center justify-center size-7 shrink-0 rounded-lg bg-[var(--bg-secondary)]" style={{color:colorVar}}>{agentIcon}</span>
        <span className="flex-1 min-w-0">
          <span className="text-[13px] font-medium text-[var(--text-primary)] leading-5 line-clamp-2 break-words" title={task}>{taskTitle(task)||label}</span>
          <span className="flex items-center flex-wrap gap-x-2 gap-y-1 text-[11px] text-[var(--text-secondary)] mt-1 tabular-nums">
            <span className="break-all">{label}</span><span className="inline-flex gap-1 items-center">{statusIcon}{statusLabel}</span>
            {elapsed!=null && <span>{elapsed}s</span>}{!!tokens && <span>{tokens.toLocaleString()} tokens</span>}
          </span>
        </span>
        <ChevronRight size={15} className={cn('mt-1 shrink-0 text-[var(--text-tertiary)] transition-transform',isExpanded&&'rotate-90')}/>
      </button>
      {isExpanded && <div className="px-3 border-t border-[var(--border-subtle)]">
        <div className="flex items-center gap-2 flex-wrap pt-2 text-[11px] text-[var(--text-secondary)]">
          {model && <StatBadge icon={<Cpu size={11}/>} label={model} kind="model"/>}
          {iterations!=null && <StatBadge icon={<Layers size={11}/>} label={`${iterations} ${zh?'轮':'iterations'}`}/>}
          {elapsed!=null && <StatBadge icon={<Clock size={11}/>} label={`${elapsed}s`}/>}
        </div>
        {task && <details className="mt-2 text-[11px] text-[var(--text-tertiary)]"><summary className="cursor-pointer">{zh?'委派说明':'Instructions'}</summary><p className="whitespace-pre-wrap break-all py-2 select-text">{task}</p></details>}
        <TimelineBody key={status} content={content} running={status==='running'}/>
      </div>}
    </section>
    {showConnector && <div className="subagent-card__connector"/>}
  </>;
});

// ── Delegate group (wrapper for pipeline/parallel/sequential) ────────────

export interface DelegateGroupProps {
  mode: "single" | "pipeline" | "parallel";
  children: React.ReactNode;
  title?: string;
}

export function DelegateGroup({ mode, children, title }: DelegateGroupProps) {
  const { t } = useTranslation();
  const label =
    mode === "pipeline"
      ? title || t("subAgent.pipeline")
      : mode === "parallel"
        ? title || t("subAgent.parallel")
        : title || t("subAgent.delegation");

  return (
    <div className="mb-3 ml-3">
      <div className="flex items-center gap-1.5 px-1 mb-1.5 text-[10px] font-semibold uppercase tracking-wider text-[var(--text-tertiary)]">
        <span className="w-3 h-px bg-[var(--border-strong)]" />
        {label}
      </div>
      <div className={cn(mode === "parallel" && "grid grid-cols-1 lg:grid-cols-2 gap-2")}>
        {children}
      </div>
    </div>
  );
}
