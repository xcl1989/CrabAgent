const { spawn } = require('node:child_process');
const { createInterface } = require('node:readline');
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const root = path.join(os.homedir(), '.crabagent', 'asr');
const python = path.join(root, '.venv', 'bin', 'python');
const worker = path.join(__dirname.replace(/app\.asar(?=\/)/, 'app.asar.unpacked'), 'voice_asr.py');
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
function mode() {
  let value = 'precise';
  try { value = fs.readFileSync(pref, 'utf8').trim(); } catch {}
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
function createRefiner(reply, launch = spawn, selected = mode, idleMs = 300000) {
  let child, active, pending, timer, engine;
  function reset() {
    clearTimeout(timer);
    const old = child;
    child = undefined;
    old?.kill();
    if (pending) reply(pending, '');
    pending = undefined;
  }
  function idle() { clearTimeout(timer); timer = setTimeout(reset, idleMs); timer.unref(); }
  function start(id) {
    active = id;
    const next = selected();
    if (pending || engine !== next) reset();
    engine = next;
    if (next === 'apple') return;
    idle();
    if (child) return;
    try {
      const proc = child = launch(python, ['-I','-u',worker,next], {stdio:['pipe','pipe','ignore']});
      const failed = () => { if (child === proc) reset(); };
      proc.once('error',failed); proc.once('close',failed); proc.stdin.on('error',failed);
      createInterface({input:proc.stdout}).on('line', line => {
        if (child !== proc || !pending) return;
        let msg;
        try { msg = JSON.parse(line); } catch { return failed(); }
        if (msg?.id !== pending) return;
        const id = pending; pending = undefined;
        reply(id, typeof msg.text === 'string' ? msg.text : ''); idle();
      });
    } catch { reset(); }
  }
  function refine({id, pcm}) {
    if (!child || active !== id || pending || typeof pcm !== 'string' || pcm.length > 1323000) return reply(id,'');
    pending = id;
    child.stdin.write(JSON.stringify({id,pcm})+'\n');
    clearTimeout(timer); timer = setTimeout(reset, 3500);
  }
  function end(id) { if (active === id) { active = undefined; if (pending) reset(); } }
  return {start, refine, end, close:reset};
}
module.exports = {manage, mode, menu, createRefiner, available, attach, firstUse, cancel};
