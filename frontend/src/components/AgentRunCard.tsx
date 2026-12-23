import { useTranslation } from 'react-i18next';
import { CheckCircle2, CircleAlert, Loader2 } from 'lucide-react';
import type { TaskInfo } from './AgentRunBoard.types';
import { agentLabel, taskTitle } from '../lib/agentPresentation';

export function TaskCard({task, onClick, now, selected}: {task: TaskInfo; onClick: () => void; now: number; selected: boolean}) {
  const {t, i18n} = useTranslation();
  const zh = i18n.language.startsWith('zh');
  const running = task.status === 'running';
  const failed = task.status === 'error';
  const Icon = running ? Loader2 : failed ? CircleAlert : CheckCircle2;
  const seconds = running ? Math.max(0,Math.floor((now-task.startedAt)/1000)) : task.elapsed;
  const note = failed ? task.error : running ? task.activity : task.content.replace(/^[#*\s-]+/,'');
  return <button type="button" aria-pressed={selected} title={task.task} onClick={onClick}
    className="block w-full text-left p-3 border-b border-[var(--border-subtle)] hover:bg-[var(--bg-secondary)] aria-pressed:bg-[var(--bg-secondary)] focus-visible:outline-offset-[-2px] transition-colors"
    style={{boxShadow:selected?'inset 3px 0 var(--brand)':undefined}}>
    <div className="flex items-start gap-2">
      <Icon size={14} aria-label={t(`taskBoard.${running?'inProgress':failed?'failed':'completed'}`)} className={'mt-0.5 shrink-0 '+(running?'motion-safe:animate-spin text-[var(--brand)]':failed?'text-[var(--danger)]':'text-[var(--success)]')}/>
      <span className="text-[13px] font-medium leading-5 line-clamp-2 break-words min-w-0 text-[var(--text-primary)]">{taskTitle(task.task) || agentLabel(task.displayName)}</span>
    </div>
    <div className="ml-[22px] mt-1 space-y-1 text-[11px] text-[var(--text-secondary)]">
      {note && <p className="truncate" style={{color: failed?'var(--danger)':undefined}}>{note}</p>}
      <div className="flex gap-2 items-center tabular-nums text-[var(--text-tertiary)]"><span className="truncate">{agentLabel(task.displayName)}</span>
        {task.toolCalls>0 && <span className="shrink-0">{task.toolCalls} {zh?'次调用':'calls'}</span>}
        {seconds!=null && <span className="ml-auto shrink-0">{seconds}s</span>}
      </div>
    </div>
  </button>;
}
