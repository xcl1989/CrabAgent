import { useEffect, useRef, useState } from 'react';
import { Monitor, RefreshCw } from 'lucide-react';
import { api } from '../api/client';
import { Button } from './ui';
import LinkUpdatePanel from './LinkUpdatePanel';

const base = '/link/devices';
const scopes = { delegate: '委派任务', approve: '审批委派任务', update: '管理升级' };
type Scope = keyof typeof scopes;
type Peer = { id: string; name: string; scopes: Scope[]; origin: string; last_seen?: string };
type Vote = { key: string; title: string; description: string; detail: string; version: string };
type Snapshot = { version: string; managed: boolean; busy: boolean; approvals: Vote[];
  tasks: { id: number; title: string; status: string; result: string }[] };
const input = 'block w-full p-2 bg-transparent border border-[var(--border)] rounded-lg';
const panel = 'space-y-3 border border-[var(--border)] bg-[var(--bg-secondary)] rounded-xl p-4';
const states:Record<string,string> = {done:'完成',in_progress:'执行中',pending:'排队中',waiting_user:'等待确认',failed:'失败',partial:'部分完成',cancelled:'已取消'};
function call<T>(peer: Peer, action: string, data: object = {}) {
  return api.post<T>(`${base}/${peer.id}/call`, { action, data });
}
function operationId() {
  return Array.from(crypto.getRandomValues(new Uint8Array(16)), b => b.toString(16).padStart(2, '0')).join('');
}

function Node({ peer, reload, refresh, check }: {check: number; peer: Peer; reload: () => void; refresh: number}) {
  const [snapshot, setSnapshot] = useState<Snapshot>();
  const [offline, setOffline] = useState(false);
  const [note, setNote] = useState('');
  const [message, setMessage] = useState('');
  const [pending, setPending] = useState(false);
  const [generation, bump] = useState(0);
  const operation = useRef('');
  useEffect(() => {
    if (!peer.origin) return;
    let closed = false;
    let timer: ReturnType<typeof setTimeout>;
    async function poll() {
      try {
        const data = await call<Snapshot>(peer, 'status');
        if (!closed) { setSnapshot(data); setOffline(false); }
      } catch { if (!closed) setOffline(true); }
      if (!closed) timer = setTimeout(poll, 8000);
    }
    void poll();
    return () => { closed = true; clearTimeout(timer); };
  }, [peer, generation, refresh]);
  async function act(action: string, vote?: Vote) {
    setPending(true); setNote('');
    try {
      if (action === 'forget' || action === 'disconnect') {
        if (!window.confirm(`${action === 'disconnect' ? '断开双方连接' : peer.origin ? '仅移除本地记录，目标端仍需撤销授权' : '撤销此设备的访问权'}：${peer.name}？`)) return;
        if (action === 'disconnect') await call(peer, action);
        else await api.del(`${base}/${peer.id}`);
        reload(); return;
      }
      if (action === 'send') {
        operation.current ||= operationId();
        const result = await call<{task_id:number}>(peer, action, {operation: operation.current, message});
        setNote(`已交给 ${peer.name} · #${result.task_id}`);
        operation.current = ''; setMessage('');
      } else if (vote) {
        const result = await call<{ resolved: boolean }>(peer, action, {key: vote.key, version: vote.version});
        setNote(result.resolved ? '决定已送达，执行结果请查看任务。' : '决定已记录，未确认执行端仍在等待。');
      }
    } catch (e) { setNote(String(e)); }
    finally { setPending(false); bump(n => n + 1); }
  }
  return <section className={panel}>
    <div className="flex flex-wrap justify-between items-center gap-2">
      <h3 className="flex gap-2 items-center font-semibold"><Monitor size={16}/>{peer.name}</h3>
      <span className="text-xs font-mono">{!peer.origin ? '已授权访问本机' : offline ? '无法连接或授权已撤销' : snapshot ? `● 在线 · v${snapshot.version}${snapshot.busy ? ' · 升级中' : ''}` : '连接中…'}</span>
    </div>
    <p className="text-xs text-[var(--text-tertiary)]">{peer.origin || '入站'} · 状态只读 {peer.scopes.map(s => ` / ${scopes[s]}`)}</p>
    {peer.origin && snapshot && !offline && <>
      {snapshot.approvals.map(v => <div key={v.key} className="border-l-2 border-amber-500 pl-3 space-y-2">
        <strong>{v.title}</strong><pre className="text-xs whitespace-pre-wrap break-all">{v.detail || v.description}</pre>
        <div className="flex gap-3"><Button disabled={pending || !v.detail || v.detail.endsWith('...')} onClick={() => act('approve', v)}>仅同意本次</Button>
        <button disabled={pending} onClick={() => act('reject', v)}>拒绝</button></div>
        {(!v.detail || v.detail.endsWith('...')) && <p>参数不完整，请在目标设备复核。</p>}
      </div>)}
      {peer.scopes.includes('delegate') && <>
        <textarea className={input} placeholder="将任务发送到该节点的默认工作区" maxLength={4000} disabled={pending} value={message} onChange={e=>{operation.current='';setMessage(e.target.value);}}/>
        <Button onClick={()=>act('send')} disabled={pending || snapshot.busy || !message.trim()}>委派给 {peer.name}</Button>
        {snapshot.tasks.map(t=><details key={t.id}><summary className="cursor-pointer break-all">#{t.id} · {states[t.status] || t.status} · {t.title}</summary><p className="whitespace-pre-wrap break-all text-xs mt-1">{t.result || '暂无结果摘要'}</p></details>)}
      </>}
    </>}
    {peer.origin && peer.scopes.includes('update') && <LinkUpdatePanel check={check} refresh={refresh} peer={peer.id} label={`${peer.name} (${peer.origin})`}/>}
    {note && <p role="status">{note}</p>}
    <div className="flex gap-4 text-xs text-[var(--text-tertiary)]">
      {peer.origin && !offline && <button disabled={pending} onClick={()=>act('disconnect')}>断开配对</button>}
      <button disabled={pending} onClick={()=>act('forget')}>{peer.origin ? '仅移除本地记录' : '撤销访问权'}</button>
    </div>
  </section>;
}

export default function LinkDevicesPanel() {
  const [peers,setPeers]=useState<Peer[]>([]);
  const [mode,setMode]=useState<'invite'|'connect'>();
  const [name,setName]=useState('');
  const [address,setAddress]=useState('');
  const [code,setCode]=useState('');
  const [chosen,setChosen]=useState<Scope[]>([]);
  const [error,setError]=useState('');
  const [pending,setPending]=useState(false);
  const [refresh,bump]=useState(0);
  const [check,checkAll]=useState(0);
  function reload() { void api.get<Peer[]>(base).then(setPeers).catch(e=>setError(String(e))); }
  useEffect(reload,[]);
  useEffect(()=>{if(mode==='invite' && code){const timer=setTimeout(()=>setCode(''),300000);return ()=>clearTimeout(timer);}},[mode,code]);
  function reset(next?: 'invite'|'connect') { setMode(next);setName('');setAddress('');setCode('');setChosen([]);setError(''); }
  async function save() {
    setPending(true);setError('');
    try {
      if(mode==='invite') setCode((await api.post<{code:string}>(base+'/invite',{name,scopes:chosen})).code);
      else {await api.post(base+'/connect',{name,address,code:code.trim()}); reset();reload();}
    } catch(e) { setError(String(e)); } finally {setPending(false);}
  }
  return <div className="space-y-4 text-sm">
    <div className="flex gap-3 flex-wrap items-center"><Button disabled={pending} onClick={()=>reset('connect')}>连接设备</Button>
      <button disabled={pending} onClick={()=>reset('invite')}>允许其他设备连接</button>
      {peers.some(p=>p.origin && p.scopes.includes('update')) && <button onClick={()=>checkAll(n=>n+1)}>检查全部可管理节点版本</button>}
      <button className="ml-auto flex items-center gap-1" onClick={()=>{reload();bump(n=>n+1);}}><RefreshCw size={14}/>刷新全部</button></div>
    <p className="text-xs text-[var(--text-tertiary)]">仅限可信 Tailscale 网络。先在目标设备生成一次性配对码，再在这里连接。委派使用目标端「手机联动」的默认工作区。</p>
    {mode && <div className={panel}>
      <input className={input} maxLength={80} placeholder="对方设备名称" value={name} disabled={!!code && mode==='invite'} onChange={e=>setName(e.target.value)}/>
      {mode==='invite' ? <>
        <p>默认只共享状态。委派允许对方调用本机 Agent；审批仅限其委派的任务。升级仍需本机授权码。</p>
        <div className="flex flex-wrap gap-4">{(Object.keys(scopes) as Scope[]).map(s=><label key={s}><input type="checkbox" checked={chosen.includes(s)} disabled={!!code || (s==='approve' && !chosen.includes('delegate'))} onChange={e=>setChosen(e.target.checked?[...chosen,s]:chosen.filter(x=>x!==s && !(s==='delegate' && x==='approve')))}/> {scopes[s]}</label>)}</div>
        {code && <p>五分钟内使用一次，请勿发送到聊天。<code className="block select-all break-all mt-2">{code}</code></p>}
      </> : <><input className={input} placeholder="目标设备 Tailscale 地址（含 http:// 和 :5210）" value={address} onChange={e=>setAddress(e.target.value)}/>
        <input type="password" autoComplete="off" className={input} placeholder="一次性配对码" value={code} onChange={e=>setCode(e.target.value)}/></>}
      <div className="flex gap-4"><Button disabled={pending || !name.trim() || (mode==='connect' && (!code || !address))} onClick={save}>{mode==='invite' ? code?'重新生成':'生成配对码':'确认连接'}</Button><button disabled={pending} onClick={()=>reset()}>关闭</button></div>
    </div>}
    {error && <p role="alert" className="text-red-500">{error}</p>}
    {!peers.length && !error && !mode && <p className={panel}>尚无配对设备</p>}
    {peers.map(peer=><Node key={peer.id} peer={peer} check={check} reload={reload} refresh={refresh}/>)}
  </div>;
}
