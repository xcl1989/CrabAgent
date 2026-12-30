const { spawn } = require('node:child_process');
const { createInterface } = require('node:readline');
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const root = path.join(os.homedir(), '.crabagent', 'asr');
const python = path.join(root, '.venv', 'bin', 'python');
// Python cannot read Electron's virtual app.asar filesystem. The module
// lives at its root, so __dirname ends with app.asar (no trailing slash).
function workerPath(dir) {
  const base = path.basename(dir) === 'app.asar' ? dir + '.unpacked' : dir;
  return path.join(base, 'voice_asr.py');
}
const worker = workerPath(__dirname);
const models = require('./voice-models.json');
const pref = path.join(root, 'mode');
const keys = ['precise', 'light', 'apple'];
const labels = ['精准 · Qwen 1.7B', '轻量 · Qwen 0.6B', '极速 · 仅 Apple'];
const sizes = ['1.61 GB', '714 MB'];
const supported = process.platform === 'darwin' && process.arch === 'arm64';
let transfer, job, trayMenu, asking = false;
function available(key) {
  if (!supported || !Object.hasOwn(models,key) || !fs.existsSync(python) || !fs.existsSync(worker)) return false;
  const {name,files} = models[key];
  return !fs.existsSync(path.join(root, name+'.incomplete')) && Object.entries(files).every(([file,[bytes]]) =>
    fs.statSync(path.join(root,name,file),{throwIfNoEntry:false})?.size === bytes);
}
function preferred() {
  let value = 'precise';
  try { value = fs.readFileSync(pref, 'utf8').trim(); } catch {}
  return keys.includes(value) ? value : 'apple';
}
function mode() {
  const value = preferred();
  return available(value) ? value : 'apple';
}
function select(key) {
  fs.mkdirSync(root,{recursive:true});
  fs.writeFileSync(pref,key);
}
function refresh(status) {
  if (!trayMenu) return;
  const get = id => trayMenu.getMenuItemById('asr-'+id);
  get('menu').label = status ? '语音识别 · '+status : '语音识别模式';
  get('cancel').visible = !!job;
  const current = mode();
  keys.forEach((key,i) => {
    const item = get(key);
    item.checked = key === current;
    item.enabled = !job && !asking && (supported || key === 'apple');
    item.label = labels[i] + (i < 2 && !available(key) ? ` · 下载 ${sizes[i]}` : '');
  });
}
function attach(menu) { trayMenu = menu; refresh(); }
function cancel() { job?.abort(); }
function menu() {
  return [...keys.map((key,i) => ({id:'asr-'+key,label:labels[i],type:'checkbox',click:()=>choose(key)})),
    {id:'asr-cancel',label:'取消下载',visible:false,click:cancel}];
}
async function choose(key, repair=false) {
  if (asking || job) return;
  const {dialog} = require('electron');
  asking = true;
  try {
    if (key === 'apple' || (!repair && available(key))) { select(key); return; }
    if (!supported) return;
    const first = !key;
    const {response} = await dialog.showMessageBox({
      type:'question', message:first ? '要提升中文和专业术语的识别效果吗？' : `${repair ? '重新安装' : '下载'}${labels[keys.indexOf(key)]}？`,
      detail:'Apple 听写可直接使用。Qwen 在本机定稿，音频不上传。首次还需从 PyPI、GitHub 等下载运行环境，模型默认从 ModelScope 下载，异常时自动切换至 Hugging Face，建议预留 4 GB。可在菜单栏「语音识别模式」查看进度、取消或稍后下载。',
      buttons:first ? ['先用 Apple','下载精准版 · 1.61 GB','下载轻量版 · 714 MB'] : ['取消',`下载并启用 · ${sizes[keys.indexOf(key)]}`],
      defaultId:0,cancelId:0,
    });
    if (first) select('apple');
    if (!response) return;
    if (first) key = keys[response-1];
    job = new AbortController();
    const marker = path.join(root,models[key].name+'.incomplete');
    fs.mkdirSync(root,{recursive:true});
    fs.writeFileSync(marker,'');
    await require('./voice-install').install(root,key,(status, stats) => {
      transfer = {key,status,...stats};
      refresh(status);
    },job.signal);
    job.signal.throwIfAborted();
    fs.rmSync(marker,{force:true});
    if (!available(key)) throw Error('缺少语音组件，请检查应用安装。');
    select(key);
    void dialog.showMessageBox({message:'本地语音模型已就绪',detail:`下次按住右 Option 时将使用${labels[keys.indexOf(key)]}。`});
  } catch (error) {
    if (!job?.signal.aborted) void dialog.showMessageBox({type:'warning',message:'未能启用本地语音模型',
      detail:`${error.message}\n仍可使用 Apple 听写，在菜单栏「语音识别模式」中重试。`});
  } finally { transfer = undefined; job = undefined; asking = false; refresh(); }
}
function snapshot() {
  const items = Object.entries(models).map(([key,{name,files}]) => {
    let used=0, total=0;
    for (const [file,[bytes]] of Object.entries(files)) {
      total+=bytes;
      for (const suffix of ['', '.part']) {
        used+=fs.statSync(path.join(root,name,file+suffix),{throwIfNoEntry:false})?.size || 0;
      }
    }
    return {key,used,total,ready:available(key)};
  });
  return {supported,items,mode:mode(),transfer,busy:asking || !!job};
}
async function remove(key) {
  if (asking || job || !Object.hasOwn(models,key)) return;
  asking=true;
  try {
    const {response}=await require('electron').dialog.showMessageBox({type:'warning',
      message:`删除${labels[keys.indexOf(key)]}的本地文件？`,
      detail:'将清除该模型及未完成的下载，保留共享运行环境。若正在使用，下次听写将切换到 Apple。',
      buttons:['取消','删除模型'],defaultId:0,cancelId:0});
    if (response!==1) return;
    const {name,files}=models[key];
    const dir=path.join(root,name);
    if (fs.lstatSync(dir,{throwIfNoEntry:false})?.isSymbolicLink()) throw Error('不支持删除链接目录');
    if (mode()===key) select('apple');
    for (const file of Object.keys(files)) {
      for (const suffix of ['', '.part']) fs.rmSync(path.join(dir,file+suffix),{force:true});
    }
    fs.rmSync(path.join(root,name+'.incomplete'),{force:true});
  } finally { asking=false; refresh(); }
}
async function manage(action,key) {
  if (action==='status') return snapshot();
  if (action==='cancel') cancel();
  else if (keys.includes(key) && action==='select') await choose(key);
  else if (Object.hasOwn(models,key) && typeof key==='string' && action==='repair') await choose(key,true);
  else if (typeof key==='string' && action==='remove') await remove(key);
  else throw Error('Invalid model action');
  return snapshot();
}
function firstUse() {
  if (supported && !fs.existsSync(pref) && !available('precise') && !available('light')) void choose();
}
const reasons = {
  apple: '极速模式', unavailable: '模型不可用', startup_error: '启动失败',
  worker_exit: '进程退出', load_timeout: '加载超时', timeout: '定稿超时',
  native_timeout: '等待超时', invalid_audio: '音频无效', no_audio: '无定稿音频',
  empty: '结果无效', inference_error: '推理失败', protocol: '响应异常',
};
function asrLabel({engine, ms, reason, cold}) {
  const source = engine === 'precise' ? 'Qwen 1.7B' : engine === 'light' ? 'Qwen 0.6B' : engine === 'apple' ? 'Apple' : '引擎未知';
  const detail = reasons[reason] || (cold ? '冷启动' : '');
  return [source, detail, ms == null ? '' : `${ms} ms`].filter(Boolean).join(' · ');
}
function createRefiner(reply, launch = spawn, selected = mode, idleMs = 300000, timeoutMs = 3500) {
  let child, active, pending, timer, engine, ready=false, cold=false, reason, started;
  function reset(failure) {
    clearTimeout(timer);
    const old = child;
    child = undefined;
    old?.kill();
    if (failure) reason = failure;
    if (pending) reply(pending, '');
    pending = undefined;
  }
  function idle() { clearTimeout(timer); timer = setTimeout(reset, idleMs); timer.unref(); }
  function start(id) {
    const next = selected();
    if (pending || engine !== next) reset();
    active = id; engine = next; started = undefined;
    cold = next !== 'apple' && (!child || !ready);
    reason = undefined;
    if (next === 'apple') {
      reason = selected === mode && preferred() !== 'apple' ? 'unavailable' : 'apple';
      return;
    }
    idle();
    if (child) return;
    ready = false;
    try {
      const proc = child = launch(python, ['-I','-u',worker,next], {stdio:['pipe','pipe','ignore']});
      const failed = () => { if (child === proc) reset(ready ? 'worker_exit' : 'startup_error'); };
      proc.once('error',failed); proc.once('close',failed); proc.stdin.on('error',failed);
      createInterface({input:proc.stdout}).on('line', line => {
        if (child !== proc) return;
        let msg;
        try { msg = JSON.parse(line); } catch { return reset('protocol'); }
        if (msg?.ready === true) { ready = true; return; }
        if (!pending || msg?.id !== pending) return;
        ready = true;
        const id = pending; pending = undefined;
        const text = typeof msg.text === 'string' ? msg.text.trim() : '';
        reason = text ? undefined : ['invalid_audio','inference_error'].includes(msg.reason) ? msg.reason : 'empty';
        reply(id, text); idle();
      });
    } catch { reset('startup_error'); }
  }
  function refine({id, pcm}) {
    if (active !== id || pending) return;
    started = performance.now();
    if (!child) return reply(id,'');
    if (typeof pcm !== 'string' || pcm.length > 1323000) { reason='invalid_audio'; return reply(id,''); }
    pending = id;
    clearTimeout(timer);
    timer = setTimeout(() => reset(ready ? 'timeout' : 'load_timeout'), timeoutMs);
    child.stdin.write(JSON.stringify({id,pcm})+'\n');
  }
  function diagnostic(msg) {
    if (active !== msg.id) return;
    const used = msg.asr === 'qwen' ? engine : ['apple','no_audio','native_timeout'].includes(msg.asr) ? 'apple' : 'unknown';
    const ms = Number.isSafeInteger(msg.asrMs) ? msg.asrMs : started == null ? null : Math.round(performance.now()-started);
    return {engine:used, selected:engine, ms, cold, reason:used !== 'apple' ? null :
      msg.asr === 'apple' ? reason || 'empty' : msg.asr};
  }
  function end(id) { if (active === id) { active = undefined; if (pending) reset(); } }
  return {start, refine, diagnostic, end, close:reset};
}

// FIFO queue transcriber for live dual-channel meeting mode.
// Reuses the same offline Qwen3-ASR MLX worker without dropping concurrent mic/sys utterances.
function createMeetingQueue({ onResult, launch = spawn, selected = mode, idleMs = 300000, timeoutMs = 15000 } = {}) {
  let child, current, timer, engine, ready = false, closed = false;
  const queue = [];

  function clearWatchdog() {
    if (timer) { clearTimeout(timer); timer = undefined; }
  }

  function scheduleIdle() {
    clearWatchdog();
    if (closed || current || queue.length > 0) return;
    timer = setTimeout(() => killWorker(), idleMs);
    timer.unref?.();
  }

  function killWorker(failureReason) {
    clearWatchdog();
    const old = child;
    child = undefined;
    ready = false;
    old?.kill();
    if (current) {
      const failed = current;
      current = undefined;
      onResult?.({ id: failed.id, meta: failed.meta, text: '', engine: engine || 'apple', reason: failureReason || 'worker_exit' });
    }
  }

  function ensureWorker(nextEngine) {
    if (child && engine === nextEngine) return true;
    killWorker();
    engine = nextEngine;
    ready = false;
    try {
      const proc = child = launch(python, ['-I', '-u', worker, nextEngine], { stdio: ['pipe', 'pipe', 'ignore'] });
      const onExit = () => {
        if (child !== proc) return;
        killWorker(ready ? 'worker_exit' : 'startup_error');
        if (!closed && queue.length > 0) setImmediate(pump);
      };
      proc.once('error', onExit);
      proc.once('close', onExit);
      proc.stdin.on('error', onExit);
      createInterface({ input: proc.stdout }).on('line', line => {
        if (child !== proc) return;
        let msg;
        try { msg = JSON.parse(line); } catch { killWorker('protocol'); return; }
        if (msg?.ready === true) { ready = true; return; }
        if (!current || msg?.id !== current.id) return;
        ready = true;
        clearWatchdog();
        const done = current;
        current = undefined;
        const text = typeof msg.text === 'string' ? msg.text.trim() : '';
        const reason = text ? undefined : (['invalid_audio', 'inference_error'].includes(msg.reason) ? msg.reason : 'empty');
        onResult?.({ id: done.id, meta: done.meta, text, engine, reason });
        pump();
      });
      return true;
    } catch {
      killWorker('startup_error');
      return false;
    }
  }

  function pump() {
    if (closed || current) return;
    if (queue.length === 0) { scheduleIdle(); return; }
    const nextEngine = selected();
    const item = queue.shift();
    if (nextEngine === 'apple') {
      onResult?.({ id: item.id, meta: item.meta, text: '', engine: 'apple', reason: 'apple' });
      setImmediate(pump);
      return;
    }
    if (typeof item.pcm !== 'string' || item.pcm.length > 1323000) {
      onResult?.({ id: item.id, meta: item.meta, text: '', engine: nextEngine, reason: 'invalid_audio' });
      setImmediate(pump);
      return;
    }
    if (!ensureWorker(nextEngine)) {
      onResult?.({ id: item.id, meta: item.meta, text: '', engine: nextEngine, reason: 'startup_error' });
      setImmediate(pump);
      return;
    }
    current = item;
    clearWatchdog();
    const waitMs = ready ? timeoutMs : Math.max(timeoutMs, 30000);
    timer = setTimeout(() => {
      killWorker(ready ? 'timeout' : 'load_timeout');
      if (!closed && queue.length > 0) setImmediate(pump);
    }, waitMs);
    child.stdin.write(JSON.stringify({ id: item.id, pcm: item.pcm }) + '\n');
  }

  function enqueue(id, pcm, meta = {}) {
    if (closed) return;
    // Cap backlog at 24 utterances to keep memory bounded under sustained load
    if (queue.length >= 24) queue.shift();
    queue.push({ id, pcm, meta });
    pump();
  }

  function pendingCount() {
    return queue.length + (current ? 1 : 0);
  }

  function close() {
    closed = true;
    queue.length = 0;
    killWorker('closed');
  }

  return { enqueue, pendingCount, close, engine: () => selected() };
}

module.exports = {workerPath, asrLabel, manage, mode, menu, createRefiner, createMeetingQueue, available, attach, firstUse, cancel};
