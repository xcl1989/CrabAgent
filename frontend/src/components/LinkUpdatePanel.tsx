import { useEffect, useState } from 'react';
import { api, ApiError } from '../api/client';
import { Button } from './ui';

type Entry = { phase: string; at: number; target: string };
type Status = { current: string; history: Entry[]; enabled: boolean; busy: boolean; cancellable?: string | null };
type Offer = { available: boolean; target: string; ticket: string; valid_for: number };
const path = '/link/update';
const phase: Record<string, string> = {
  cancelling: '已请求取消，等待当前准备步骤结束', cancelled: '已取消，未切换版本', interrupted: '上次升级中断，请核对当前版本',
  preparing: '正在下载并校验', switching: '正在切换版本', completed: '健康检查通过',
  failed: '准备失败，未切换版本', rolled_back: '已回退旧程序', recovery_failed: '恢复失败，请在设备上检查',
};

export default function LinkUpdatePanel({ peer, label = window.location.host, check = 0, refresh = 0 }: { peer?: string; label?: string; check?: number; refresh?: number }) {
  function request<T>(suffix = '', data: object = {}) {
    if (peer) return api.post<T>(`/link/devices/${peer}/call`, {action: 'update' + suffix, data});
    return suffix ? api.post<T>(path + suffix, data) : api.get<T>(path);
  }
  const [status, setStatus] = useState<Status>();
  const [offer, setOffer] = useState<Offer>();
  const [pending, setPending] = useState(false);
  const [waiting, setWaiting] = useState(false);
  const [approval, setApproval] = useState('');
  const [error, setError] = useState('');
  const [remain, setRemain] = useState(0);
  useEffect(() => {
    if (!offer?.available) return;
    const end = Date.now() + offer.valid_for * 1000;
    const timer = setInterval(() => {
      const left = Math.max(0, Math.ceil((end - Date.now()) / 1000));
      setRemain(left);
      if (!left) {
        setOffer(undefined);
        setApproval('');
        setError('确认已过期，请重新检查版本。');
      }
    }, 1000);
    return () => clearInterval(timer);
  }, [offer]);
  const recent = status?.history[0];
  useEffect(() => {
    let disposed = false;
    let timer: ReturnType<typeof setTimeout>;
    const started = Date.now();
    let tracking = waiting;
    async function poll() {
      try {
        const data = await request<Status>();
        if (disposed) return;
        setStatus(data);
        tracking = true;
        if (!data.busy && data.history[0]?.phase !== 'switching') {
          setWaiting(false);
          return;
        }
      } catch (e) {
        if (disposed) return;
        if (!tracking || (e instanceof ApiError && e.status === 403)) {
          if (peer) setError('无法读取该节点的升级状态');
          return;
        }
      }
      if (Date.now() - started > 420000) {
        setError('未收到最终状态，请刷新核对，不要重复提交。');
        return;
      }
      timer = setTimeout(poll, 3000);
    }
    void poll();
    return () => { disposed = true; clearTimeout(timer); };
  }, [waiting, peer, refresh]);
  useEffect(() => {
    if (check && status && !waiting && !pending && !status.busy && !approval && recent?.phase !== 'switching') {
      void submit(false);
    }
  }, [check]);
  if (!status) return error ? <p role="alert">{error}</p> : null;
  async function cancelPreparation(operation: string) {
    setPending(true);
    setError('');
    try {
      await request('/cancel', { operation });
      setWaiting(true);
    } catch (e) {
      setError(e instanceof ApiError ? e.message : '取消结果未知，请核对节点状态。');
    } finally { setPending(false); }
  }
  async function submit(apply: boolean) {
    setPending(true);
    setError('');
    try {
      if (apply && offer) {
        setApproval('');
        await request('/apply', { approval, ticket: offer.ticket, target: offer.target });
        setOffer(undefined);
        setWaiting(true);
      } else {
        setApproval('');
        const next = await request<Offer>('/check', {});
        setRemain(next.valid_for);
        setOffer(next);
      }
    } catch (e) {
      setOffer(undefined);
      setError(e instanceof ApiError ? e.message : '无法确认节点状态，请刷新核对。');
    } finally { setPending(false); }
  }
  return <section className="pt-4 border-t border-[var(--border)] space-y-2 text-xs">
    <div className="flex flex-wrap items-center justify-between gap-2">
      <div><h3 className="font-semibold text-sm">节点升级 <span className="font-mono ml-2">v{status.current}</span></h3>
      <p className="text-[var(--text-tertiary)] mt-1">{label} · PyPI 稳定版</p></div>
      <Button type="button" disabled={pending || status.busy || waiting || recent?.phase === 'switching'} onClick={() => submit(false)}>检查更新</Button>
    </div>
    {!status.enabled && <p>当前仅可检查版本。受管升级需用 <code>crabagent --serve --link-updates</code> 启动，设置独立的强 JWT 密钥并修改默认管理员密码。</p>}
    <div role="status" className="space-y-2">
      {offer && <p>{offer.available ? `可升级至 ${offer.target}` : '当前已是最新稳定版或更高版本'}</p>}
      {offer?.available && status.enabled && <div className="border-l-2 border-amber-500 pl-3 space-y-2">
        <p>确认将 {label} 从 {status.current} 升至 {offer.target}？会备份 SQLite 并短暂断开服务。启动失败将尝试回退程序，不自动覆盖数据库。请先停止其他写入。</p>
        <label className="block">升级授权码（受管启动时在目标设备终端显示）
          <input type="password" autoComplete="off" className="block w-full p-2 mt-1 bg-transparent border border-[var(--border)] rounded" value={approval} onChange={e => setApproval(e.target.value)} />
        </label>
        <div className="flex gap-4"><Button type="button" disabled={pending || !approval} onClick={() => submit(true)}>确认升级并重启 · {remain}s</Button><button type="button" disabled={pending} onClick={() => { setApproval(''); setOffer(undefined); }}>取消</button></div>
      </div>}
      {status.cancellable ? <div className="flex flex-wrap items-center justify-between gap-2">
        <p>正在准备新版，取消后不会切换或重启。</p>
        <Button type="button" disabled={pending} onClick={() => cancelPreparation(status.cancellable!)}>取消本次升级</Button>
      </div> : (waiting || status.busy || recent?.phase === 'switching') && <p>{recent?.phase === 'cancelling' ? phase.cancelling : '等待节点重新连接和健康检查…'}</p>}
      {recent && <details><summary className="cursor-pointer">最近记录 · {recent.target} · {phase[recent.phase] ?? recent.phase}</summary>
        {status.history.map((item, i) => <p key={i} className="mt-1 tabular-nums">{new Date(item.at*1000).toLocaleString()} · {item.target} · {phase[item.phase] ?? item.phase}</p>)}
      </details>}
      {error && <p role="alert" className="text-red-500">{error}</p>}
    </div>
  </section>;
}
