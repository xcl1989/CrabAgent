const { ipcRenderer } = require('electron');
window.addEventListener('DOMContentLoaded', () => {
  const $ = s => document.querySelector(s);
  const action = a => ipcRenderer.send('hud-action', a);
  for (const id of ['close', 'open']) $('#'+id).onclick = () => action(id);
  document.onmouseenter = () => action('enter');
  document.onmouseleave = () => action('leave');
  let id, start, timer, lastPhase, stopTimer;
  function stop() {
    if ($('#stop').disabled || $('#stop').hidden) return;
    $('#stop').disabled = true;
    $('strong').textContent = '正在停止';
    $('section').textContent = '正在请求终止本次执行…';
    action('stop');
    clearTimeout(stopTimer);
    stopTimer = setTimeout(() => {
      $('#stop').disabled = false;
      $('strong').textContent = '等待停止确认';
      $('section').textContent = '尚未收到确认，请重试或打开主窗口检查。';
    }, 3500);
  }
  $('#stop').onpointerdown = e => { if (e.button === 0) stop(); };
  $('#stop').onclick = stop;
  function tick() { $('time').textContent = Math.floor((Date.now() - start) / 1000) + ' 秒'; }
  ipcRenderer.on('hud-frame', (_, f) => {
    if (id !== f.id || f.done || f.phase === '停止未确认') {
      clearTimeout(stopTimer); $('#stop').disabled = false;
    } else if ($('#stop').disabled && f.phase !== '终止请求已接收') return;
    if (id !== f.id) {
      id = f.id; start = Date.now(); lastPhase = null;
      clearInterval(timer); timer = setInterval(tick, 1000); tick();
    }
    $('#toggle').hidden = $('#stop').hidden = f.done;
    $('#toggle').disabled = f.busy;
    $('#toggle').textContent = f.paused ? '继续' : '暂停';
    $('#toggle').onclick = () => action(f.paused ? 'resume' : 'pause');

    const body = $('section');
    const follow = !lastPhase || body.scrollHeight - body.clientHeight - body.scrollTop < 16;
    $('main').className = [f.done ? 'done' : '', /^等待/.test(f.phase) ? 'wait' : '', /出错|未发送|中断/.test(f.phase) ? 'error' : ''].join(' ');
    $('strong').textContent = f.phase;
    $('span').textContent = f.tool || (f.done ? '本轮反馈 · 移入停留' : '语音指令 · 实时反馈');
    if (body.textContent !== f.text) {
      body.textContent = f.text;
      if (follow) body.scrollTop = body.scrollHeight;
    }
    lastPhase = f.phase;
    if (f.done) { clearInterval(timer); tick(); if (document.body.matches(':hover')) action('enter'); }
  });
});
