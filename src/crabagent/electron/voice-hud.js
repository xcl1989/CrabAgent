const path = require('node:path');

// Separate, sandboxed panel: no app preload, auth token or server access.
exports.createHud = ({ BrowserWindow, ipcMain, screen, showWindow, control }) => {
  let panel, position, ready = false, latest, dismissed, expire, flush, pointers = 0;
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
  function close() {
    clearTimeout(expire); clearTimeout(flush); flush = null;
    ready = false;
    if (panel) {
      position = panel.getBounds();
      panel.destroy(); panel = null;
    }
  }
  function paint() {
    flush = null;
    if (!ready || !panel) return;
    panel.webContents.send('hud-frame', latest);
    if (!panel.isVisible()) panel.showInactive();
  }
  ipcMain.on('hud-action', (event, action) => {
    if (!panel || event.sender !== panel.webContents || event.senderFrame !== event.sender.mainFrame) return;
    if (['pause','resume','stop'].includes(action) && !latest.done) control?.(action, latest.id);
    if (action === 'close') { dismissed = latest.id; close(); }
    if (action === 'open') showWindow();
    if (action === 'enter') clearTimeout(expire);
    if (action === 'leave' && latest.done) scheduleClose();
  });
  function scheduleClose() {
    clearTimeout(expire);
    expire = setTimeout(close, 18000);
  }
  function update(frame) {
    if (frame.paused || frame.busy) dismissed = null;
    if (dismissed === frame.id) return;
    const clean = (s, n) => typeof s === 'string' ? s.slice(0, n) : '';
    const fresh = latest?.id !== frame.id;
    latest = { id: frame.id, phase: clean(frame.phase, 24), text: clean(frame.text, 6000),
      tool: clean(frame.tool, 80), done: !!frame.done, paused: !!frame.paused, busy: !!frame.busy };
    if (fresh) { clearTimeout(expire); dismissed = null; }
    if (!panel) {
      const { workArea: a } = screen.getDisplayNearestPoint(screen.getCursorScreenPoint());
      const width = 356, height = 184;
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
    if (latest.done) scheduleClose();
  }
  const live = id => !!id && latest?.id === id && !latest.done && !latest.paused && !!panel;
  return { update, close, overlaps, live, navigation(id, tool) {
    if (live(id)) update({ ...latest, tool });
  }, visible: () => !!panel, pointer(active) {
    pointers = Math.max(0, pointers + (active ? 1 : -1));
    panel?.setIgnoreMouseEvents(pointers > 0);
  } };
};
