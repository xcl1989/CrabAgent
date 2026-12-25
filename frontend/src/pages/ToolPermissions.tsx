import { useState } from 'react';
import { ChevronDown, ChevronRight, Search, X } from 'lucide-react';
import { useTranslation } from 'react-i18next';
import type { ToolInfo } from '../api/agents';

const modes = ['auto', 'confirm', 'deny'] as const;
type Mode = typeof modes[number];
const dots = { auto: 'bg-emerald-500', confirm: 'bg-amber-500', deny: 'bg-red-500' };
const categories: [string, RegExp][] = [
  ['files', /^(bash|read|write|edit|glob|grep|sandbox|molt)(_|$)/],
  ['media', /^(image|audio|narration)_/],
  ['office', /^office_/],
  ['web', /^(web|browser|computer|collab_browser)(_|$)/],
  ['desktop', /^macos_/],
  ['memory', /^(memory|conversation)_/],
  ['tasks', /^(todo|task|scheduled_task|calendar|meeting)_/],
  ['mail', /^(email|daily_digest)/],
  ['team', /^(shared|collaboration|delegate|background|request_help|handoff|list_agents|run_pipeline|plan_task)/],
  ['extensions', /^(mcp_|skill$|.*_tool$|update_agents_md$)/],
];

interface Props {
  tools: ToolInfo[];
  values: Record<string, string>;
  onChange?: (name: string, mode: Mode) => void;
}

export default function ToolPermissions({ tools, values, onChange }: Props) {
  const { t } = useTranslation();
  const [expanded, setExpanded] = useState(!!onChange);
  const [filter, setFilter] = useState<Mode | 'all'>('all');
  const [query, setQuery] = useState('');
  const [open, setOpen] = useState<Record<string, boolean>>({});
  const labels = { all: t('toolPanel.all'), auto: t('agents.permissionAuto'), confirm: t('agents.permissionConfirm'), deny: t('agents.permissionDeny') };
  // Profiles can retain explicit rules for tools not loaded in this workspace.
  const catalog = new Map(tools.map(tool => [tool.name, tool]));
  const names = onChange ? [...catalog.keys()] : Object.keys(values);
  const counts = { all: 0, auto: 0, confirm: 0, deny: 0 };
  const needle = query.trim().toLowerCase();
  const groups = new Map<string, { name: string; mode: Mode; description: string }[]>();
  for (const name of names) {
    const tool = catalog.get(name);
    const mode = (values[name] ?? tool?.default_permission) as Mode;
    if (!modes.includes(mode)) continue;
    counts.all++;
    counts[mode]++;
    if (filter !== 'all' && mode !== filter) continue;
    const group = categories.find(([, pattern]) => pattern.test(name))?.[0] ?? 'other';
    const description = tool?.description ?? '';
    if (needle && !`${name} ${t(`toolPanel.${group}`)} ${description}`.toLowerCase().includes(needle)) continue;
    if (!groups.has(group)) groups.set(group, []);
    groups.get(group)!.push({ name, mode, description });
  }
  if (!counts.all) return null;
  const filtered = !!needle || filter !== 'all';
  return <section className="min-w-0 text-xs text-[var(--text-secondary)]">
    <div className="flex flex-wrap items-center gap-x-3 gap-y-2">
      <h3 className="font-semibold text-[var(--text-primary)]">{t(onChange ? 'agentForm.toolPermissions' : 'toolPanel.explicit')}</h3>
      <div className="flex flex-wrap gap-1">
        {(['all', ...modes] as const).map(key => <button type="button" key={key}
          aria-pressed={expanded && filter === key}
          onClick={() => { setExpanded(true); setFilter(key); setOpen({}); }}
          className="inline-flex items-center gap-1.5 rounded-md px-2 py-1.5 hover:bg-[var(--bg-tertiary)] aria-pressed:bg-[var(--bg-tertiary)] aria-pressed:text-[var(--text-primary)]">
          {key !== 'all' && <span className={`size-1.5 rounded-full ${dots[key]}`} />}
          {labels[key]} <strong className="tabular-nums">{counts[key]}</strong>
        </button>)}
      </div>
      {!onChange && <button type="button" aria-expanded={expanded} onClick={() => setExpanded(!expanded)}
        className="ml-auto flex items-center gap-1 py-1 hover:text-[var(--text-primary)]">
        {t(expanded ? 'toolPanel.less' : 'toolPanel.more')}<ChevronDown size={14} className={expanded ? 'rotate-180' : ''} />
      </button>}
    </div>
    {expanded && <div className="mt-2 rounded-xl border border-[var(--border)] overflow-hidden">
      <div className="flex items-center gap-2 px-3 py-2.5 border-b border-[var(--border)] focus-within:text-[var(--text-primary)]">
        <Search size={15} />
        <input type="search" className="min-w-0 flex-1 bg-transparent outline-none" value={query}
          aria-label={t('toolPanel.search')} placeholder={t('toolPanel.search')}
          onChange={e => { setQuery(e.target.value); setOpen({}); }} />
        {filtered && <button type="button" className="flex items-center gap-1" onClick={() => { setFilter('all'); setQuery(''); setOpen({}); }}><X size={13}/>{t('toolPanel.clear')}</button>}
      </div>
      <div className="max-h-[min(48vh,480px)] overflow-y-auto divide-y divide-[var(--border)]">
        {!groups.size && <p className="text-center p-6">{t('toolPanel.empty')}</p>}
        {[...groups].map(([group, rows]) => {
          const visible = open[group] ?? filtered;
          return <div key={group}>
            <button type="button" aria-expanded={visible} onClick={() => setOpen({ ...open, [group]: !visible })}
              className="flex w-full items-center gap-2 px-3 py-3 hover:bg-[var(--bg-tertiary)]">
              <ChevronRight size={14} className={`transition-transform ${visible ? 'rotate-90' : ''}`} />
              <span className="font-medium text-[var(--text-primary)]">{t(`toolPanel.${group}`)}</span>
              <span className="tabular-nums">{rows.length}</span>
              <span className="ml-auto flex gap-3">{modes.map(mode => {
                const n = rows.filter(row => row.mode === mode).length;
                return n > 0 && <span key={mode} className="flex items-center gap-1 tabular-nums" title={labels[mode]}><span className={`size-1.5 rounded-full ${dots[mode]}`} /><span className="sr-only">{labels[mode]}</span>{n}</span>;
              })}</span>
            </button>
            {visible && <div className="grid gap-px bg-[var(--border)] border-t border-[var(--border)]" style={{ gridTemplateColumns: 'repeat(auto-fit,minmax(min(100%, 390px),1fr))' }}>
              {rows.map(({ name, mode, description }) => <div key={name} className="flex min-w-0 flex-wrap items-center justify-between gap-2 bg-[var(--bg-secondary)] px-3 py-2">
                <code title={description} className="min-w-0 flex-[1_1_160px] [overflow-wrap:anywhere] text-[var(--text-primary)]">{name}</code>
                {onChange ? <div role="group" aria-label={name} className="flex rounded-lg bg-[var(--bg-tertiary)] p-0.5">
                  {modes.map(p => <button type="button" key={p} aria-pressed={mode === p}
                    title={mode === p && !values[name] ? t('agentForm.defaultOverride') : labels[p]}
                    onClick={() => onChange(name, p)}
                    className="flex items-center gap-1 rounded-md px-2 py-1.5 text-[11px] hover:text-[var(--text-primary)] aria-pressed:bg-[var(--bg-secondary)] aria-pressed:text-[var(--text-primary)] aria-pressed:shadow-sm">
                    {mode === p && <span className={`size-1.5 rounded-full ${dots[p]}`} />}{labels[p]}
                  </button>)}
                </div> : <span className="flex items-center gap-1.5"><span className={`size-1.5 rounded-full ${dots[mode]}`} />{labels[mode]}</span>}
              </div>)}
            </div>}
          </div>;
        })}
      </div>
    </div>}
  </section>;
}
