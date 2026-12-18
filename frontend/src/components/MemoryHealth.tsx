import { useState } from 'react';
import type { MemoryQualityReport } from '../api/agents';

const states = {
  ready: '模型已就绪', loading: '加载中，暂用关键词', disabled: '向量检索已关闭',
  dependency: '缺少运行依赖，使用关键词', cooldown: '加载失败，重试冷却中',
  failed: '上次加载失败，等待重试', idle: '尚未加载', mismatch: '已加载模型与配置不同',
};

export default function MemoryHealth({ report, refresh, busy }: {
  report: MemoryQualityReport; refresh: () => void; busy: boolean;
}) {
  const [path, setPath] = useState('');
  const health = report.health;
  if (!health) return null;
  const { runtime, account, workspaces, dimension, pair_limit } = health;
  const selected = workspaces.find(w => w.path === path);
  const stats = selected ?? account;
  const { total, valid, legacy, missing, invalid } = stats;
  const series = [
    ['同模型有效', valid, 'bg-emerald-500'], ['其他模型', legacy, 'bg-amber-500'],
    ['缺失', missing, 'bg-slate-400'], ['异常', invalid, 'bg-rose-500'],
  ] as const;
  const failure = runtime.failure;
  return <section aria-label="记忆健康度" className="rounded-xl border border-[var(--border)] p-4 text-xs text-[var(--text-secondary)] tabular-nums space-y-4">
    <div className="flex items-center flex-wrap gap-3">
      <h2 className="text-sm font-semibold text-[var(--text-primary)]">记忆健康度</h2>
      <span className={runtime.state === 'ready' ? 'text-emerald-600 dark:text-emerald-400' : 'text-[var(--text-secondary)]'}>{states[runtime.state]}</span>
      <button disabled={busy} className="ml-auto underline underline-offset-4 disabled:opacity-50" onClick={refresh}>{busy ? '扫描中…' : '刷新报告'}</button>
    </div>
    <div className="space-y-1 break-all leading-relaxed">
      <p>配置模型　<code>{runtime.configured}</code></p>
      <p>进程已加载　<code>{runtime.loaded || '无'}</code>{runtime.loading && ` · 正在加载 ${runtime.loading}`}</p>
      <p>最近加载失败　{failure ? `${new Date(failure.at * 1000).toLocaleString()} · ${failure.model} · ${failure.type}` : '本进程暂无记录'}</p>
    </div>
    <div className="border-t border-[var(--border)] pt-4 space-y-3">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div>向量覆盖率　<strong className="text-xl text-[var(--text-primary)]">{total ? `${(100 * valid / total).toFixed(1)}%` : '—'}</strong>　{valid} / {total} 条</div>
        <select aria-label="健康度统计范围" value={selected?.path ?? ''} onChange={e => setPath(e.target.value)} className="max-w-full truncate rounded-md bg-[var(--bg-tertiary)] px-2 py-1.5 sm:max-w-[50%]">
          <option value="">整个账户 · {account.total}</option>
          {workspaces.map(w => <option key={w.path} value={w.path}>{w.path} · {w.total}</option>)}
        </select>
      </div>
      <div aria-hidden className="flex h-2 overflow-hidden rounded-full bg-[var(--bg-tertiary)]">
        {series.map(([label,count,color]) => <span key={label} className={color} style={{width: `${100 * count / (total || 1)}%`}} />)}
      </div>
      <div className="flex flex-wrap gap-x-5 gap-y-2">{series.map(([label,count,color]) => <span key={label}><i className={`mr-1 inline-block size-2 rounded-full ${color}`}/>{label} {count}</span>)}</div>
      <p>{selected ? '仅统计绑定该路径的记忆，不含共享全局条目' : '账户全部记忆，含全局及各工作区'}，含暂停项。{dimension ? `校验 ${dimension} 维及单位长度。` : '自定义模型仅校验单位长度，未验证维数。'}</p>
    </div>
    <dl className="grid grid-cols-2 gap-3 sm:grid-cols-5 border-t border-[var(--border)] pt-3">
      {([['相似候选对', `${stats.partial ? '≥ ' : ''}${stats.pairs}`], ['临时状态', stats.temporary], ['混合时效线索', stats.mixed], ['已暂停', stats.paused], ['已被替代', stats.replaced]] as const).map(([label,n]) => <div key={label}><dt>{label}</dt><dd className="mt-1 text-lg font-medium text-[var(--text-primary)]">{n}</dd></div>)}
    </dl>
    <p className="leading-relaxed">同范围未暂停的有效向量按余弦相似度 ≥ 0.90 计对，不代表冲突。{stats.partial && `仅为下限：每组最多 ${pair_limit} 条，缺少计算依赖时不计对。`}已被替代的记录也计入暂停。时效线索不等于过期。</p>
    <p className="text-[var(--text-tertiary)]">服务器扫描时间 {report.generated_at.replace('T', ' ')} · 只读，不触发下载或回填</p>
  </section>;
}
