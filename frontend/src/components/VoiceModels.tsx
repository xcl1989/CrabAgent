import { useEffect, useState } from 'react';

type LocalKey = 'precise' | 'light';
type Key = LocalKey | 'apple';
type Action = 'status' | 'select' | 'repair' | 'remove' | 'cancel';
type Snapshot = {
  supported: boolean; mode: Key; busy: boolean;
  items: {key: LocalKey; used: number; total: number; ready: boolean}[];
  transfer?: {key: LocalKey; status: string; source?: string; completed?: number; total?: number; speed?: number; eta?: number | null};
};
export type VoiceModelBridge = (action: Action, key?: Key) => Promise<Snapshot>;
const names = {precise:'精准 · Qwen 1.7B', light:'轻量 · Qwen 0.6B', apple:'极速 · Apple 听写'};
const bytes = (n: number) => n >= 1e9 ? `${(n / 1e9).toFixed(2)} GB` : n >= 1e6 ? `${(n / 1e6).toFixed(1)} MB` : `${Math.ceil(n / 1000)} KB`;
const button = 'rounded-md px-2 py-1 text-xs text-[var(--brand)] hover:bg-[var(--bg-primary)] disabled:opacity-50';
const hint = 'text-xs text-[var(--text-secondary)] tabular-nums';

export default function VoiceModels({section}: {section:string}) {
  const bridge = window.electronAPI?.voiceModels;
  const [state, setState] = useState<Snapshot>();
  const [error, setError] = useState('');
  useEffect(() => {
    if (!bridge) return;
    let active = true;
    const poll = async () => {
      try { const snapshot = await bridge('status'); if (active) setState(snapshot); }
      catch { if (active) setError('无法读取本地语音模型，请检查桌面端是否已更新。'); }
    };
    void poll();
    const timer = window.setInterval(poll, 1000);
    return () => { active = false; window.clearInterval(timer); };
  }, [bridge]);
  if (!bridge || state?.supported === false) return null;
  async function run(action: Action, key?: Key) {
    if (!bridge) return;
    setError('');
    try { setState(await bridge(action,key)); }
    catch { setError('操作失败，请检查本地文件权限后重试。'); }
  }
  const t = state?.transfer;
  return <fieldset className={section}>
    <h3>本地语音识别</h3>
    <p className={hint}>Apple 实时听写，Qwen 在松键后定稿。模型文件占用 {bytes(state?.items.reduce((n,item)=>n+item.used,0) ?? 0)}，不含共享运行环境。</p>
    {state && ([...state.items,{key:'apple' as const,ready:true,used:0,total:0}]).map(item => {
      const key = item.key;
      const current = key === state.mode;
      return <div key={key} className="border-t border-[var(--border)] py-3 last:pb-0">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <div><div className="font-medium">{names[key]}{current && <span className="ml-2 text-xs text-[var(--brand)]">使用中</span>}</div>
          <span className={hint}>{key==='apple' ? '无需下载 Qwen' : item.ready ? `已安装 · ${bytes(item.used)}` : `已占用 ${bytes(item.used)} / ${bytes(item.total)}`}</span></div>
          <div className="flex flex-wrap items-center gap-1">
            {t?.key === key ? <button type="button" className={button} onClick={()=>run('cancel')}>取消下载</button> : <>
              {!current && <button type="button" className={button} disabled={state.busy} onClick={()=>run('select',key)}>{item.ready ? '启用' : item.used ? '继续安装' : '下载并启用'}</button>}
              {key!=='apple' && item.ready && <button type="button" className={button} disabled={state.busy} onClick={()=>run('repair',key)}>重新安装</button>}
              {item.used>0 && <button type="button" className={button+' text-red-500'} disabled={state.busy} onClick={()=>run('remove',key)}>删除</button>}
            </>}
          </div>
        </div>
        {t?.key===key && <div className={hint+' mt-2'}>
          <progress aria-label={names[key]} className="h-1.5 w-full accent-[var(--brand)]" value={t.completed} max={t.total || 1}/>
          <div className="mt-1 flex flex-wrap justify-between gap-1"><span>{t.status} {t.source}</span>
          {t.source && <span>{t.speed ? `${bytes(t.speed)}/s` : '测速中'} · {t.eta == null ? '估算剩余时间中' : `预计还需 ${t.eta >= 60 ? Math.ceil(t.eta/60)+' 分钟' : t.eta+' 秒'}`}</span>}</div>
        </div>}
      </div>;
    })}
    {error && <p role="alert" className="text-xs text-red-500">{error}</p>}
  </fieldset>;
}
