const path = require('node:path');

const COMPACT_SIZE = { width: 380, height: 216 };
const EXPANDED_SIZE = { width: 520, height: 420 };

function isLongReply(text) {
  if (typeof text !== 'string') return false;
  const trimmed = text.trim();
  if (!trimmed) return false;
  if (trimmed.length >= 140) return true;
  if (/\n\s*\|?[\s:]*-{2,}[\s:]*\|/.test(trimmed)) return true;
  return trimmed.split(/\r?\n/).filter(l => l.trim()).length >= 5;
}

// Separate, sandboxed panel: no app preload, auth token or server access.
exports.createHud = ({ BrowserWindow, ipcMain, screen, showWindow, control }) => {
  let panel, position, ready = false, latest, dismissed, expire, flush, pointers = 0, expanded = false;
  let speech, restoreSize, autoExpanded = false, manualSize = false;
  function silence() {
    speech?.kill(); speech = undefined;
  }
  function speak(text, rate) {
    silence();
    const speed = Math.round(200 * Math.max(.6, Math.min(1.6, Number(rate) || 1)));
    const child = speech = require('node:child_process').spawn('/usr/bin/say',
      ['-v', 'Tingting', '-r', String(speed)], {stdio:['pipe','ignore','ignore']});
    child.on('error', () => {});
    child.once('close', () => { if (speech === child) speech = undefined; });
    child.stdin.on('error', () => {});
    child.stdin.end(text.replace(/[\[\]`*#]/g, ' ').slice(0, 900));
  }
  // Only pass through a synthetic gesture if its actual path may hit this panel.
  // The rest of the desktop, including post-action screenshot time, stays interactive.
  function overlaps(command, payload, frame) {
    if (!panel || !frame) return !!panel;
    const bounds = panel.getBounds();
    const steps = command === 'act' ? payload.steps : [payload];
    return !Array.isArray(steps) || steps.some(step => {
      const kind = step.type || command;
      if (['type','key','wait','press_element'].includes(kind)) return false;
      const space = step.coordSpace || step.coord_space || payload.coordSpace || (command === 'act' ? 'window' : 'global');
      const coords = (x,y) => {
        if (x == null || y == null) return [frame.x + frame.width/2, frame.y + frame.height/2];
        if (space === 'global') return [x,y];
        return [frame.x + (space === 'normalized' ? x*frame.width/1000 : x),
          frame.y + (space === 'normalized' ? y*frame.height/1000 : y)];
      };
      const [x,y] = coords(step.x,step.y);
      const [u,v] = kind === 'drag' ? coords(step.x2,step.y2) : [x,y];
      return Math.max(x,u) >= bounds.x-3 && Math.min(x,u) <= bounds.x+bounds.width+3 &&
        Math.max(y,v) >= bounds.y-3 && Math.min(y,v) <= bounds.y+bounds.height+3;
    });
  }
  function resizePanel(nextExpanded) {
    expanded = !!nextExpanded;
    if (!panel) return;
    const cur = panel.getBounds();
    const target = expanded ? EXPANDED_SIZE : COMPACT_SIZE;
    const { workArea: a } = screen.getDisplayMatching(cur);
    const clamp = (v, min, max) => Math.max(min, Math.min(v, max));
    // Anchor bottom-right corner so expanding grows upward/leftward without leaving the workArea.
    const x = clamp(cur.x + cur.width - target.width, a.x, a.x + a.width - target.width);
    const y = clamp(cur.y + cur.height - target.height, a.y, a.y + a.height - target.height);
    panel.setBounds({ x, y, width: target.width, height: target.height });
    position = { x: cur.x + cur.width - COMPACT_SIZE.width, y: cur.y + cur.height - COMPACT_SIZE.height };
    if (latest) {
      latest = { ...latest, expanded };
      paint();
    }
  }
  function close() {
    silence(); restoreSize = undefined;
    clearTimeout(expire); clearTimeout(flush); flush = null;
    ready = false;
    if (panel) {
      const b = panel.getBounds();
      position = { x: b.x + b.width - COMPACT_SIZE.width, y: b.y + b.height - COMPACT_SIZE.height };
      panel.destroy(); panel = null;
    }
    expanded = false;
    autoExpanded = false;
    manualSize = false;
  }
  function paint() {
    flush = null;
    if (!ready || !panel) return;
    panel.webContents.send('hud-frame', { ...latest, expanded });
    if (!panel.isVisible()) panel.showInactive();
  }
  ipcMain.on('hud-action', (event, action, key, indexes) => {
    if (!panel || event.sender !== panel.webContents || event.senderFrame !== event.sender.mainFrame) return;
    if (latest.chat && ['answer','stop','pause','resume','silence'].includes(action)) return;
    if (action === 'answer') {
      const q = latest.question;
      if (!q || latest.busy || latest.done || key !== q.key || !Array.isArray(indexes) ||
          !indexes.length || (!q.multiple && indexes.length !== 1) ||
          indexes.some(i => !Number.isInteger(i) || !q.options[i])) return;
      silence();
      control('answer', latest.id, key, indexes.map(i => q.options[i]).join(', '));
      return;
    }
    if (action === 'silence' || action === 'stop') silence();
    if (['pause','resume','stop'].includes(action) && !latest.done) control?.(action, latest.id);
    if (action === 'expand') { clearTimeout(expire); manualSize = true; autoExpanded = false; resizePanel(!expanded); }
    if (action === 'close') { dismissed = latest.id; close(); }
    if (action === 'open') showWindow(latest.sessionId);
    if (action === 'enter') clearTimeout(expire);
    if (action === 'leave' && latest.done) scheduleClose();
  });
  function scheduleClose() {
    clearTimeout(expire);
    if (latest.hideAfter !== 0) expire = setTimeout(close, latest.hideAfter * 1000);
  }
  function update(frame) {
    const q = !frame.done && frame.question?.key ? frame.question : undefined;
    const changed = latest?.question?.key !== q?.key || latest?.id !== frame.id;
    if (changed || frame.busy || frame.done) silence();
    if (frame.done && frame.prefs?.result && frame.phase === '本轮结束') speak(frame.text.slice(0,120), frame.prefs.rate);
    if (frame.paused || frame.busy || (changed && q)) dismissed = null;
    if (dismissed === frame.id) return;
    const clean = (s, n) => typeof s === 'string' ? s.slice(0, n) : '';
    const fresh = latest?.id !== frame.id;
    latest = { id: frame.id, chat: !!frame.chat, hideAfter: [0, 5, 10, 18, 30, 60].includes(frame.prefs?.hideAfter) ? frame.prefs.hideAfter : 18,
      asrLabel: clean(frame.asrLabel, 64),
      question:q, sessionId:clean(frame.sessionId,32), routeLabel:clean(frame.routeLabel,180), phase: clean(frame.phase, 24), text: clean(frame.text, 6000),
      tool: clean(frame.tool, 80), done: !!frame.done, paused: !!frame.paused, busy: !!frame.busy, expanded };
    if (fresh) {
      clearTimeout(expire); dismissed = null; manualSize = false;
      if (autoExpanded && expanded) { autoExpanded = false; resizePanel(false); }
    }
    if (!panel) {
      const { workArea: a } = screen.getDisplayNearestPoint(screen.getCursorScreenPoint());
      const { width, height } = COMPACT_SIZE;
      const clamp = (v, min, max) => Math.max(min, Math.min(v, max));
      const x = clamp(position?.x ?? a.x + a.width - width - 20, a.x, a.x + a.width - width);
      const y = clamp(position?.y ?? a.y + a.height - height - 24, a.y, a.y + a.height - height);
      const win = panel = new BrowserWindow({ x, y, width, height, type: 'panel', frame: false,
        transparent: true, hasShadow: false, focusable: false, show: false, resizable: false,
        skipTaskbar: true, acceptFirstMouse: true, fullscreenable: false,
        webPreferences: { sandbox: true, contextIsolation: true, nodeIntegration: false,
          backgroundThrottling: false, preload: path.join(__dirname, 'voice-hud-preload.js') } });
      win.setAlwaysOnTop(true, 'floating');
      win.setVisibleOnAllWorkspaces(true, { visibleOnFullScreen: true, skipTransformProcessType: true });
      win.setIgnoreMouseEvents(pointers > 0);
      win.webContents.setWindowOpenHandler(() => ({ action: 'deny' }));
      win.webContents.on('will-navigate', event => event.preventDefault());
      win.once('closed', () => { if (panel === win) { panel = null; close(); } });
      win.loadFile(path.join(__dirname, 'voice-hud.html')).then(() => {
        if (win === panel) { ready = true; paint(); }
      }).catch(() => { if (win === panel) close(); });
    } else if (!flush) flush = setTimeout(paint, 70);
    if (changed && q) {
      restoreSize ??= expanded;
      if (frame.prefs?.expand !== false && !expanded) resizePanel(true);
      if (!frame.busy && ['question','options'].includes(frame.prefs?.speech)) {
        const choices = q.options.map((v,i) => `${i+1}，${v}${v === q.recommended ? '，推荐' : ''}`).join('。');
        const tail = q.options.length > 5 || choices.length > 180 ? `共 ${q.options.length} 个选项，请查看悬浮窗` : choices;
        speak(q.question + (frame.prefs.speech === 'options' ? '。' + tail : ''), frame.prefs.rate);
      }
    } else if (!q && restoreSize !== undefined) {
      resizePanel(restoreSize); restoreSize = undefined;
    }
    if (frame.done && frame.phase === '本轮结束' && !q && !manualSize && !expanded && isLongReply(latest.text)) {
      autoExpanded = true;
      resizePanel(true);
    }
    if (latest.done) scheduleClose();
  }
  const live = id => !!id && latest?.id === id && !latest.chat && !latest.done && !latest.paused && !!panel;
  return { update, silence, close, overlaps, live, navigation(id, tool) {
    if (live(id)) update({ ...latest, tool });
  }, visible: () => !!panel, pointer(active) {
    pointers = Math.max(0, pointers + (active ? 1 : -1));
    panel?.setIgnoreMouseEvents(pointers > 0);
  } };
};
