const { createInterface } = require('node:readline');

// A separate helper lifetime lets us revoke capture even while a desktop action blocks.
function installVoiceBridge({ ipcMain, getWindow, origin, launch, ask, powerMonitor, hud, invalidate, status, log }) {
  let current, chat;
  function closeChat() {
    if (chat) hud.close();
    chat = undefined;
  }
  if (hud) ipcMain.on('computer-feedback', (event, frame) => {
    const wc = event.sender;
    if (!trusted(wc) || event.senderFrame !== wc.mainFrame || current?.live ||
        typeof frame?.id !== 'string' || !/^[a-f0-9-]{36}$/i.test(frame.id) ||
        typeof frame.sessionId !== 'string' || !/^[a-f0-9]{16,32}$/i.test(frame.sessionId)) return;
    // Only a new desktop tool can claim the panel. Late deltas cannot reclaim
    // it after a voice clip, navigation, lock, or session switch.
    if (frame.start === true && /^macos_[a-z_]+$/.test(frame.tool)) {
      chat = { id: frame.id, sid: frame.sessionId };
    }
    if (chat?.id !== frame.id || chat.sid !== frame.sessionId) return;
    if (frame.dismiss) return closeChat();
    if (chat.finished) return;
    const {phase, text, tool, done} = frame;
    hud.update({id: 'chat:' + chat.id, sessionId: chat.sid, chat:true,
      routeLabel:'Mac 应用控制 · 返回对话 ↗', phase, text, tool, done: !!done});
    if (done) chat.finished = true;
  });
  const trusted = wc => wc && !wc.isDestroyed() && wc === getWindow()?.webContents && wc.getURL().startsWith(origin + '/');
  function stop(reason = '') {
    const old = current;
    current = undefined;
    status?.('off');
    if (!old) return;
    if (!chat) hud?.close();
    invalidate?.();
    if (old.live && !old.wc.isDestroyed()) old.wc.setBackgroundThrottling(true);
    old.refiner?.close();
    old.child?.kill();
    if (trusted(old.wc)) old.wc.send('voice-state', { event: 'off', text: reason });
  }
  for (const key of ['lock-screen', 'suspend', 'user-did-resign-active']) powerMonitor.on(key, () => { stop(); closeChat(); });
  ipcMain.handle('voice-toggle', async (event, enable, startup) => {
    const wc = event.sender;
    if (!trusted(wc) || event.senderFrame !== wc.mainFrame) throw Error('Unauthorized voice request');
    stop();
    if (enable !== true) return;
    const owner = current = { wc };
    try {
      status?.('starting');
      const allowed = await ask(startup === true);
      if (owner !== current) return;
      if (!allowed || !trusted(wc)) return stop();
      const child = owner.child = launch();
      const failed = () => { if (current === owner) stop('语音进程已退出，请重新开启'); };
      if (child.stdin) {
        child.stdin.on('error', failed);
        owner.refiner = require('./voice-asr').createRefiner((id, text) => {
          if (owner === current && trusted(wc) && child.stdin.writable)
            child.stdin.write(JSON.stringify({id, text}) + '\n');
        });
      }
      child.once('error', failed);
      child.once('close', failed);
      createInterface({ input: child.stdout }).on('line', line => {
        if (current !== owner) return;
        if (!trusted(wc)) return stop();
        let msg;
        try { msg = JSON.parse(line); } catch { return stop('语音进程输出异常'); }
        // Audio is private to the native helper and offline worker, never IPC to the page.
        if (msg?.event === 'refine') { owner.refiner?.refine(msg); return; }
        if (msg?.event === 'start') owner.refiner?.start(msg.id);
        if (msg?.event === 'final') {
          const info = owner.refiner?.diagnostic(msg);
          if (info) log?.('[voice-asr] ' + JSON.stringify(info));
          if (owner.interrupt || (msg.target && !owner.live)) {
            owner.asrLabel = info ? require('./voice-asr').asrLabel(info) : '';
          }
        }
        if (msg?.event === 'cancel' || msg?.event === 'final') owner.refiner?.end(msg.id);
        if (msg?.event === 'error') return stop(msg.text);
        if (!['installing','ready','hold','start','cancel','final'].includes(msg?.event)) return;
        if (['ready','installing','start','final','cancel'].includes(msg.event)) status?.(msg.event);
        if (msg.event === 'hold') { hud?.silence?.(); invalidate?.(); }
        if (msg.event === 'hold') owner.interrupt = owner.live ? owner.clip : null;
        if (owner.interrupt && ['hold','start','cancel','final'].includes(msg.event)) {
          msg.interrupt = owner.interrupt; // Never turn a late correction into a new request.
        } else if (msg.event === 'final' && msg.target && typeof msg.id === 'string' && !owner.live) {
          owner.clip = msg.id;
        }
        if (msg.event === 'cancel' || msg.event === 'final') owner.interrupt = null;
        wc.send('voice-state', msg);
      });
    } catch (e) { if (current === owner) stop(e.message); }
  });
  if (hud) ipcMain.on('voice-feedback', (event, frame) => {
    const wc = event.sender;
    if (!trusted(wc) || event.senderFrame !== wc.mainFrame || current?.wc !== wc ||
        !current.clip || frame?.id !== current.clip) return;
    if (!current.live) wc.setBackgroundThrottling(false);
    chat = undefined;
    current.live = true;
    hud.update(current.asrLabel ? {...frame, asrLabel:current.asrLabel} : frame);
    if (frame.done || frame.paused) invalidate?.();
    if (frame.done) {
      current.clip = null;
      current.live = false;
      wc.setBackgroundThrottling(true);
    }
  });
  return () => { stop(); closeChat(); };
}
module.exports = { installVoiceBridge };
