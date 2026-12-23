import {useEffect, useState} from 'react';
import {useTranslation} from 'react-i18next';
import {PanelRightClose, PanelRightOpen, Workflow, X} from 'lucide-react';
import type {TaskInfo} from './AgentRunBoard.types';
import {TaskCard} from './AgentRunCard';

interface Props {
  tasks: TaskInfo[];
  selected?: string | null;
  onTaskClick: (task: TaskInfo) => void;
}
function RunList({tasks, selected, onTaskClick}: Props) {
  const zh = useTranslation().i18n.language.startsWith('zh');
  const [filter,setFilter] = useState('all');
  const [now,setNow] = useState(Date.now);
  const running = tasks.some(task=>task.status==='running');
  useEffect(()=>{
    if(!running) return;
    const timer = window.setInterval(()=>setNow(Date.now()),1000);
    return ()=>window.clearInterval(timer);
  },[running]);
  const tabs = [['all',zh?'全部':'All'],['running',zh?'进行中':'Running'],['done',zh?'完成':'Done'],['error',zh?'失败':'Failed']];
  const visible = tasks.filter(task=>filter==='all'||task.status===filter);
  return <>
    <div className="flex items-center gap-1 px-2 pb-2 border-b border-[var(--border)] flex-wrap">
      {tabs.map(([id,label])=>{
        const count=id==='all'?tasks.length:tasks.filter(t=>t.status===id).length;
        if(!count && id==='error' && filter!==id) return null;
        return <button key={id} type="button" aria-pressed={id===filter} onClick={()=>setFilter(id)} className="text-[11px] rounded-md px-2 py-1 text-[var(--text-secondary)] hover:bg-[var(--bg-secondary)] aria-pressed:bg-[var(--bg-tertiary)] aria-pressed:text-[var(--text-primary)]">{label} {count}</button>;
      })}
    </div>
    <div className="min-h-0 overflow-y-auto overscroll-contain">
      {visible.map(task=><TaskCard key={task.subId} now={now} task={task} selected={selected===task.subId} onClick={()=>onTaskClick(task)}/>)}
      {!visible.length && <button className="p-4 text-xs text-[var(--text-secondary)]" onClick={()=>setFilter('all')}>{zh?'暂无匹配任务 · 查看全部':'No matches · Show all'}</button>}
    </div>
  </>;
}
export function AgentRunBoard(props: Props) {
  const [collapsed,setCollapsed] = useState(false);
  const [open,setOpen] = useState(false);
  const zh = useTranslation().i18n.language.startsWith('zh');
  const title = zh?'子代理':'Subagents';
  const total = props.tasks.length;
  const running = props.tasks.filter(t=>t.status==='running').length;
  useEffect(()=>{ if(!total) setOpen(false); },[total]);
  if(!total) return null;
  const header = <div className="flex items-center gap-2 text-[13px] font-semibold text-[var(--text-primary)]"><Workflow size={15}/>{title}<span className="text-[11px] font-normal tabular-nums text-[var(--text-secondary)]">{total-running}/{total} {zh?'已结束':'finished'}</span></div>;
  return <>
    <aside aria-label={title} className="hidden md:flex flex-col self-stretch min-h-0 shrink-0 overflow-hidden border-l border-[var(--border)] bg-[var(--bg-primary)]" style={{width:collapsed?42:'clamp(250px, 22vw, 320px)'}}>
      <button type="button" className="flex items-center justify-between gap-1 p-3 hover:bg-[var(--bg-secondary)]" aria-expanded={!collapsed} aria-label={title} onClick={()=>setCollapsed(!collapsed)}>
        {collapsed?<PanelRightOpen size={16}/>:<>{header}<PanelRightClose size={15}/></>}
      </button>
      {collapsed?<button onClick={()=>setCollapsed(false)} className="text-xs text-[var(--brand)]">{running}/{total}</button>:<RunList {...props}/>}
    </aside>
    <div className="md:hidden">
      <button onClick={()=>setOpen(true)} className="fixed bottom-36 left-3 z-40 flex items-center gap-2 px-3 py-2 rounded-full text-xs bg-[var(--bg-elevated)] shadow-md border border-[var(--border)]"><Workflow size={14}/>{title} {running}/{total}</button>
      {open && <div className="fixed inset-0 z-50 flex flex-col justify-end bg-[var(--bg-overlay)]" onClick={()=>setOpen(false)} onKeyDown={e=>{if(e.key==='Escape')setOpen(false)}}>
        <section role="dialog" aria-label={title} className="flex flex-col max-h-[70dvh] rounded-t-2xl bg-[var(--bg-primary)] pb-[env(safe-area-inset-bottom)]" onClick={e=>e.stopPropagation()}>
          <div className="p-3 flex justify-between items-center">{header}<button autoFocus aria-label={zh?'关闭':'Close'} onClick={()=>setOpen(false)}><X size={18}/></button></div>
          <RunList {...props} onTaskClick={task=>{props.onTaskClick(task);setOpen(false)}}/>
        </section>
      </div>}
    </div>
  </>;
}
