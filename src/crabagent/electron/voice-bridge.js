const { createInterface } = require('node:readline');

// A separate helper lifetime lets us revoke capture even while a desktop action blocks.
function installVoiceBridge({ ipcMain, getWindow, origin, launch, ask, powerMonitor, hud, invalidate, status }) {
  let current;
  const trusted = wc => wc && !wc.isDestroyed() && wc === getWindow()?.webContents && wc.getURL().startsWith(origin + '/');
  function stop(reason = '') {
    const old = current;
    current = undefined;
    status?.('off');
    if (!old) return;
    invalidate?.();
    hud?.close();
    if (old.live && !old.wc.isDestroyed()) old.wc.setBackgroundThrottling(true);
    old.child?.kill();
    if (trusted(old.wc)) old.wc.send('voice-state', { event: 'off', text: reason });
  }
  for (const key of ['lock-screen', 'suspend', 'user-did-resign-active']) powerMonitor.on(key, () => stop());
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
      child.once('error', failed);
      child.once('close', failed);
      createInterface({ input: child.stdout }).on('line', line => {
        if (current !== owner) return;
        if (!trusted(wc)) return stop();
        let msg;
        try { msg = JSON.parse(line); } catch { return stop('语音进程输出异常'); }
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
    current.live = true;
    hud.update(frame);
    if (frame.done || frame.paused) invalidate?.();
    if (frame.done) {
      current.clip = null;
      current.live = false;
      wc.setBackgroundThrottling(true);
    }
  });
  return stop;
}
module.exports = { installVoiceBridge };
