// Main process only. Fixed sources; neither URLs nor file names come from IPC.
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const {promisify} = require('node:util');
const exec = promisify(require('node:child_process').execFile);
const models = require('./voice-models.json');
const uvURL = 'https://files.pythonhosted.org/packages/b2/26/bd6438cf6d84a6b0b608bcbe9f353d8e424f8fe3b1b73a768984a76bf80b/uv-0.9.5-py3-none-macosx_11_0_arm64.whl';
const uvHash = '8603bb902e578463c50c3ddd4ee376ba4172ccdf4979787f8948747d1bb0e18b';
const size = file => fs.statSync(file, {throwIfNoEntry:false})?.size || 0;
async function valid(file, bytes, hash) {
  if (!fs.existsSync(file) || (bytes && size(file) !== bytes)) return false;
  const digest = crypto.createHash('sha256');
  for await (const chunk of fs.createReadStream(file)) digest.update(chunk);
  return digest.digest('hex') === hash;
}
async function download(url, file, bytes, hash, signal) {
  if (await valid(file,bytes,hash)) return;
  const part = file+'.part';
  if (!bytes || size(part) > bytes) fs.rmSync(part,{force:true});
  if (!bytes || size(part) !== bytes) {
    try {
      await exec('/usr/bin/curl',['-q','-fsSL','--proto','=https','--proto-redir','=https',
        '--connect-timeout','12','--speed-limit','32768','--speed-time','30','-C','-','-o',part,url],{signal});
    } catch (e) {
      if (e.code === 33 || e.code === 36) fs.rmSync(part,{force:true});
      throw Error('下载中断，请检查网络后重试。');
    }
  }
  if (!await valid(part,bytes,hash)) {
    fs.rmSync(part,{force:true}); throw Error('下载文件校验失败，请重新下载。');
  }
  fs.renameSync(part,file);
}
async function runtime(root, signal) {
  const python = path.join(root,'.venv/bin/python');
  const check = () => exec(python,['-I','-c','from mlx_audio.stt import load; import mlx.core as mx; mx.default_device()'],{signal,timeout:90000});
  if (fs.existsSync(python)) {
    try { await check(); return python; } catch { signal.throwIfAborted(); }
  }
  const wheel = path.join(root,'uv-0.9.5.whl');
  await download(uvURL,wheel,0,uvHash,signal);
  const uv = path.join(root,'uv');
  await exec('/usr/bin/unzip',['-oqj',wheel,'uv-0.9.5.data/scripts/uv','-d',root],{signal});
  fs.chmodSync(uv,0o700);
  const opts = {signal,cwd:root,timeout:1800000,env:{...process.env,UV_HTTP_TIMEOUT:'180',UV_PYTHON_INSTALL_DIR:path.join(root,'python')}};
  if (!fs.existsSync(python)) await exec(uv,['--no-config','venv','--python','3.12','.venv'],opts);
  await exec(uv,['--no-config','pip','install','--python',python,'--only-binary',':all:','mlx-audio==0.6.12'],opts);
  await check();
  return python;
}
async function fromMirrors(sources, signal, attempt) {
  for (let i=0; i<sources.length; i++) {
    signal.throwIfAborted();
    try { await attempt(sources[i]); return sources[i]; }
    catch (error) {
      signal.throwIfAborted();
      if (i === sources.length-1 || error.code === 'ENOSPC') throw error;
    }
  }
}
function meter(total, initial, now=Date.now()) {
  let speed=0, last=initial, stamp=now;
  return (completed, time=Date.now()) => {
    const elapsed = time-stamp;
    if (elapsed >= 500) {
      const sample = Math.max(0,completed-last)*1000/elapsed;
      speed = speed && sample ? speed*0.65+sample*0.35 : sample;
      last=completed; stamp=time;
    }
    const remaining = Math.max(0,total-completed);
    return {completed,total,speed:Math.round(speed),eta:speed ? Math.ceil(remaining/speed) : null};
  };
}
async function install(root, key, progress, signal) {
  const {name,rev,msRev,files} = models[key];
  let sources = [
    ['ModelScope',`https://modelscope.cn/models/mlx-community/${name}/resolve/${msRev}`],
    ['Hugging Face',`https://huggingface.co/mlx-community/${name}/resolve/${rev}`],
  ];
  const dir = path.join(root,name);
  fs.mkdirSync(dir,{recursive:true});
  const disk = fs.statfsSync(root);
  const total = Object.values(files).reduce((n,[bytes])=>n+bytes,0);
  if (disk.bavail*disk.bsize < total+2e9) throw Error('磁盘空间不足，请预留至少 4 GB。');
  progress('准备本地运行环境');
  let python;
  try { python = await runtime(root,signal); }
  catch { throw Error('本地运行环境安装失败，请检查网络及磁盘空间。'); }
  let done=0;
  for (const [file,[bytes,hash]] of Object.entries(files)) {
    signal.throwIfAborted();
    const dest = path.join(dir,file);
    const chosen = await fromMirrors(sources,signal,async ([source,base]) => {
      const position = () => done+Math.min(bytes,size(dest+'.part'));
      const sample = meter(total,position());
      const tick = () => {
        const stats = sample(position());
        const pct = Math.min(99,Math.floor(100*stats.completed/total));
        progress(`下载模型 ${pct}%`,{...stats,source});
      };
      tick(); const timer=setInterval(tick,1000);
      try { await download(`${base}/${file}`,dest,bytes,hash,signal); }
      finally { clearInterval(timer); }
    });
    if (chosen !== sources[0]) sources.reverse();
    done+=bytes;
  }
  progress('验证本地模型');
  try {
    await exec(python,['-I','-c','import sys; from mlx_audio.stt import load; load(sys.argv[1])',dir],
      {signal,timeout:120000,env:{...process.env,HF_HUB_OFFLINE:'1',TRANSFORMERS_OFFLINE:'1'}});
  } catch { throw Error('本地模型加载失败，请重试。'); }
}
module.exports = {install,valid,download,runtime,fromMirrors,meter};
