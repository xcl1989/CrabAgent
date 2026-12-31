const { app, BrowserWindow, WebContentsView, Tray, Menu, nativeImage, ipcMain, session, dialog } = require('electron');
const { spawn, execSync, exec } = require('child_process');
const path = require('path');
const fs = require('fs');
const os = require('os');
const http = require('http');
const crypto = require('crypto');
const { parseBrowserUrl, allowedNetworkUrl, createLocalPreviewPolicy } = require('./computer-url-policy');
const { createComputerNetworkProxy, parseProxyResolution } = require('./computer-network-proxy');
const { stopBackend } = require('./backend-lifecycle');
const { validateGameKeys, validateGamePlan, holdGameKeys, waitGameStep } = require('./computer-game-keys');

// Allow isolated desktop verification without touching the normal profile.
if (process.env.CRAB_APP_USER_DATA_DIR) app.setPath('userData', path.resolve(process.env.CRAB_APP_USER_DATA_DIR));

const PORT = Number(process.env.CRAB_APP_PORT) || 5210;
const DIAG = process.env.CRAB_APP_DIAG === '1';
if (DIAG) console.log(`[CrabAgent] DIAG BUILD MARKER netproxy-v5 proxychain`);
const BACKEND_URL = `http://127.0.0.1:${PORT}`;
const isMac = process.platform === 'darwin';
const isWin = process.platform === 'win32';

let python = null;
let win = null;
let petWin = null;
let petDrag = null;
let petDragTimer = null;
let petLastX = null;
let petStateSaveTimer = null;
let tray = null;
let forceQuit = false;
let petQuietUntil = 0;
let authToken = null;
let collaborationView = null;
let collaborationBackgroundWindow = null;
let collaborationBridge = null;
let collaborationBridgePort = null;
let collaborationNetworkProxy = null;
let collaborationNetworkProxyReady = null;
let collaborationNetworkProxySecret = null;
let collaborationPageVersion = 0;
let collaborationObservation = null;
let collaborationTaskId = null;
let collaborationStopped = false;
let collaborationStopEpoch = 0;
let collaborationGameHold = null;
let collaborationGameDispatching = false;
let collaborationAiDispatching = false;
let collaborationActionQueue = Promise.resolve();
const collaborationPending = new Map();
const collaborationActionIds = new Map();
const collaborationGameCancellations = new Map();
let collaborationGameAction = null;
const CONFIRM_TTL_MS = 120_000;
const ACTION_ID_TTL_MS = 15 * 60_000;

function invalidateCollaborationObservation(reason) {
  collaborationGameHold?.abort();
  if (DIAG) log(`invalidate reason=${reason || 'unspecified'} -> page_version=${collaborationPageVersion + 1}`);
  collaborationPageVersion += 1;
  collaborationObservation = null;
  collaborationPending.clear();
}

const collaborationBridgeToken = require('crypto').randomBytes(32).toString('hex');

const COLLABORATION_START_URL = 'https://www.google.com/';

function normalizeBrowserUrl(rawUrl) {
  return parseBrowserUrl(rawUrl || COLLABORATION_START_URL).toString();
}

const localPreviewPolicy = createLocalPreviewPolicy({
  forbiddenPorts: () => [PORT, collaborationBridgePort, collaborationNetworkProxy?.address()?.port].filter(Boolean),
});
let localPreviewApproval = null;
async function authorizeLocalPreview(rawUrl) {
  const origin = localPreviewPolicy.origin(rawUrl);
  if (localPreviewApproval) throw new Error('LOCAL_PREVIEW_APPROVAL_PENDING');
  if (!win || win.isDestroyed()) throw new Error('LOCAL_PREVIEW_APPROVAL_UNAVAILABLE');
  const epoch = collaborationStopEpoch;
  localPreviewApproval = origin;
  try {
    const decision = await dialog.showMessageBox(win, {
      type: 'warning', title: '本地预览授权',
      message: `允许协作浏览器和 AI 访问 ${origin} 吗？`,
      detail: '授权覆盖该 origin 的所有路径，包括其他网页发起的请求。请仅授权可信的预览服务；其他端口、协议和内网地址仍被阻止。授权在 30 分钟后、暂停 AI 控制或主动撤销时失效，不会保存到磁盘。',
      buttons: ['取消', '授权此 origin'], defaultId: 0, cancelId: 0, noLink: true,
    });
    if (decision.response !== 1 || epoch !== collaborationStopEpoch) return { status: 'blocked', origin };
    localPreviewPolicy.grant(origin);
    // Close established tunnels too when the grant expires (not just new requests).
    setTimeout(() => {
      if (!localPreviewPolicy.allows(origin)) {
        collaborationView?.webContents.stop();
        collaborationNetworkProxy?.closeConnections();
        void collaborationView?.webContents.session.closeAllConnections();
        sendCollaborationBrowserState();
      }
    }, 30 * 60_000 + 1).unref();
    sendCollaborationBrowserState();
    return { status: 'authorized', origin, expires_in_seconds: 1800 };
  } finally { localPreviewApproval = null; }
}

async function revokeLocalPreviews() {
  localPreviewPolicy.clear();
  collaborationStopEpoch += 1;
  collaborationView?.webContents.stop();
  collaborationNetworkProxy?.closeConnections();
  invalidateCollaborationObservation('local-preview-revoke');
  await collaborationView?.webContents.session.closeAllConnections();
  sendCollaborationBrowserState();
}
async function checkedBrowserUrl(rawUrl) {
  return allowedNetworkUrl(normalizeBrowserUrl(rawUrl), { localPreviewPolicy });
}

let computerControlIdleTimer = null;

function describeComputerCommand(command, payload) {
  const isMac = command.startsWith('macos_');
  const surface = isMac ? 'macos' : 'browser';
  const labels = {
    macos_activate: '正在切换应用窗口',
    macos_windows: '正在查看桌面窗口',
    macos_observe: '正在读取窗口控件',
    macos_observe_visual: '正在观察窗口画面',
    macos_capture: '正在截取窗口画面',
    macos_press_element: '正在点击原生控件',
    macos_click: '正在点击窗口',
    macos_double_click: '正在双击窗口',
    macos_right_click: '正在右键点击',
    macos_move: '正在移动光标',
    macos_drag: '正在拖拽元素',
    macos_type: '正在输入文本',
    macos_key: payload?.key ? `正在按键 ${payload.key}` : '正在按键',
    macos_scroll: '正在滚动窗口',
    macos_act: Array.isArray(payload?.steps) ? `正在执行连续操作（${payload.steps.length} 步）` : '正在执行连续操作',
    macos_hold_game_keys: '正在按住游戏按键',
    macos_game_plan: '正在执行游戏操作序列',
    macos_overlay_annotate: '正在屏幕标注指引',
    navigate: '正在打开网页',
    observe: '正在读取页面结构',
    computer_observe: '正在观察页面画面',
    screenshot: '正在截取页面画面',
    click: '正在点击页面元素',
    commit_click: '正在执行已确认点击',
    point: '正在点击页面位置',
    commit_point: '正在执行已确认操作',
    type: '正在输入网页内容',
    select: '正在选择下拉项',
    scroll: '正在滚动页面',
    press_key: payload?.key ? `正在按键 ${payload.key}` : '正在按键',
    wait_for: '正在等待页面加载',
    hold_game_keys: '正在按住游戏按键',
    game_plan: '正在执行游戏操作序列',
  };
  return { surface, label: labels[command] || command };
}

function sendComputerControlState(state) {
  if (computerControlIdleTimer) {
    clearTimeout(computerControlIdleTimer);
    computerControlIdleTimer = null;
  }
  if (!win || win.isDestroyed()) return;
  win.webContents.send('computer-control-state', state);
  if (state.active) {
    // Keep the status bar smoothly lit across consecutive LLM turns, then auto-clear if idle.
    computerControlIdleTimer = setTimeout(() => {
      computerControlIdleTimer = null;
      if (win && !win.isDestroyed()) {
        win.webContents.send('computer-control-state', { active: false, surface: state.surface, action: '', label: '' });
      }
    }, 8000);
    computerControlIdleTimer.unref();
  }
}

function sendCollaborationBrowserState() {
  if (!win || win.isDestroyed() || !collaborationView) return;
  const contents = collaborationView.webContents;
  win.webContents.send('collaboration-browser-state', {
    url: contents.getURL(),
    title: contents.getTitle(),
    canGoBack: contents.canGoBack(),
    canGoForward: contents.canGoForward(),
    loading: contents.isLoading(),
    paused: collaborationStopped,
    localPreviewOrigins: localPreviewPolicy.list(),
  });
}

async function ensureCollaborationNetworkProxy(browserSession) {
  if (!collaborationNetworkProxyReady) {
    collaborationNetworkProxyReady = (async () => {
      // Honor the user's system proxy (Clash, V2Ray, corporate proxies, ...). Electron's
      // default session still follows OS settings because only the collaboration session
      // is overridden below. resolveProxy returns e.g. "PROXY 127.0.0.1:7897; DIRECT".
      const systemProxy = async (url) => {
        try {
          const result = await session.defaultSession.resolveProxy(url);
          if (DIAG) log(`resolveProxy(${url}) -> ${JSON.stringify(result)}`);
          const entry = String(result).split(';').map((item) => item.trim()).find((item) => item && !/^DIRECT$/i.test(item));
          if (!entry) return { kind: 'direct' };
          return parseProxyResolution(entry);
        } catch (error) {
          if (DIAG) log(`resolveProxy failed: ${error.message}`);
          return { kind: 'direct' };
        }
      };
      const proxy = createComputerNetworkProxy({ localPreviewPolicy, upstreamResolver: systemProxy, debug: DIAG ? (msg) => log(`[netproxy] ${msg}`) : null });
      collaborationNetworkProxy = proxy.server;
      collaborationNetworkProxySecret = proxy.proxySecret;
      await new Promise((resolve, reject) => {
        collaborationNetworkProxy.once('error', reject);
        collaborationNetworkProxy.listen(0, '127.0.0.1', resolve);
      });
      const port = collaborationNetworkProxy.address().port;
      await browserSession.setProxy({ proxyRules: `http=127.0.0.1:${port};https=127.0.0.1:${port}`, proxyBypassRules: '<-loopback>' });
      await browserSession.closeAllConnections();
      collaborationView.webContents.on('login', (event, details, authInfo, callback) => {
        if (!authInfo.isProxy) return;
        event.preventDefault();
        callback('crab', collaborationNetworkProxySecret);
      });
      browserSession.setPermissionRequestHandler((_contents, _permission, callback) => callback(false));
    })().catch((error) => {
      collaborationNetworkProxy?.close();
      collaborationNetworkProxyReady = null;
      throw error;
    });
  }
  return collaborationNetworkProxyReady;
}

function ensureCollaborationView() {
  if (collaborationView && !collaborationView.webContents.isDestroyed()) return collaborationView;
  invalidateCollaborationObservation('view-create');
  collaborationView = new WebContentsView({
    webPreferences: {
      partition: 'persist:crabagent-collaboration',
      nodeIntegration: false,
      contextIsolation: true,
      sandbox: true,
      backgroundThrottling: false,
      paintWhenInitiallyHidden: true,
    },
  });
  attachCollaborationBackground(collaborationView);
  collaborationView.webContents.setWindowOpenHandler(({ url }) => {
    try {
      invalidateCollaborationObservation('window-open');
      checkedBrowserUrl(url).then((target) => collaborationView.webContents.loadURL(target)).catch((error) => {
        log(`Blocked collaboration popup: ${error.message}`);
      });
    } catch (error) {
      log(`Blocked collaboration popup: ${error.message}`);
    }
    return { action: 'deny' };
  });
  collaborationView.webContents.on('blur', () => collaborationGameHold?.abort());
  collaborationView.webContents.on('render-process-gone', () => invalidateCollaborationObservation('render-process-gone'));
  collaborationView.webContents.on('before-input-event', () => {
    if (!collaborationGameDispatching && !collaborationAiDispatching) {
      invalidateCollaborationObservation('before-input-event');
    }
  });
  collaborationView.webContents.on('will-navigate', (event, url) => {
    try {
      normalizeBrowserUrl(url);
      invalidateCollaborationObservation('will-navigate');
    } catch {
      event.preventDefault();
    }
  });
  // Invalidation must be driven by real document changes, not by every loading signal.
  // Heavy SPA sites (airchina, booking portals) keep fetching carousel images, analytics
  // beacons and lazy fragments for minutes; each one used to bump the page version, so an
  // observation went stale before the model could act on it (observed in production:
  // page_version 5 -> 7 within a single observe/act pair).
  //  - did-navigate: a new document -> invalidate.
  //  - did-navigate-in-page: hash / pushState / replaceState keep the same document and
  //    DOM nodes (the per-element fingerprint check before dispatch still catches a
  //    route swap that rebuilt the DOM) -> state update only.
  //  - did-start-loading: subresource fetches also emit it; only a main-frame
  //    navigation invalidates.
  //  - did-stop-loading / page-title-updated: never change DOM identity -> state only.
  collaborationView.webContents.on('did-navigate', () => {
    invalidateCollaborationObservation('did-navigate');
    sendCollaborationBrowserState();
  });
  collaborationView.webContents.on('did-start-loading', () => {
    if (!collaborationView.webContents.isLoadingMainFrame()) return;
    invalidateCollaborationObservation('did-start-loading');
    sendCollaborationBrowserState();
  });
  for (const eventName of ['did-navigate-in-page', 'did-stop-loading', 'page-title-updated']) {
    collaborationView.webContents.on(eventName, () => { sendCollaborationBrowserState(); });
  }
  const browserSession = collaborationView.webContents.session;
  browserSession.webRequest.onBeforeRequest((details, callback) => {
    // Deny network access before Chromium follows redirects or loads subresources.
    if (['data:', 'blob:'].some((scheme) => details.url.startsWith(scheme)) && details.resourceType !== 'mainFrame') {
      callback({ cancel: false });
      return;
    }
    checkedBrowserUrl(details.url).then(() => callback({ cancel: false }), () => callback({ cancel: true }));
  });
  browserSession.on('will-download', (event) => event.preventDefault());
  ensureCollaborationNetworkProxy(browserSession).then(() => collaborationView.webContents.loadURL(COLLABORATION_START_URL)).catch((error) => {
    log(`Collaboration browser initial navigation failed: ${error.message}`);
  });
  return collaborationView;
}

function attachCollaborationBackground(view) {
  if (!collaborationBackgroundWindow || collaborationBackgroundWindow.isDestroyed()) {
    collaborationBackgroundWindow = new BrowserWindow({
      show: false,
      frame: false,
      skipTaskbar: true,
      focusable: false,
      opacity: 0,
      x: -10000,
      y: -10000,
      width: 1200,
      height: 800,
      webPreferences: { backgroundThrottling: false, paintWhenInitiallyHidden: true },
    });
  }
  if (!collaborationBackgroundWindow.contentView.children.includes(view)) {
    collaborationBackgroundWindow.contentView.addChildView(view);
  }
  const bounds = view.getBounds();
  const width = bounds.width > 1 ? bounds.width : 1200;
  const height = bounds.height > 1 ? bounds.height : 800;
  collaborationBackgroundWindow.setContentSize(width, height);
  view.setBounds({ x: 0, y: 0, width, height });
  collaborationBackgroundWindow.showInactive();
}

function isCollaborationViewAttached() {
  if (!win || win.isDestroyed() || !collaborationView || collaborationView.webContents.isDestroyed()) return false;
  try {
    return Boolean(win.contentView?.children?.includes(collaborationView));
  } catch {
    return false;
  }
}

const CAPTURE_PAGE_TIMEOUT_MS = 3500;
const CAPTURE_CDP_TIMEOUT_MS = 5000;

function isNonEmptyNativeImage(image) {
  if (!image || typeof image.isEmpty !== 'function' || image.isEmpty()) return false;
  const size = typeof image.getSize === 'function' ? image.getSize() : { width: 0, height: 0 };
  return size.width > 0 && size.height > 0;
}

function withTimeout(promise, ms, label) {
  let timer = null;
  return Promise.race([
    promise,
    new Promise((_, reject) => {
      timer = setTimeout(() => reject(new Error(`${label} timed out after ${ms}ms`)), ms);
    }),
  ]).finally(() => {
    if (timer) clearTimeout(timer);
  });
}

async function capturePageViaCdp(webContents) {
  const dbg = webContents?.debugger;
  if (!dbg) return null;
  const alreadyAttached = typeof dbg.isAttached === 'function' && dbg.isAttached();
  if (!alreadyAttached) {
    dbg.attach('1.3');
  }
  try {
    const result = await withTimeout(
      dbg.sendCommand('Page.captureScreenshot', { format: 'jpeg', quality: 75 }),
      CAPTURE_CDP_TIMEOUT_MS,
      'CDP Page.captureScreenshot',
    );
    if (!result || typeof result.data !== 'string' || !result.data) return null;
    const img = nativeImage.createFromBuffer(Buffer.from(result.data, 'base64'));
    return isNonEmptyNativeImage(img) ? img : null;
  } finally {
    if (!alreadyAttached) {
      try {
        if (typeof dbg.isAttached === 'function' && dbg.isAttached()) dbg.detach();
      } catch {}
    }
  }
}

async function captureWebContentsSafe(webContents) {
  try {
    const image = await withTimeout(webContents.capturePage(), CAPTURE_PAGE_TIMEOUT_MS, 'capturePage');
    if (isNonEmptyNativeImage(image)) return image;
    log('[CollabView] capturePage returned empty image; falling back to CDP Page.captureScreenshot');
  } catch (err) {
    log(`[CollabView] capturePage failed (${err.message}); falling back to CDP Page.captureScreenshot`);
  }
  try {
    const cdpImage = await capturePageViaCdp(webContents);
    if (isNonEmptyNativeImage(cdpImage)) return cdpImage;
  } catch (err) {
    log(`[CollabView] CDP Page.captureScreenshot fallback failed: ${err.message}`);
  }
  return nativeImage.createEmpty();
}

async function captureCollaborationPage(view) {
  if (isCollaborationViewAttached() || (collaborationBackgroundWindow && !collaborationBackgroundWindow.isDestroyed()
      && collaborationBackgroundWindow.contentView.children.includes(view))) {
    return captureWebContentsSafe(view.webContents);
  }

  // A detached WebContentsView keeps its DOM alive but capturePage returns an
  // empty NativeImage. Temporarily composite it in a hidden window so chats
  // outside the browser page can still inspect the shared browser.
  const previousBounds = view.getBounds();
  const width = Math.max(1, previousBounds.width);
  const height = Math.max(1, previousBounds.height);
  const captureWindow = new BrowserWindow({
    show: false,
    frame: false,
    skipTaskbar: true,
    width,
    height,
    webPreferences: {
      backgroundThrottling: false,
      paintWhenInitiallyHidden: true,
    },
  });
  try {
    captureWindow.contentView.addChildView(view);
    view.setBounds({ x: 0, y: 0, width, height });
    await new Promise((resolve) => setTimeout(resolve, 50));
    return await captureWebContentsSafe(view.webContents);
  } finally {
    try { captureWindow.contentView.removeChildView(view); } catch {}
    try { view.setBounds(previousBounds); } catch {}
    captureWindow.destroy();
  }
}

function setCollaborationViewBounds(bounds, visible) {
  if (!win || win.isDestroyed()) {
    log('[CollabView] setBounds skipped: win not available');
    return false;
  }
  if (!visible) {
    invalidateCollaborationObservation();
    log('[CollabView] hide requested');
    if (collaborationView) {
      try {
        if (win.contentView && win.contentView.children && win.contentView.children.includes(collaborationView)) {
          win.contentView.removeChildView(collaborationView);
          log('[CollabView] removed from contentView');
        }
      } catch (e) { log('[CollabView] hide error: ' + e.message); }
      try {
        if (typeof win.removeBrowserView === 'function') win.removeBrowserView(collaborationView);
      } catch {}
      attachCollaborationBackground(collaborationView);
    }
    return false;
  }
  if (!bounds || ![bounds.x, bounds.y, bounds.width, bounds.height].every(Number.isFinite)) {
    log('[CollabView] invalid bounds: ' + JSON.stringify(bounds));
    return false;
  }

  const view = ensureCollaborationView();
  if (collaborationBackgroundWindow && !collaborationBackgroundWindow.isDestroyed()
      && collaborationBackgroundWindow.contentView.children.includes(view)) {
    collaborationBackgroundWindow.contentView.removeChildView(view);
  }
  const nextBounds = {
    x: Math.max(0, Math.round(bounds.x)),
    y: Math.max(0, Math.round(bounds.y)),
    width: Math.max(1, Math.round(bounds.width)),
    height: Math.max(1, Math.round(bounds.height)),
  };
  log('[CollabView] show bounds=' + JSON.stringify(nextBounds));


  // Try contentView API (Electron 30+)
  let added = false;
  try {
    if (win.contentView && typeof win.contentView.addChildView === 'function') {
      const children = win.contentView.children || [];
      if (!children.includes(view)) {
        win.contentView.addChildView(view);
        const types = (win.contentView.children || []).map(function(c) { try { return c.constructor.name; } catch { return '?'; } });
        log('[CollabView] addChildView OK, children=' + (win.contentView.children || []).length + ', types=' + JSON.stringify(types));
      }
      added = true;
    }
  } catch (e) {
    log('[CollabView] addChildView error: ' + e.message);
  }

  // Fallback: setBrowserView
  if (!added) {
    try {
      win.setBrowserView(view);
      log('[CollabView] setBrowserView fallback OK');
      added = true;
    } catch (e) {
      log('[CollabView] setBrowserView error: ' + e.message);
    }
  }

  try {
    view.setBounds(nextBounds);
    log('[CollabView] setBounds OK, actual=' + JSON.stringify(view.getBounds()));
  } catch (e) {
    log('[CollabView] setBounds error: ' + e.message);
  }

  invalidateCollaborationObservation();
  sendCollaborationBrowserState();
  return true;
}


function collaborationBridgeJson(res, status, payload) {
  res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' });
  res.end(JSON.stringify(payload));
}

const COLLAB_MAX_ELEMENTS = 160;
const HIGH_RISK_ACTION_RE = /pay|payment|purchase|order|delete|remove|send|transfer|checkout|publish|account|security|destroy|revoke|unsubscribe|付款|支付|下单|删除|发送|转账|发布|账号|安全|注销/i;
const BENIGN_SEARCH_RE = /^(search|find|filter|go|query|lookup|搜索|查询|查找|筛选|检索)$/i;

function collaborationSnapshotScript(pageVersion) {
  return `(() => {
    const MAX_ELEMENTS = ${COLLAB_MAX_ELEMENTS};
    const isSensitive = ${isSensitiveInput.toString()};
    const highRiskRe = ${HIGH_RISK_ACTION_RE.toString()};
    const interactiveSel = 'a, button, input, select, textarea, summary, [contenteditable], [role="button"], [role="link"], [role="tab"], [role="menuitem"], [role="option"], [role="checkbox"], [role="radio"], [role="switch"], [role="textbox"], [role="combobox"], [role="searchbox"], [tabindex]:not([tabindex="-1"])';
    const seen = new Set();
    const candidates = [];
    const vw = innerWidth;
    const vh = innerHeight;

    function collectRoot(root, offsetX, offsetY, depth) {
      if (!root || depth > 4 || candidates.length >= 600) return;
      const win = root.defaultView || root.ownerDocument?.defaultView || window;
      const all = root.querySelectorAll('*');
      for (const el of all) {
        if (candidates.length >= 600) break;
        if (el.tagName === 'IFRAME') {
          try {
            const childDoc = el.contentDocument;
            if (childDoc && childDoc.body) {
              const r = el.getBoundingClientRect();
              if (r.width > 0 && r.height > 0) {
                collectRoot(childDoc, offsetX + r.left, offsetY + r.top, depth + 1);
              }
            }
          } catch (_) { /* Cross-origin iframe: isolated by SOP */ }
          continue;
        }
        if (el.shadowRoot) {
          collectRoot(el.shadowRoot, offsetX, offsetY, depth + 1);
        }
        if (seen.has(el)) continue;
        let match = false;
        try { match = el.matches(interactiveSel); } catch (_) {}
        if (!match) {
          const hasClickAttr = el.hasAttribute('onclick');
          if (hasClickAttr) {
            match = true;
          } else if (el.tagName === 'DIV' || el.tagName === 'SPAN' || el.tagName === 'LI' || el.tagName === 'LABEL') {
            const st = win.getComputedStyle(el);
            if (st.cursor === 'pointer' && !el.querySelector(interactiveSel)) {
              const txt = String(el.innerText || el.getAttribute('aria-label') || '').trim();
              if (txt.length > 0 && txt.length <= 120) match = true;
            }
          }
        }
        if (!match) continue;
        if (el.disabled || el.getAttribute('aria-disabled') === 'true') continue;
        const rect = el.getBoundingClientRect();
        if (!rect.width || !rect.height) continue;
        const style = win.getComputedStyle(el);
        if (style.display === 'none' || style.visibility === 'hidden' || Number(style.opacity) === 0) continue;
        seen.add(el);
        const x = rect.x + offsetX;
        const y = rect.y + offsetY;
        const inViewport = (x + rect.width > 0 && x < vw && y + rect.height > 0 && y < vh);
        candidates.push({ el, x, y, width: rect.width, height: rect.height, inViewport, offsetX, offsetY, inMainDoc: depth === 0 });
      }
    }

    collectRoot(document, 0, 0, 0);

    // Viewport-first prioritization: visible controls in the current viewport come first
    // in natural top-to-bottom, left-to-right order so header/footer links never starve
    // the active page content.
    const inView = candidates.filter((c) => c.inViewport);
    const outView = candidates.filter((c) => !c.inViewport);
    const byReadingOrder = (a, b) => (Math.abs(a.y - b.y) > 8 ? a.y - b.y : a.x - b.x);
    inView.sort(byReadingOrder);
    outView.sort(byReadingOrder);
    const ordered = inView.concat(outView).slice(0, MAX_ELEMENTS);

    const elemMap = new Map();
    const elements = [];
    let index = 1;
    for (const item of ordered) {
      const el = item.el;
      const type = (el.type || '').toLowerCase();
      const rawLabel = String(el.innerText || el.placeholder || el.getAttribute('aria-label') || el.title || el.name || '').trim().slice(0, 100);
      const labelledBy = (el.getAttribute('aria-labelledby') || '').split(/\\s+/).filter(Boolean)
        .map(id => el.getRootNode().getElementById(id)?.innerText || '').join(' ');
      const accessible = String(el.getAttribute('aria-label') || labelledBy || el.labels?.[0]?.innerText || '').trim().slice(0, 100);
      const sensitive = isSensitive(type, [rawLabel, el.name, el.id, el.autocomplete, accessible].join(' '));
      const label = sensitive ? '[sensitive field]' : rawLabel;
      const risk = highRiskRe.test(label);
      const selector = sensitive ? '' : (item.inMainDoc && el.id) ? '#' + CSS.escape(el.id) : '[data-crab-collab="' + index + '"]';
      try { el.setAttribute('data-crab-collab', String(index)); } catch (_) {}
      elemMap.set(index, { el, offsetX: item.offsetX, offsetY: item.offsetY });
      elements.push({
        index,
        bounds: { x: Math.round(item.x), y: Math.round(item.y), width: Math.round(item.width), height: Math.round(item.height) },
        in_viewport: item.inViewport,
        ...(el.getRootNode().activeElement === el ? { focused: true } : {}),
        tag: el.tagName.toLowerCase(),
        type,
        role: el.getAttribute('role') || '',
        text: label,
        ...(!sensitive && accessible && accessible !== label ? { accessible } : {}),
        ...(el.closest('dialog[open], [role="dialog"], [role="alertdialog"], [aria-modal="true"]') ? { in_dialog: true } : {}),
        ...(el.isContentEditable ? { editable: true } : {}),
        selector,
        sensitive,
        risk,
        fingerprint: [el.tagName, type, el.id, el.name, rawLabel].join('|').slice(0, 240),
      });
      index += 1;
    }
    window.__crabCollabElements = elemMap;

    const clone = document.body?.cloneNode(true);
    clone?.querySelectorAll('input, textarea, select, [contenteditable], [data-sensitive], [aria-live], script, style')
      .forEach((node) => node.replaceWith(document.createTextNode('[redacted]')));
    const bodyText = String(clone?.textContent || '').replace(/\s+/g, ' ').slice(0, 5000);
    const visual_surface = Array.from(document.querySelectorAll('canvas, video, iframe')).some(el => {
      const r = el.getBoundingClientRect();
      return r.width >= 120 && r.height >= 80 && r.bottom > 0 && r.right > 0 && r.top < vh && r.left < vw;
    });
    const dialogs = document.querySelectorAll('dialog[open], [role="dialog"], [role="alertdialog"], [aria-modal="true"]');
    const visible_dialogs = Array.from(dialogs).filter(el => {
      const rect = el.getBoundingClientRect();
      return rect.width && rect.height && rect.bottom > 0 && rect.right > 0 && rect.top < vh && rect.left < vw
        && el.checkVisibility({ opacityProperty: true, visibilityProperty: true });
    }).length;
    return { page_version: ${pageVersion}, url: location.href, title: document.title, visual_surface, visible_dialogs, text: bodyText, viewport: { width: vw, height: vh, scrollY }, elements };
  })()`;
}

function collaborationSomOverlayScript(elements) {
  const badges = (elements || [])
    .filter((e) => e.in_viewport !== false && !e.sensitive && e.bounds && e.bounds.width >= 4 && e.bounds.height >= 4)
    .slice(0, 90)
    .map((e) => ({ i: e.index, x: e.bounds.x, y: e.bounds.y, w: e.bounds.width, h: e.bounds.height }));
  return `(() => {
    document.getElementById('__crab_som_overlay')?.remove();
    const badges = ${JSON.stringify(badges)};
    if (!badges.length) return;
    const host = document.createElement('div');
    host.id = '__crab_som_overlay';
    host.style.cssText = 'position:fixed;inset:0;pointer-events:none;z-index:2147483647;overflow:hidden;';
    const placed = [];
    for (const b of badges) {
      const bx = Math.max(0, Math.min(innerWidth - 22, b.x));
      const by = Math.max(0, Math.min(innerHeight - 16, b.y));
      // Skip badge if another badge is already within 14px to avoid visual clutter.
      if (placed.some((p) => Math.abs(p.x - bx) < 16 && Math.abs(p.y - by) < 14)) continue;
      placed.push({ x: bx, y: by });
      const box = document.createElement('div');
      box.style.cssText = 'position:fixed;left:' + b.x + 'px;top:' + b.y + 'px;width:' + b.w + 'px;height:' + b.h + 'px;border:1px solid rgba(255,90,31,0.55);box-sizing:border-box;border-radius:2px;';
      const tag = document.createElement('div');
      tag.textContent = String(b.i);
      tag.style.cssText = 'position:fixed;left:' + bx + 'px;top:' + by + 'px;background:#ff5a1f;color:#fff;font:700 10px/12px -apple-system,monospace;padding:1px 3px;border-radius:2px;box-shadow:0 1px 2px rgba(0,0,0,0.35);';
      host.appendChild(box);
      host.appendChild(tag);
    }
    document.documentElement.appendChild(host);
  })()`;
}

// Hash-only URL changes (SPA routes via history.replaceState / pushState, carousels that
// update #slide, tab widgets) keep the same document and DOM nodes. They must not be
// treated as a navigation: before this, every hash update made an observation stale
// because the recorded URL no longer matched webContents.getURL().
function comparableUrl(rawUrl) {
  try {
    const parsed = new URL(rawUrl);
    parsed.hash = '';
    return parsed.toString();
  } catch {
    return String(rawUrl || '').split('#')[0];
  }
}

async function requireCurrentPageVersion(payload) {
  const requested = Number(payload.page_version);
  // Compare the live renderer viewport with the one recorded at observe time. Using the
  // renderer's own innerWidth/innerHeight on both sides (not view.getBounds(), which
  // updates ~100ms before the renderer re-lays out after the view moves between the
  // background and visible windows) removes a race that made the first action after a
  // page switch fail with STALE_PAGE.
  let viewportMoved = false;
  if (collaborationObservation) {
    const live = await collaborationView.webContents
      .executeJavaScript('({ width: innerWidth, height: innerHeight })', true)
      .catch(() => null);
    const recorded = collaborationObservation.viewport;
    viewportMoved = Boolean(live && (Math.abs(live.width - recorded.width) > 4
      || Math.abs(live.height - recorded.height) > 4));
  }
  if (!Number.isInteger(requested) || requested !== collaborationPageVersion
      || !collaborationObservation || collaborationObservation.page_version !== requested
      || comparableUrl(collaborationObservation.url) !== comparableUrl(collaborationView.webContents.getURL())
      || payload.observation_id !== collaborationObservation.id
      || Date.now() - collaborationObservation.capturedAt > 30_000
      || viewportMoved) {
    const error = new Error('STALE_PAGE: observe the page again before acting');
    error.code = 'STALE_PAGE';
    throw error;
  }
}

function isSensitiveInput(type, label) {
  return ['password', 'hidden', 'file'].includes(type)
    || /password|passcode|otp|one.time|verification|captcha|recaptcha|hcaptcha|human.challenge|cvv|card|credit|bank|iban|security|ssn|passport|id.card|银行卡|密码|验证码|校验码|支付|身份证|人机验证/i.test(label);
}

// Bound the wait in the main process too: background renderers can throttle timers.
async function waitForCollaborationQuiet(contents) {
  let timer;
  try {
    const quiet = contents.executeJavaScript(`new Promise(resolve => {
      const started = performance.now();
      let last = started;
      const observer = new MutationObserver(() => { last = performance.now(); });
      observer.observe(document, { subtree: true, childList: true, characterData: true,
        attributes: true, attributeFilter: ['class', 'style', 'hidden', 'open', 'aria-expanded', 'aria-busy'] });
      function check() {
        const now = performance.now();
        const stable = document.readyState !== 'loading' && now - last >= 100;
        if (stable || now - started >= 800) {
          observer.disconnect();
          resolve(stable);
        } else setTimeout(check, 50);
      }
      setTimeout(check, 150);
    })`, false);
    return await Promise.race([quiet, new Promise(resolve => { timer = setTimeout(() => resolve(false), 900); })]);
  } catch {
    return false; // navigation replaced the renderer context
  } finally {
    clearTimeout(timer);
  }
}

function preferBrowserDom(snapshot, mode) {
  if (mode === 'dom') return true;
  if (mode !== 'auto' || snapshot.visual_surface || snapshot.dom_settled === false) return false;
  return snapshot.elements.some(el => el.in_viewport && !el.sensitive && (el.text || el.accessible)
    && (!snapshot.visible_dialogs || el.in_dialog)
    && ['input', 'button', 'textarea', 'select', 'a'].includes(el.tag));
}

function browserCrop(region, viewport, size) {
  const { x, y, width, height } = region;
  if (![x, y, width, height].every(Number.isSafeInteger) || x < 0 || y < 0 || width <= 0 || height <= 0
      || x + width > viewport.width || y + height > viewport.height) throw new Error('INVALID_REGION');
  const sx = size.width / viewport.width, sy = size.height / viewport.height;
  const left = Math.floor(x * sx), top = Math.floor(y * sy);
  return { x: left, y: top, width: Math.min(size.width, Math.ceil((x + width) * sx)) - left,
    height: Math.min(size.height, Math.ceil((y + height) * sy)) - top };
}

async function handleCollaborationBridge(command, payload) {
  const view = ensureCollaborationView();
  const contents = view.webContents;
  if (command === 'release') {
    collaborationTaskId = null;
    invalidateCollaborationObservation('task-release');
    sendComputerControlState({ active: false, surface: 'browser', action: '', label: '' });
    if (macosHelperDaemon) {
      void runMacosHelper({ command: 'overlay_clear' }).catch(() => {});
      void runMacosHelper({ command: 'takeover_disarm' }).catch(() => {});
    }
    return { released: true };
  }
  if (command === 'stop') {
    cancelMacosGameHold();
    collaborationStopped = true;
    await revokeLocalPreviews();
    collaborationTaskId = null;
    invalidateCollaborationObservation();
    sendComputerControlState({ active: false, surface: 'browser', action: '', label: '' });
    if (macosHelperDaemon) {
      void runMacosHelper({ command: 'overlay_clear' }).catch(() => {});
      void runMacosHelper({ command: 'takeover_disarm' }).catch(() => {});
    }
    return { stopped: true };
  }
  if (command === 'resume') {
    collaborationStopped = false;
    collaborationTaskId = null;
    invalidateCollaborationObservation();
    if (macosHelperDaemon) {
      void runMacosHelper({ command: 'takeover_reset' }).catch(() => {});
    }
    return { resumed: true };
  }
  if (collaborationStopped && !['status', 'observe', 'computer_observe', 'screenshot'].includes(command)) {
    throw new Error('STOPPED: browser actions are paused');
  }
  if (command === 'status') return { page_version: collaborationPageVersion, url: contents.getURL(), title: contents.getTitle(), loading: contents.isLoading() };
  if (command === 'authorize_local_preview') return authorizeLocalPreview(payload.url);
  if (command === 'navigate') {
    const target = await checkedBrowserUrl(payload.url);
    await ensureCollaborationNetworkProxy(contents.session);
    invalidateCollaborationObservation();
    try {
      await contents.loadURL(target);
    } catch (loadError) {
      invalidateCollaborationObservation();
      throw new Error(`NAVIGATION_FAILED: ${loadError.message}`);
    }
    return { page_version: collaborationPageVersion, url: contents.getURL(), title: contents.getTitle() };
  }
  if (command === 'observe') {
    // Right after the view moves between the background window (1200x800) and the
    // visible window, view.getBounds() updates immediately while the renderer's
    // innerWidth/innerHeight settles ~100ms later. If we snapshot in that window the
    // recorded viewport is already wrong by the time the model acts (first action after
    // a page switch failed with STALE_PAGE). Only wait when they actually disagree, so
    // the steady-state path pays nothing.
    for (let attempt = 0; attempt < 8; attempt++) {
      const bounds = view.getBounds();
      const live = await contents.executeJavaScript('({ width: innerWidth, height: innerHeight })', true).catch(() => null);
      if (!live || (Math.abs(live.width - bounds.width) <= 4 && Math.abs(live.height - bounds.height) <= 4)) break;
      await new Promise((resolve) => setTimeout(resolve, 50));
    }
    // Observe can race a transient navigation burst (start-page retries, layout settling).
    // Retry once after a short delay before giving up, per the design's retry-once rule.
    let snapshot = null;
    for (let attempt = 0; attempt < 2; attempt++) {
      snapshot = await contents.executeJavaScript(collaborationSnapshotScript(collaborationPageVersion), true);
      if (snapshot.page_version === collaborationPageVersion && comparableUrl(snapshot.url) === comparableUrl(contents.getURL())) break;
      if (attempt === 0) {
        log(`Observation stale: expected=${collaborationPageVersion} got=${snapshot.page_version} snapshotUrl=${snapshot.url} liveUrl=${contents.getURL()} loading=${contents.isLoading()}`);
        await new Promise((resolve) => setTimeout(resolve, 300));
      }
    }
    // Chromium error pages report chrome-error://chromewebdata/ as location.href while
    // getURL() keeps the attempted target. Treat them as the same document so the model
    // can observe the error text and navigate away instead of failing forever.
    const observedUrl = snapshot.url.startsWith('chrome-error://') ? contents.getURL() : snapshot.url;
    if (snapshot.page_version !== collaborationPageVersion || comparableUrl(observedUrl) !== comparableUrl(contents.getURL())) {
      throw new Error(`STALE_PAGE: navigation during observation (expected=${collaborationPageVersion} got=${snapshot.page_version} liveUrl=${contents.getURL()})`);
    }
    collaborationPending.clear();
    collaborationObservation = {
      page_version: collaborationPageVersion,
      url: observedUrl,
      id: crypto.randomUUID(),
      capturedAt: Date.now(),
      elements: new Map(snapshot.elements.map((item) => [item.index, item.fingerprint])),
      viewport: { ...snapshot.viewport },
    };
    snapshot.url = observedUrl;
    return { ...snapshot, protocol_version: 1, runtime_id: 'browser:collaboration',
      surface_id: String(contents.id), captured_at_ms: collaborationObservation.capturedAt, observation_id: collaborationObservation.id };
  }
  if (command === 'computer_observe') {
    const settled = payload?.settle ? await waitForCollaborationQuiet(contents) : undefined;
    const snapshot = await handleCollaborationBridge('observe', {});
    if (settled !== undefined) snapshot.dom_settled = settled && !contents.isLoading();
    if (!payload?.region && preferBrowserDom(snapshot, payload?.mode)) return { ...snapshot, observation_mode: 'dom' };
    const observation = collaborationObservation;
    const bounds = view.getBounds();
    const withSom = payload?.som !== false;
    let image;
    try {
      if (withSom && Array.isArray(snapshot.elements) && snapshot.elements.length > 0) {
        await contents.executeJavaScript(collaborationSomOverlayScript(snapshot.elements), true).catch(() => {});
      }
      image = await captureCollaborationPage(view);
    } finally {
      if (withSom) {
        await contents.executeJavaScript("document.getElementById('__crab_som_overlay')?.remove()", true).catch(() => {});
      }
    }
    const full = image.getSize();
    if (payload?.region) image = image.crop(browserCrop(payload.region, snapshot.viewport, full));
    const dimensions = image.getSize();
    const jpeg = image.toJPEG(75);
    if (image.isEmpty() || dimensions.width <= 0 || dimensions.height <= 0 || jpeg.length === 0) {
      throw new Error('CAPTURE_FAILED: Electron returned an empty screenshot');
    }
    if (jpeg.length > 2_000_000) throw new Error('CAPTURE_FAILED: screenshot exceeds size limit');
    const after = await contents.executeJavaScript(`(() => ({url: location.href, width: innerWidth, height: innerHeight, scrollY}))()`, true);
    const beforeUrl = snapshot.url.startsWith('chrome-error://') ? contents.getURL() : snapshot.url;
    const afterUrl = after.url.startsWith('chrome-error://') ? contents.getURL() : after.url;
    // Only a navigation or a replaced observation makes the screenshot unusable.
    // Viewport/scroll drift while the screenshot was in flight is a layout concern:
    // element bounds are re-read from the DOM right before every action, and
    // requireCurrentPageVersion compares against the live viewport separately.
    if (observation !== collaborationObservation || comparableUrl(beforeUrl) !== comparableUrl(contents.getURL()) || comparableUrl(afterUrl) !== comparableUrl(beforeUrl)) {
      throw new Error('STALE_PAGE: viewport changed during screenshot');
    }
    return { ...snapshot, observation_mode: 'visual', screenshot: { width: dimensions.width, height: dimensions.height,
      ...(payload?.region ? { region: payload.region } : {}),
      scale_x: full.width / bounds.width, scale_y: full.height / bounds.height },
      mime: 'image/jpeg', data_url: `data:image/jpeg;base64,${jpeg.toString('base64')}` };
  }
  if (command === 'screenshot') return handleCollaborationBridge('computer_observe', payload);
  if (command === 'click' || command === 'commit_click') {
    await requireCurrentPageVersion(payload);
    if (command === 'commit_click' && !payload.pending_action_id) throw new Error('APPROVAL_INVALID');
    const index = Number(payload.index);
    if (!Number.isInteger(index) || index < 1 || index > COLLAB_MAX_ELEMENTS) throw new Error('Invalid element index');
    const observation = collaborationObservation;
    const target = await contents.executeJavaScript(`(async () => {
      const entry = window.__crabCollabElements?.get(${index});
      const el = entry?.el?.isConnected ? entry.el : document.querySelector('[data-crab-collab="${index}"]');
      if (!el) throw new Error('Element not found; observe again');
      const offsetX = entry?.el === el ? (entry.offsetX || 0) : 0;
      const offsetY = entry?.el === el ? (entry.offsetY || 0) : 0;
      const type = String(el.type || '').toLowerCase();
      const rawLabel = String(el.innerText || el.placeholder || el.getAttribute('aria-label') || el.title || el.name || '').trim().slice(0, 100);
      const label = rawLabel;
      const fingerprint = [el.tagName, type, el.id, el.name, rawLabel].join('|').slice(0, 240);
      el.scrollIntoView({ block: 'center', inline: 'center', behavior: 'instant' });
      // Occluded/minimized windows throttle rAF; never wait on it unbounded.
      await new Promise((resolve) => {
        let done = false;
        const finish = () => { if (!done) { done = true; resolve(); } };
        requestAnimationFrame(() => requestAnimationFrame(finish));
        setTimeout(finish, 300);
      });
      const rect = el.getBoundingClientRect();
      const localX = rect.left + rect.width / 2;
      const localY = rect.top + rect.height / 2;
      const x = Math.round(localX + offsetX);
      const y = Math.round(localY + offsetY);
      if (!rect.width || !rect.height || x < 0 || y < 0 || x >= innerWidth || y >= innerHeight) {
        throw new Error('Element is covered or outside the viewport; observe again');
      }
      const rootNode = el.getRootNode();
      const hitDoc = (rootNode && typeof rootNode.elementFromPoint === 'function') ? rootNode : el.ownerDocument || document;
      const hit = hitDoc.elementFromPoint(Math.round(localX), Math.round(localY));
      if (hit && hit !== el && !el.contains(hit) && !hit.contains(el)) {
        throw new Error('Element is covered or outside the viewport; observe again');
      }
      const form = el.closest('form');
      const context = String(form?.innerText || '').slice(0, 250);
      const sensitive = ${isSensitiveInput.toString()}(type, [el.getAttribute('aria-label'), el.name, el.id, el.autocomplete, label, context].join(' '));
      const isSearchForm = Boolean(form && (
        form.getAttribute('role') === 'search'
        || ${BENIGN_SEARCH_RE.toString()}.test(label)
        || (form.querySelector('input[type="search"], input[name*="search" i], input[name="q"], input[name="wd"]') && !form.querySelector('input[type="password"]'))
      ));
      const submit = !isSearchForm && ((Boolean(form) && el.matches('button,input') && (el.type || '').toLowerCase() === 'submit')
        || (el.tagName === 'BUTTON' && !el.hasAttribute('type') && Boolean(form)));
      return { index: ${index}, label, fingerprint, context, sensitive, submit,
        x, y, url: location.href, title: document.title };
    })()`, true);
    if (observation !== collaborationObservation || observation.elements.get(index) !== target.fingerprint
        || comparableUrl(target.url) !== comparableUrl(observation.url)) throw new Error('STALE_PAGE: target changed; observe again');
    if (target.sensitive) throw new Error('SENSITIVE_INPUT');
    // Skydive-style tiered risk: only pause on genuinely high-stakes / irreversible actions
    // (payments, deletions, sending messages, account/security changes, non-search submits).
    // Cross-origin links are safe because checkedBrowserUrl & the network proxy already enforce SSRF boundaries.
    const risky = HIGH_RISK_ACTION_RE.test(target.label + ' ' + target.context) || target.submit;
    const digest = crypto.createHash('sha256').update(JSON.stringify({
      index, fingerprint: target.fingerprint, origin: new URL(target.url).origin,
      observation: observation.id,
    })).digest('hex');
    if (collaborationStopped) throw new Error('STOPPED');
    if (command === 'click' && risky) {
      const pending_action_id = crypto.randomUUID();
      collaborationPending.set(pending_action_id, { digest, index, observation, expires: Date.now() + CONFIRM_TTL_MS });
      return { confirmation_required: true, pending_action_id, index, label: target.label,
        url: target.url, page_version: collaborationPageVersion };
    }
    if (command === 'commit_click') {
      const pending = collaborationPending.get(String(payload.pending_action_id || ''));
      collaborationPending.delete(String(payload.pending_action_id || ''));
      if (!pending || pending.expires < Date.now() || pending.index !== index
          || pending.observation !== observation || pending.digest !== digest || !risky) {
        throw new Error('APPROVAL_INVALID: action changed, expired or already used');
      }
    } else if (risky) {
      throw new Error('CONFIRMATION_REQUIRED');
    }
    // Recheck after all asynchronous DOM queries, immediately before dispatch.
    if (comparableUrl(contents.getURL()) !== comparableUrl(target.url) || observation !== collaborationObservation || collaborationStopped) throw new Error('STALE_PAGE');
    collaborationAiDispatching = true;
    try {
      contents.sendInputEvent({ type: 'mouseMove', x: target.x, y: target.y });
      contents.sendInputEvent({ type: 'mouseDown', x: target.x, y: target.y, button: 'left', clickCount: 1 });
      contents.sendInputEvent({ type: 'mouseUp', x: target.x, y: target.y, button: 'left', clickCount: 1 });
    } finally {
      collaborationAiDispatching = false;
    }
    collaborationObservation = null;
    collaborationPending.clear();
    return { clicked: index, method: 'native_mouse', point: { x: target.x, y: target.y },
      url: target.url, title: target.title, page_version: collaborationPageVersion };
  }
  if (command === 'point' || command === 'commit_point') {
    await requireCurrentPageVersion(payload);
    if (command === 'commit_point' && !payload.pending_action_id) throw new Error('APPROVAL_INVALID');
    const observation = collaborationObservation;
    const x = Number(payload.x);
    const y = Number(payload.y);
    const kind = String(payload.kind || 'click');
    if (!Number.isInteger(x) || !Number.isInteger(y) || !['click', 'double_click', 'move', 'drag', 'scroll'].includes(kind)) {
      throw new Error('Invalid point action');
    }
    const bounds = view.getBounds();
    if (x < 0 || y < 0 || x >= bounds.width || y >= bounds.height) throw new Error('POINT_OUTSIDE_VIEWPORT');
    const details = await contents.executeJavaScript(`(() => {
      function deepHit(root, px, py, depth) {
        if (!root || depth > 5 || typeof root.elementFromPoint !== 'function') return null;
        let el = root.elementFromPoint(px, py);
        if (!el) return null;
        if (el.tagName === 'IFRAME') {
          try {
            const doc = el.contentDocument;
            if (doc) {
              const r = el.getBoundingClientRect();
              return deepHit(doc, px - r.left, py - r.top, depth + 1) || el;
            }
          } catch (_) {}
        }
        if (el.shadowRoot) {
          const inner = deepHit(el.shadowRoot, px, py, depth + 1);
          if (inner && inner !== el) return inner;
        }
        return el;
      }
      const el = deepHit(document, ${x}, ${y}, 0);
      if (!el) throw new Error('Point has no target');
      const tag = el.tagName.toLowerCase();
      const label = String(el.innerText || el.getAttribute('aria-label') || el.title || '').trim().slice(0, 100);
      const formEl = el.closest('form');
      const form = String(formEl?.innerText || '').slice(0, 250);
      const input = el.closest('input,textarea,select,[contenteditable]');
      const isSearchForm = Boolean(formEl && (
        formEl.getAttribute('role') === 'search'
        || ${BENIGN_SEARCH_RE.toString()}.test(label)
        || (formEl.querySelector('input[type="search"], input[name*="search" i], input[name="q"], input[name="wd"]') && !formEl.querySelector('input[type="password"]'))
      ));
      const submit = !isSearchForm && Boolean(formEl) && ((el.matches('button,input') && (el.type || '').toLowerCase() === 'submit') || (el.tagName === 'BUTTON' && !el.hasAttribute('type')));
      return { tag, label, form, type: input?.type || '', url: location.href, submit,
        sensitive: ${isSensitiveInput.toString()}(input?.type || '', [label, form, input?.name, input?.id, input?.autocomplete, input?.getAttribute('aria-label')].join(' ')),
        editable: Boolean(input) };
    })()`, true);
    if (observation !== collaborationObservation || comparableUrl(details.url) !== comparableUrl(contents.getURL())) throw new Error('STALE_PAGE');
    if (details.sensitive) throw new Error('SENSITIVE_INPUT');
    if (kind === 'drag') {
      const x2 = Number(payload.x2), y2 = Number(payload.y2);
      if (!Number.isInteger(x2) || !Number.isInteger(y2) || x2 < 0 || y2 < 0
          || x2 >= bounds.width || y2 >= bounds.height) throw new Error('Invalid drag endpoint');
    }
    const digest = crypto.createHash('sha256').update(JSON.stringify({
      kind, x, y, x2: payload.x2, y2: payload.y2, amount: payload.amount,
      observation: observation.id, details,
    })).digest('hex');
    // Skydive-style tiered risk: visual point clicks on non-sensitive, non-high-risk targets
    // execute directly; only high-stakes targets (payments/deletes/send/submit) pause for confirmation.
    const targetRisky = HIGH_RISK_ACTION_RE.test(details.label + ' ' + details.form) || details.submit;
    const needsConfirmation = ['click', 'double_click', 'drag'].includes(kind) && targetRisky;
    if (command === 'point' && needsConfirmation) {
      const pending_action_id = crypto.randomUUID();
      collaborationPending.set(pending_action_id, { digest, observation, expires: Date.now() + CONFIRM_TTL_MS });
      return { confirmation_required: true, pending_action_id, label: details.label || 'Visual target',
        url: details.url, page_version: collaborationPageVersion };
    }
    if (command === 'commit_point') {
      const pending = collaborationPending.get(String(payload.pending_action_id || ''));
      collaborationPending.delete(String(payload.pending_action_id || ''));
      if (!needsConfirmation || !pending || pending.expires < Date.now()
          || pending.observation !== observation || pending.digest !== digest) throw new Error('APPROVAL_INVALID');
    }
    if (collaborationStopped || observation !== collaborationObservation || comparableUrl(details.url) !== comparableUrl(contents.getURL())) throw new Error('STOPPED_OR_STALE');
    collaborationAiDispatching = true;
    try {
      if (kind === 'scroll') {
        const amount = Number(payload.amount);
        if (!Number.isInteger(amount) || Math.abs(amount) > 2000) throw new Error('Invalid scroll');
        contents.sendInputEvent({ type: 'mouseWheel', x, y, deltaY: -amount, deltaX: 0 });
      } else if (kind === 'move') {
        contents.sendInputEvent({ type: 'mouseMove', x, y });
      } else {
        if (kind === 'drag') {
          const x2 = Number(payload.x2), y2 = Number(payload.y2);
          if (!Number.isInteger(x2) || !Number.isInteger(y2) || x2 < 0 || y2 < 0
              || x2 >= bounds.width || y2 >= bounds.height) throw new Error('Invalid drag endpoint');
          contents.sendInputEvent({ type: 'mouseMove', x, y });
          await new Promise((resolve) => setTimeout(resolve, 40));
          contents.sendInputEvent({ type: 'mouseDown', x, y, button: 'left', clickCount: 1 });
          await new Promise((resolve) => setTimeout(resolve, 40));
          contents.sendInputEvent({ type: 'mouseMove', x: x + Math.sign(x2 - x) || 1, y: y + Math.sign(y2 - y) || 1, button: 'left', buttons: ['left'] });
          await new Promise((resolve) => setTimeout(resolve, 40));
          let releaseX = x, releaseY = y;
          try {
            for (let i = 2; i <= 10; i++) {
              if (collaborationStopped || observation !== collaborationObservation) throw new Error('STOPPED_OR_STALE');
              releaseX = Math.round(x + (x2 - x) * i / 10);
              releaseY = Math.round(y + (y2 - y) * i / 10);
              contents.sendInputEvent({ type: 'mouseMove', x: releaseX, y: releaseY, button: 'left', buttons: ['left'] });
              await new Promise((resolve) => setTimeout(resolve, 30));
              await new Promise((resolve) => setTimeout(resolve, 16));
            }
            if (collaborationStopped || observation !== collaborationObservation) throw new Error('STOPPED_OR_STALE');
          } finally {
            await new Promise((resolve) => setTimeout(resolve, 40));
            contents.sendInputEvent({ type: 'mouseUp', x: releaseX, y: releaseY, button: 'left', clickCount: 1 });
          }
        } else {
          const count = kind === 'double_click' ? 2 : 1;
          contents.sendInputEvent({ type: 'mouseMove', x, y });
          for (let i = 1; i <= count; i++) {
            contents.sendInputEvent({ type: 'mouseDown', x, y, button: 'left', clickCount: i });
            contents.sendInputEvent({ type: 'mouseUp', x, y, button: 'left', clickCount: i });
          }
        }
      }
    } finally {
      collaborationAiDispatching = false;
    }
    collaborationObservation = null;
    collaborationPending.clear();
    return { performed: kind, point: { x, y }, page_version: collaborationPageVersion };
  }
  if (command === 'type') {
    await requireCurrentPageVersion(payload);
    const index = Number(payload.index);
    const input = payload.text;
    if (typeof input !== 'string') throw new Error('Missing input text');
    if (!Number.isInteger(index) || index < 1 || index > COLLAB_MAX_ELEMENTS || input.length > 10000) throw new Error('Invalid type request');
    const observation = collaborationObservation;
    const target = await contents.executeJavaScript(`(() => {
      const entry = window.__crabCollabElements?.get(${index});
      const el = entry?.el?.isConnected ? entry.el : null;
      if (!el) throw new Error('Element not found; observe again');
      const type = String(el.type || '').toLowerCase();
      const label = String(el.placeholder || el.getAttribute('aria-label') || el.name || '');
      if (${isSensitiveInput.toString()}(type, [label, el.id, el.autocomplete, el.closest('form')?.innerText].join(' '))) throw new Error('SENSITIVE_INPUT: AI cannot type into this field');
      if (!el.matches('input,textarea,[contenteditable]:not([contenteditable="false"])')) throw new Error('Not an editable field');
      const text = String(el.innerText || el.placeholder || el.getAttribute('aria-label') || el.title || el.name || '').trim().slice(0, 100);
      const fingerprint = [el.tagName, type, el.id, el.name, text].join('|').slice(0, 240);
      if (fingerprint !== ${JSON.stringify(observation.elements.get(index))}) throw new Error('STALE_PAGE');
      if (el.matches(':disabled') || el.readOnly) throw new Error('Field is disabled or read-only');
      el.focus();
      if (!el.isConnected || el.getRootNode().activeElement !== el) throw new Error('FOCUS_LOST: observe again');
      const doc = el.ownerDocument || document;
      if (el.isContentEditable) {
        const range = doc.createRange();
        range.selectNodeContents(el);
        const selection = (doc.defaultView || window).getSelection();
        selection.removeAllRanges();
        selection.addRange(range);
      } else {
        el.select();
      }
      return { fingerprint, url: location.href };
    })()`, true);
    if (observation !== collaborationObservation || observation.elements.get(index) !== target.fingerprint
        || comparableUrl(target.url) !== comparableUrl(contents.getURL()) || collaborationStopped) throw new Error('STALE_PAGE');
    collaborationAiDispatching = true;
    try {
      if (input) await contents.insertText(input);
      else contents.delete();
    } finally {
      collaborationAiDispatching = false;
      if (collaborationObservation === observation) {
        collaborationObservation = null;
        collaborationPending.clear();
      }
    }
    // Compare inside the renderer; never send the field value back to the agent.
    const verified = await contents.executeJavaScript(`(() => {
      const el = window.__crabCollabElements?.get(${index})?.el;
      if (!el?.isConnected) return false;
      return (el.isContentEditable ? el.innerText : el.value) === ${JSON.stringify(input)};
    })()`, true).catch(() => false);
    if (!verified) return { status: 'failed', verified: false, reason: 'INPUT_UNVERIFIED: observe before retrying' };
    return { typed: index, verified: true, url: target.url, page_version: collaborationPageVersion };
  }
  if (command === 'scroll') {
    await requireCurrentPageVersion(payload);
    const amount = Number(payload.amount);
    if (!Number.isInteger(amount) || Math.abs(amount) > 2000) throw new Error('Invalid scroll');
    if (collaborationStopped) throw new Error('STOPPED');
    const outcome = await contents.executeJavaScript(`(() => { window.scrollBy(0, ${amount}); return { scrollY: window.scrollY, url: location.href }; })()`, true);
    collaborationObservation = null;
    collaborationPending.clear();
    return { ...outcome, page_version: collaborationPageVersion };
  }
  if (command === 'select') {
    await requireCurrentPageVersion(payload);
    const index = Number(payload.index);
    const value = String(payload.value || '');
    if (!Number.isInteger(index) || index < 1 || index > COLLAB_MAX_ELEMENTS || value.length > 1000) throw new Error('Invalid select request');
    const observation = collaborationObservation;
    const target = await contents.executeJavaScript(`(() => { const entry = window.__crabCollabElements?.get(${index}); const el = entry?.el?.isConnected ? entry.el : document.querySelector('[data-crab-collab="${index}"]'); if (!el || el.tagName !== 'SELECT') throw new Error('Element not found or not select'); const label = String(el.innerText || el.placeholder || el.getAttribute('aria-label') || el.title || el.name || '').trim().slice(0, 100); const fingerprint = [el.tagName, String(el.type || '').toLowerCase(), el.id, el.name, label].join('|').slice(0, 240); const option = Array.from(el.options).find((item) => item.value === ${JSON.stringify(value)} || item.text === ${JSON.stringify(value)}); if (!option) throw new Error('Option not found'); return { fingerprint, sensitive: ${isSensitiveInput.toString()}('', [el.getAttribute('aria-label'), el.name, el.id, el.autocomplete, option.text, el.closest('form')?.innerText].join(' ')), url: location.href }; })()`, true);
    if (target.sensitive) throw new Error('SENSITIVE_INPUT');
    if (observation !== collaborationObservation || observation.elements.get(index) !== target.fingerprint
        || comparableUrl(target.url) !== comparableUrl(contents.getURL()) || collaborationStopped) throw new Error('STALE_PAGE');
    const outcome = await contents.executeJavaScript(`(() => { const entry = window.__crabCollabElements?.get(${index}); const el = entry?.el?.isConnected ? entry.el : document.querySelector('[data-crab-collab="${index}"]'); if (!el || !el.isConnected) throw new Error('STALE_PAGE'); const option = Array.from(el.options).find((item) => item.value === ${JSON.stringify(value)} || item.text === ${JSON.stringify(value)}); if (!option) throw new Error('STALE_PAGE'); el.value = option.value; el.dispatchEvent(new Event('input', { bubbles: true })); el.dispatchEvent(new Event('change', { bubbles: true })); return { selected: ${index}, url: location.href }; })()`, true);
    collaborationObservation = null;
    collaborationPending.clear();
    return { ...outcome, page_version: collaborationPageVersion };
  }
  if (command === 'hold_game_keys' || command === 'game_plan') {
    const steps = command === 'game_plan' ? validateGamePlan(payload).steps : [{ type: 'hold_keys', ...payload }];
    if (command === 'hold_game_keys') validateGameKeys(payload);
    await requireCurrentPageVersion(payload);
    const observation = collaborationObservation;
    const epoch = collaborationStopEpoch;
    const monitorKey = `__crabGameFocus_${crypto.randomBytes(16).toString('hex')}`;
    const monitorName = JSON.stringify(monitorKey);
    let controller;
    let pollTimer;
    let watchdog;
    let planTimer;
    let monitoring = true;
    try {
      const target = await contents.executeJavaScript(`(() => {
        const el = document.activeElement;
        const safe = Boolean(el && (el === document.body || el.tagName === 'CANVAS')
          && !el.isContentEditable && !el.closest('form, [contenteditable], [role="textbox"]'));
        if (safe && document.hasFocus()) {
          const state = { el, lost: false };
          state.onFocus = () => {
            if (!document.hasFocus() || document.activeElement !== state.el || !state.el.isConnected) state.lost = true;
          };
          state.onBlur = () => { state.lost = true; };
          document.addEventListener('focusin', state.onFocus, true);
          document.addEventListener('focusout', state.onBlur, true);
          window.addEventListener('blur', state.onBlur, true);
          window[${monitorName}] = state;
        }
        return { url: location.href, focused: document.hasFocus(), safe };
      })()`, true);
      await requireCurrentPageVersion(payload);
      if (observation !== collaborationObservation || target.url !== contents.getURL()
          || !target.focused || !target.safe || !contents.isFocused()) throw new Error('UNSAFE_GAME_TARGET');
      if (collaborationStopped || epoch !== collaborationStopEpoch) throw new Error('STOPPED');
      // Verify the exact original element after the asynchronous setup, before dispatch.
      const focused = await contents.executeJavaScript(`(() => {
        const state = window[${monitorName}];
        return Boolean(state && !state.lost && state.el.isConnected && document.hasFocus()
          && document.activeElement === state.el);
      })()`, true);
      await requireCurrentPageVersion(payload);
      if (!focused || observation !== collaborationObservation || contents.isDestroyed()
          || contents.getURL() !== target.url || !contents.isFocused()) throw new Error('UNSAFE_GAME_TARGET');
      if (collaborationStopped || epoch !== collaborationStopEpoch) throw new Error('STOPPED');
      invalidateCollaborationObservation('game-keys-dispatch');
      controller = new AbortController();
      collaborationGameHold = controller;
      const planDeadline = performance.now() + 2000;
      if (command === 'game_plan') planTimer = setTimeout(() => controller.abort(), 2000);
      if (collaborationGameAction) collaborationGameAction.controller = controller;
      if (collaborationGameCancellations.has(`${collaborationTaskId}:${payload.action_id}`)) controller.abort();
      const check = () => {
        if (controller.signal.aborted || collaborationStopped || epoch !== collaborationStopEpoch ||
            collaborationView !== view || contents.isDestroyed() || !contents.isFocused() ||
            contents.getURL() !== target.url || (command === 'game_plan' && performance.now() >= planDeadline)) throw new Error('GAME_KEYS_CANCELLED');
      };
      // Never await a renderer check while keys are down: a stalled renderer must not delay key-up.
      const pollFocus = () => {
        if (!monitoring || controller.signal.aborted) return;
        watchdog = setTimeout(() => controller.abort(), 100);
        let request;
        try {
          request = contents.executeJavaScript(`(() => {
            const state = window[${monitorName}];
            return Boolean(state && !state.lost && state.el.isConnected && document.hasFocus()
              && document.activeElement === state.el);
          })()`, true);
        } catch (_) {
          clearTimeout(watchdog);
          controller.abort();
          return;
        }
        Promise.resolve(request).then(ok => {
          clearTimeout(watchdog);
          if (!monitoring) return;
          if (!ok) controller.abort();
          else pollTimer = setTimeout(pollFocus, 20);
        }, () => {
          clearTimeout(watchdog);
          if (monitoring) controller.abort();
        });
      };
      pollFocus();
      const results = [];
      const send = (type, keyCode) => {
        collaborationGameDispatching = true;
        try { contents.sendInputEvent({ type, keyCode }); }
        finally { collaborationGameDispatching = false; }
      };
      for (const step of steps) {
        check();
        // Bound renderer verification; no key is down while awaiting it.
        let timeout;
        try {
          const focused = await Promise.race([
            contents.executeJavaScript(`(() => {
              const state = window[${monitorName}];
              return Boolean(state && !state.lost && state.el.isConnected && document.hasFocus()
                && document.activeElement === state.el);
            })()`, true),
            new Promise((_, reject) => { timeout = setTimeout(() => reject(new Error('GAME_FOCUS_TIMEOUT')), 100); }),
          ]);
          check();
          if (!focused) throw new Error('UNSAFE_GAME_TARGET');
        } finally { clearTimeout(timeout); }
        if (command === 'game_plan' && performance.now() + step.duration_ms > planDeadline) throw new Error('GAME_PLAN_TIMEOUT');
        if (step.type === 'wait') {
          await waitGameStep(step.duration_ms, controller.signal);
          check();
          results.push({ type: 'wait', duration_ms: step.duration_ms });
        } else {
          const result = await holdGameKeys({ keys: step.keys, duration: step.duration_ms, signal: controller.signal, check, send });
          results.push({ type: 'hold_keys', ...result });
        }
      }
      return { ...(command === 'hold_game_keys' ? results[0] : { steps: results }), url: target.url, page_version: collaborationPageVersion };
    } finally {
      monitoring = false;
      clearTimeout(pollTimer);
      clearTimeout(watchdog);
      clearTimeout(planTimer);
      if (collaborationGameHold === controller) collaborationGameHold = null;
      // Cleanup is best-effort and must not delay release or the bridge response.
      if (!contents.isDestroyed()) {
        try {
          Promise.resolve(contents.executeJavaScript(`(() => {
            const state = window[${monitorName}];
            if (!state) return;
            document.removeEventListener('focusin', state.onFocus, true);
            document.removeEventListener('focusout', state.onBlur, true);
            window.removeEventListener('blur', state.onBlur, true);
            delete window[${monitorName}];
          })()`, true)).catch(() => {});
        } catch (_) { /* The renderer may already be gone. */ }
      }
    }
  }
  if (command === 'press_key') {
    await requireCurrentPageVersion(payload);
    const key = String(payload.key || '');
    if (!/^(Enter|Escape|Tab|Backspace|Space|PageUp|PageDown|Home|End|ArrowUp|ArrowDown|ArrowLeft|ArrowRight)$/.test(key)) throw new Error('Unsupported key');
    if (key === 'Enter') {
      const target = await contents.executeJavaScript(`(() => {
        const el = document.activeElement;
        return { tag: el?.tagName, type: el?.type || '', editable: Boolean(el?.isContentEditable),
          label: String(el?.outerHTML || '').slice(0, 300),
          form: String(el?.closest('form')?.innerText || '').slice(0, 250) };
      })()`, true);
      const editableTarget = target.tag === 'INPUT' || target.tag === 'TEXTAREA' || target.editable;
      if (!editableTarget || isSensitiveInput(target.type, target.label)
          || HIGH_RISK_ACTION_RE.test(target.form)) {
        throw new Error('CONFIRMATION_REQUIRED: use a reviewed element click instead');
      }
    }
    if (collaborationStopped) throw new Error('STOPPED');
    collaborationAiDispatching = true;
    try {
      contents.sendInputEvent({ type: 'keyDown', keyCode: key });
      contents.sendInputEvent({ type: 'keyUp', keyCode: key });
    } finally {
      collaborationAiDispatching = false;
    }
    collaborationObservation = null;
    collaborationPending.clear();
    return { pressed: key, url: contents.getURL(), page_version: collaborationPageVersion };
  }
  if (command === 'wait_for') {
    const timeout = Math.max(100, Math.min(30_000, Number(payload.timeout_ms) || 10_000));
    const text = String(payload.text || '').slice(0, 500);
    const urlIncludes = String(payload.url_includes || '').slice(0, 500);
    const started = Date.now();
    while (Date.now() - started < timeout) {
      if (collaborationStopped) throw new Error('STOPPED');
      const matched = await contents.executeJavaScript(`(() => ({ text: ${JSON.stringify(text)} ? document.body?.innerText?.includes(${JSON.stringify(text)}) : false, url: ${JSON.stringify(urlIncludes)} ? location.href.includes(${JSON.stringify(urlIncludes)}) : false, loading: document.readyState !== 'complete' }))()`, true);
      if ((!text || matched.text) && (!urlIncludes || matched.url) && !matched.loading) return { matched: true, page_version: collaborationPageVersion, url: contents.getURL(), title: contents.getTitle() };
      await new Promise((resolve) => setTimeout(resolve, 200));
    }
    throw new Error('WAIT_TIMEOUT: requested page condition was not met');
  }
  throw new Error('Unsupported collaboration browser command');
}

async function startCollaborationBridge() {
  if (collaborationBridge && collaborationBridgePort) return collaborationBridgePort;
  collaborationBridge = http.createServer(async (req, res) => {
    if (req.method !== 'POST' || req.headers.authorization !== `Bearer ${collaborationBridgeToken}`) {
      collaborationBridgeJson(res, 401, { detail: 'Unauthorized' });
      return;
    }
    let raw = '';
    req.on('data', (chunk) => { raw += chunk; if (raw.length > 100_000) req.destroy(); });
    req.on('end', async () => {
      try {
        const body = JSON.parse(raw || '{}');
        if (body.protocol_version !== 1 || body.runtime_id !== 'browser:collaboration'
            || typeof body.task_id !== 'string' || !/^[0-9a-f-]{36}$/i.test(body.task_id)
            || typeof body.trace_id !== 'string' || !/^[0-9a-f-]{36}$/i.test(body.trace_id)) {
          throw new Error('Invalid computer protocol or runtime binding');
        }
        const command = String(body.command || '');
        const commands = new Set(['status', 'stop', 'resume', 'release', 'authorize_local_preview', 'navigate', 'observe', 'computer_observe', 'screenshot',
          'click', 'commit_click', 'point', 'commit_point', 'type', 'scroll', 'select', 'press_key', 'hold_game_keys', 'game_plan', 'cancel_game_plan', 'wait_for',
          'macos_permissions', 'macos_windows', 'macos_allow_app', 'macos_nav_commit', 'macos_nav_cancel',
          'macos_observe', 'macos_observe_visual', 'macos_capture', 'macos_press_element', 'macos_set_value', 'macos_click', 'macos_double_click', 'macos_right_click',
          'macos_move', 'macos_drag', 'macos_type', 'macos_key', 'macos_scroll', 'macos_act', 'macos_hold_game_keys', 'macos_game_plan', 'macos_cancel_game_keys',
          'macos_activate', 'macos_overlay_border', 'macos_overlay_ripple', 'macos_overlay_annotate', 'macos_overlay_clear',
          'macos_takeover_arm', 'macos_takeover_disarm', 'macos_takeover_status', 'macos_takeover_reset',
          'macos_curtain_enter', 'macos_curtain_exit', 'macos_curtain_status']);
        if (!commands.has(command) || !body.payload || typeof body.payload !== 'object' || Array.isArray(body.payload)) {
          throw new Error('Invalid bridge command or payload');
        }
        if (command === 'macos_allow_app') {
          // Persists a user-approved bundle to the allowlist. The user consent happens in
          // the Python layer (confirm_callback card); the model can never reach this
          // command without that approval.
          const bundleId = String(body.payload?.bundleId || '').trim();
          if (!/^[A-Za-z0-9.-]+$/.test(bundleId)) {
            collaborationBridgeJson(res, 400, { detail: 'invalid bundle id' });
            return;
          }
          const config = macosComputerConfig();
          if (!config.allowlist.includes(bundleId)) config.allowlist.push(bundleId);
          fs.mkdirSync(path.dirname(MACOS_CONFIG_PATH), { recursive: true });
          fs.writeFileSync(MACOS_CONFIG_PATH, JSON.stringify(config, null, 2), { mode: 0o600 });
          const result = await runMacosHelper({ command: 'permissions' });
          collaborationBridgeJson(res, 200, { result: { ok: true, allowlist: config.allowlist, permissions: result.ok ? result.permissions : null } });
          return;
        }
        if (command === 'macos_curtain_status') {
          const result = await getPrivacyCurtainStatus();
          collaborationBridgeJson(res, 200, { result });
          return;
        }
        if (command === 'macos_curtain_enter') {
          const ttlSeconds = Number(body.payload?.ttlSeconds || body.payload?.ttl_seconds || 7200);
          const subtitle = typeof body.payload?.subtitle === 'string' ? body.payload.subtitle : '';
          const delayMs = Number(body.payload?.delayMs || body.payload?.delay_ms || 0);
          const result = await enterPrivacyCurtain({ ttlSeconds, subtitle, delayMs });
          collaborationBridgeJson(res, 200, { result });
          return;
        }
        if (command === 'macos_curtain_exit') {
          const lockScreen = body.payload?.lockScreen !== false && body.payload?.lock_screen !== false;
          const result = await exitPrivacyCurtain({ lockScreen });
          collaborationBridgeJson(res, 200, { result });
          return;
        }
        if (command === 'macos_permissions' || command === 'macos_windows') {
          // Read-only macOS surface queries; exempt from task binding and stop state.
          const result = await runMacosHelper({ command: command === 'macos_permissions' ? 'permissions' : 'windows' });
          collaborationBridgeJson(res, 200, { result });
          return;
        }
        if (command === 'macos_nav_cancel') {
          cancelNavigation(body.task_id);
          collaborationBridgeJson(res, 200, { result: { ok: true } });
          return;
        }
        if (command === 'release') cancelMacosGameHold(body.task_id);
        if (command === 'macos_cancel_game_keys') {
          const actionId = body.payload.action_id;
          if (typeof actionId !== 'string' || !/^[0-9a-f-]{36}$/i.test(actionId)) throw new Error('INVALID_ACTION_ID');
          for (const [id, timestamp] of macosGameCancellations) if (Date.now() - timestamp > ACTION_ID_TTL_MS) macosGameCancellations.delete(id);
          if (macosGameCancellations.size >= 4096) throw new Error('CANCELLATION_CAPACITY');
          macosGameCancellations.set(`${body.task_id}:${actionId}`, Date.now());
          if (macosGameHold?.actionId === actionId) cancelMacosGameHold(body.task_id);
          collaborationBridgeJson(res, 200, { result: { cancellation_requested: true } });
          return;
        }
        if (command === 'macos_hold_game_keys' || command === 'macos_game_plan') {
          if (collaborationStopped) throw new Error('STOPPED');
          if (macosGameHold || macosInputBusy) throw new Error('GAME_HOLD_BUSY');
          if (command === 'macos_game_plan') validateGamePlan(body.payload);
          else validateGameKeys(body.payload);
          const { action_id: actionId, windowId, pid } = body.payload;
          if (!Number.isSafeInteger(windowId) || windowId <= 0 || !Number.isSafeInteger(pid) || pid <= 0 ||
              typeof actionId !== 'string' || !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(actionId)) throw new Error('INVALID_GAME_HOLD');
          for (const [id, timestamp] of macosGameActionIds) if (Date.now() - timestamp > ACTION_ID_TTL_MS) macosGameActionIds.delete(id);
          if (macosGameCancellations.has(`${body.task_id}:${actionId}`)) throw new Error('GAME_KEYS_CANCELLED');
          if (macosGameActionIds.has(actionId)) throw new Error('DUPLICATE_ACTION');
          if (macosGameActionIds.size >= 4096) throw new Error('ACTION_ID_CAPACITY');
          macosGameActionIds.set(actionId, Date.now());
          const hold = { taskId: body.task_id, actionId, child: null };
          macosGameHold = hold;
          try {
            const result = await runMacosHelper({ command: command === 'macos_game_plan' ? 'game_plan' : 'hold_game_keys', ...body.payload }, child => { hold.child = child; });
            collaborationBridgeJson(res, 200, { result });
          } finally { if (macosGameHold === hold) macosGameHold = null; }
          return;
        }
        if (command.startsWith('macos_')) {
          if (macosGameHold && !['macos_observe', 'macos_observe_visual', 'macos_capture'].includes(command)) throw new Error('GAME_HOLD_BUSY');
          // M1 macOS surface commands: the helper enforces its own gates (opt-in via
          // macos-computer-config.json inputEnabled + allowlist + frontmost + secure
          // input/lock). Browser pause state must NOT gate macOS actions — they have
          // their own toggle in Settings → macOS 控制.
          if (!body.payload || typeof body.payload !== 'object') {
            collaborationBridgeJson(res, 400, { detail: 'payload required' });
            return;
          }
          const silentMacCommands = new Set(['macos_overlay_clear', 'macos_takeover_disarm', 'macos_takeover_status', 'macos_takeover_reset']);
          if (!silentMacCommands.has(command)) {
            const info = describeComputerCommand(command, body.payload);
            sendComputerControlState({ active: true, surface: info.surface, action: command, label: info.label, ts: Date.now() });
          } else if (command === 'macos_overlay_clear') {
            sendComputerControlState({ active: false, surface: 'macos', action: '', label: '' });
          }
          const nav = body.payload.previewQuery || body.payload.navQuery;
          const clip = body.payload.navClip;
          const page = nav?.kind === 'page_number' && /^[1-9][0-9]{0,5}$/.test(nav.text) ? nav.text : null;
          if (nav) voiceHud?.navigation(clip, page ? `定位第 ${page} 页` : `定位「${String(nav.text || '').slice(0, 12)}」`);
          if (command === 'macos_nav_commit' && (!voiceHud?.live(clip) || !body.payload.navQuery)) {
            throw new Error('STALE_OBSERVATION: voice task inactive');
          }
          const macosCommand = command.replace(/^macos_/, '');
          let pointer = false;
          if (voiceHud?.visible() && ['click','double_click','right_click','drag','move','scroll','act','nav_commit'].includes(macosCommand)) {
            if (macosCommand === 'nav_commit') {
              const pt = body.payload.navPoint;
              const frame = body.payload.expectedFrame;
              pointer = (pt && frame)
                ? voiceHud.overlaps('click', { x: pt.x, y: pt.y, coordSpace: 'window' }, frame)
                : true;
            } else {
              const info = await runMacosHelper({ command: 'windows' });
              const frame = info.windows?.find(w => w.windowId === body.payload.windowId)?.bounds;
              pointer = voiceHud.overlaps(macosCommand, body.payload, frame);
            }
          }
          // Recheck after any awaited window lookup. Never queue stale clicks behind another run.
          const mutating = !silentMacCommands.has(command) &&
            !['windows','observe','observe_visual','capture','annotate'].includes(macosCommand);
          if (mutating && (macosInputBusy || macosGameHold)) throw new Error('DESKTOP_BUSY: 请重新观察后再操作');
          if (mutating) macosInputBusy = true;
          let result;
          try {
            if (pointer) voiceHud?.pointer(true);
            const request = { ...body.payload, command: macosCommand };
            delete request.navPoint;
            if (nav || request.targetPreview) request.navOwner = body.task_id;
            result = await runMacosHelper(request);
            if (nav) {
              const status = result.verification === 'verified'
                ? (page ? `已确认第 ${page} 页` : '已确认目标')
                : result.blocked === 'high_risk'
                  ? '高风险操作已拦截'
                  : result.attempts
                    ? (result.verification === 'unchanged'
                      ? '画面未变化，请复核'
                      : result.source === 'ocr' && result.evidence?.visual_changed
                        ? '已点击目标，等待确认'
                        : '结果未确认，请复核')
                    : result.canCommit ? '复核目标' : '未点击，请重新观察';
              voiceHud?.navigation(clip, status);
            }
          }
          finally {
            if (mutating) macosInputBusy = false;
            if (pointer) voiceHud?.pointer(false);
          }
          collaborationBridgeJson(res, 200, { result });
          return;
        }
        if (command === 'cancel_game_plan') {
          const actionId = body.payload.action_id;
          if (typeof actionId !== 'string' || !/^[0-9a-f-]{36}$/i.test(actionId)) throw new Error('INVALID_ACTION_ID');
          for (const [id, timestamp] of collaborationGameCancellations) if (Date.now() - timestamp > ACTION_ID_TTL_MS) collaborationGameCancellations.delete(id);
          if (collaborationGameCancellations.size >= 4096) throw new Error('CANCELLATION_CAPACITY');
          collaborationGameCancellations.set(`${body.task_id}:${actionId}`, Date.now());
          if (collaborationGameAction?.taskId === body.task_id && collaborationGameAction.actionId === actionId) collaborationGameAction.controller?.abort();
          collaborationBridgeJson(res, 200, { result: { cancellation_requested: true } });
          return;
        }
        const queuedAtEpoch = collaborationStopEpoch;
        const execute = () => {
          if (collaborationTaskId && collaborationTaskId !== body.task_id && !['stop', 'resume', 'status'].includes(command)) {
            throw new Error('TASK_MISMATCH: stop and resume before switching browser tasks');
          }
          if (queuedAtEpoch !== collaborationStopEpoch && !['status', 'stop', 'resume'].includes(command)) {
            throw new Error('STOPPED: action queued before stop');
          }
          if (!collaborationTaskId && !collaborationStopped && !['stop', 'resume', 'status', 'release'].includes(command)) collaborationTaskId = body.task_id;
          const actionId = body.payload.action_id;
          const mutating = new Set(['navigate', 'click', 'commit_click', 'point', 'commit_point', 'type', 'scroll', 'select', 'press_key', 'hold_game_keys', 'game_plan']);
          if (mutating.has(command)) {
            if (typeof actionId !== 'string' || !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(actionId)) {
              throw new Error('Invalid action_id');
            }
            for (const [id, timestamp] of collaborationActionIds) {
              if (Date.now() - timestamp > ACTION_ID_TTL_MS) collaborationActionIds.delete(id);
            }
            if (collaborationActionIds.has(actionId)) throw new Error('DUPLICATE_ACTION: do not retry; re-observe and reconcile');
            // Reserve before dispatch: a lost response must not cause a second injection.
            collaborationActionIds.set(actionId, Date.now());
            if (collaborationActionIds.size > 4096) collaborationActionIds.delete(collaborationActionIds.keys().next().value);
          }
          if (command === 'game_plan') {
            validateGamePlan(body.payload);
            if (collaborationGameCancellations.has(`${body.task_id}:${actionId}`)) throw new Error('GAME_KEYS_CANCELLED');
            if (collaborationGameAction) throw new Error('GAME_PLAN_BUSY');
            const action = { taskId: body.task_id, actionId, controller: null };
            collaborationGameAction = action;
            return handleCollaborationBridge(command, body.payload).finally(() => {
              if (collaborationGameAction === action) collaborationGameAction = null;
            });
          }
          if (!['status', 'stop', 'resume', 'release', 'cancel_game_plan', 'authorize_local_preview'].includes(command)) {
            const info = describeComputerCommand(command, body.payload);
            sendComputerControlState({ active: true, surface: info.surface, action: command, label: info.label, ts: Date.now() });
          }
          return handleCollaborationBridge(command, body.payload);
        };
        const result = ['status', 'stop'].includes(command) ? await execute() : await (collaborationActionQueue = collaborationActionQueue.then(execute, execute));
        collaborationBridgeJson(res, 200, { result });
      } catch (error) {
        collaborationBridgeJson(res, 400, { detail: error.message || 'Bridge request failed' });
      }
    });
  });
  await new Promise((resolve, reject) => {
    collaborationBridge.once('error', reject);
    collaborationBridge.listen(0, '127.0.0.1', () => {
      collaborationBridge.off('error', reject);
      resolve();
    });
  });
  const address = collaborationBridge.address();
  if (!address || typeof address === 'string') {
    throw new Error('Collaboration browser bridge failed to bind a local port');
  }
  collaborationBridgePort = address.port;
  log(`Collaboration browser bridge listening on 127.0.0.1:${collaborationBridgePort}`);
  if (DIAG) log(`DIAG bridge token: ${collaborationBridgeToken}`);
  return collaborationBridgePort;
}

// ── macOS computer-use helper (M0/M1) ──
// One-shot invocations of the Swift helper; no interactive stdio. Read-only
// commands (permissions/windows) are always available. Input commands (observe/
// capture/click/type/key/scroll against user apps) require an explicit opt-in
// config file plus an app allowlist, per docs/computer-use-macos-m0-decisions.md.
// electron-builder packs the helper into app.asar; executables must run from the
// unpacked directory, so resolve through app.asar.unpacked when packaged.
const MACOS_HELPER_PACKED_PATH = __dirname.includes('app.asar')
  ? path.join(__dirname.replace('app.asar', 'app.asar.unpacked'), 'helper', 'macos-helper')
  : path.join(__dirname, 'helper', 'macos-helper');
// TCC (macOS 26) attributes binaries inside an .app bundle to the app's own (adhoc)
// signature, which loses grants on every rebuild. Binaries outside the bundle are
// attributed to their own code-signing identity, so the helper runs from a stable
// per-user location; the cert-signed copy there keeps TCC grants across repacks.
const MACOS_HELPER_PATH = path.join(os.homedir(), '.crabagent', 'bin', 'macos-helper');

function macosHelperAvailable() {
  try {
    // Refresh the stable copy whenever the bundled helper is newer (app updates).
    if (fs.existsSync(MACOS_HELPER_PACKED_PATH)) {
      const bundled = fs.statSync(MACOS_HELPER_PACKED_PATH);
      let runtime = null;
      try { runtime = fs.statSync(MACOS_HELPER_PATH); } catch {}
      fs.mkdirSync(path.dirname(MACOS_HELPER_PATH), { recursive: true });
      if (!runtime || runtime.mtimeMs < bundled.mtimeMs || runtime.size !== bundled.size) {
        stopMacosHelperDaemon();
        fs.copyFileSync(MACOS_HELPER_PACKED_PATH, MACOS_HELPER_PATH);
        fs.chmodSync(MACOS_HELPER_PATH, 0o755);
      }
      return fs.accessSync(MACOS_HELPER_PATH, fs.constants.X_OK) === undefined;
    }
    fs.accessSync(MACOS_HELPER_PATH, fs.constants.X_OK);
    return true;
  } catch { return false; }
}
const MACOS_CONFIG_PATH = path.join(app.getPath('userData'), 'macos-computer-config.json');
let macosHelperSecret = null;
let macosHelperDaemon = null; // { child, inputEnabled, secret, buf, pending: Map<string, { resolve, timer }>, ready: Promise }
let macosInputBusy = false;
let macosGameHold = null;
const macosGameActionIds = new Map();
const macosGameCancellations = new Map();
let curtainTrayItem = null;
const curtainState = {
  active: false,
  pendingDelayTimer: null,
  blockerId: null,
  ttlTimer: null,
  startedAt: 0,
  expiresAt: 0,
  trippedReason: '',
};

function lockMacScreenHostFallback() {
  if (!isMac) return;
  try {
    const child = spawn('/usr/bin/python3', [
      '-c',
      'import ctypes; ctypes.CDLL("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login").SACLockScreenImmediate()',
    ], { stdio: 'ignore', detached: true });
    child.on('error', () => {
      try { spawn('/usr/bin/pmset', ['displaysleepnow'], { stdio: 'ignore', detached: true }).unref(); } catch {}
    });
    child.unref();
  } catch {
    try { spawn('/usr/bin/pmset', ['displaysleepnow'], { stdio: 'ignore', detached: true }).unref(); } catch {}
  }
}

function clearCurtainHostTimers() {
  if (curtainState.pendingDelayTimer) {
    clearTimeout(curtainState.pendingDelayTimer);
    curtainState.pendingDelayTimer = null;
  }
  if (curtainState.ttlTimer) {
    clearTimeout(curtainState.ttlTimer);
    curtainState.ttlTimer = null;
  }
  if (curtainState.blockerId !== null) {
    try {
      const { powerSaveBlocker } = require('electron');
      if (powerSaveBlocker && powerSaveBlocker.isStarted(curtainState.blockerId)) {
        powerSaveBlocker.stop(curtainState.blockerId);
      }
    } catch {}
    curtainState.blockerId = null;
  }
}

function broadcastCurtainState() {
  if (curtainTrayItem) {
    curtainTrayItem.checked = curtainState.active;
    curtainTrayItem.label = curtainState.active
      ? '退出隐私挂机并锁屏'
      : '开启隐私挂机模式（碰触即锁屏）';
  }
  const snapshot = {
    active: curtainState.active,
    startedAt: curtainState.startedAt || null,
    expiresAt: curtainState.expiresAt || null,
    remainingSeconds: curtainState.active && curtainState.expiresAt
      ? Math.max(0, Math.floor((curtainState.expiresAt - Date.now()) / 1000))
      : 0,
    trippedReason: curtainState.trippedReason || '',
  };
  if (win && !win.isDestroyed()) {
    try { win.webContents.send('macos-curtain-state', snapshot); } catch {}
  }
  return snapshot;
}

async function getPrivacyCurtainStatus() {
  if (!isMac || !macosHelperAvailable()) {
    return { ok: true, supported: false, curtain: broadcastCurtainState() };
  }
  if (macosHelperDaemon && macosHelperDaemon.child.exitCode === null) {
    const res = await runMacosHelper({ command: 'curtain_status' });
    if (res?.ok && res.curtain) {
      curtainState.active = Boolean(res.curtain.active);
      if (res.curtain.startedAt) curtainState.startedAt = res.curtain.startedAt;
      if (res.curtain.expiresAt) curtainState.expiresAt = res.curtain.expiresAt;
      if (typeof res.curtain.trippedReason === 'string') curtainState.trippedReason = res.curtain.trippedReason;
      if (!curtainState.active) clearCurtainHostTimers();
      return { ok: true, supported: true, curtain: { ...res.curtain, ...broadcastCurtainState() } };
    }
  }
  return { ok: true, supported: true, curtain: broadcastCurtainState() };
}

async function enterPrivacyCurtain({ ttlSeconds = 7200, subtitle = '', delayMs = 0 } = {}) {
  if (!isMac) return { ok: false, error: 'Privacy Curtain is only supported on macOS' };
  if (!macosHelperAvailable()) return { ok: false, error: 'macOS helper binary not available' };
  const clampedTtl = Math.max(60, Math.min(8 * 3600, Math.round(Number(ttlSeconds) || 7200)));
  const clampedDelay = Math.max(0, Math.min(10000, Math.round(Number(delayMs) || 0)));
  if (clampedDelay > 0) {
    await new Promise((resolve) => {
      curtainState.pendingDelayTimer = setTimeout(() => {
        curtainState.pendingDelayTimer = null;
        resolve();
      }, clampedDelay);
    });
  }
  clearCurtainHostTimers();
  try {
    const { powerSaveBlocker } = require('electron');
    if (powerSaveBlocker) {
      curtainState.blockerId = powerSaveBlocker.start('prevent-display-sleep');
    }
  } catch (e) {
    log(`Privacy Curtain powerSaveBlocker failed: ${e.message}`);
  }
  const res = await runMacosHelper({ command: 'curtain_enter', ttlSeconds: clampedTtl, subtitle });
  if (!res?.ok) {
    clearCurtainHostTimers();
    curtainState.active = false;
    broadcastCurtainState();
    return res || { ok: false, error: 'curtain_enter failed' };
  }
  curtainState.active = true;
  curtainState.startedAt = res.curtain?.startedAt || Date.now();
  curtainState.expiresAt = res.curtain?.expiresAt || (Date.now() + clampedTtl * 1000);
  curtainState.trippedReason = '';
  // Host-side backup TTL timer (5s after helper TTL) in case helper timer stalls.
  curtainState.ttlTimer = setTimeout(() => {
    if (curtainState.active) {
      log('Privacy Curtain host TTL reached; forcing lock screen exit');
      void exitPrivacyCurtain({ lockScreen: true });
    }
  }, (clampedTtl + 5) * 1000);
  if (curtainState.ttlTimer.unref) curtainState.ttlTimer.unref();
  log(`Privacy Curtain entered (ttl=${clampedTtl}s)`);
  return { ok: true, curtain: broadcastCurtainState() };
}

async function exitPrivacyCurtain({ lockScreen = true } = {}) {
  const wasActive = curtainState.active;
  curtainState.active = false;
  curtainState.trippedReason = lockScreen ? 'manual_lock' : 'manual_exit';
  clearCurtainHostTimers();
  if (lockScreen) {
    cancelNavigation();
    cancelMacosGameHold();
    collaborationStopped = true;
    collaborationStopEpoch += 1;
  }
  let res = null;
  if (isMac && macosHelperDaemon && macosHelperDaemon.child.exitCode === null) {
    res = await runMacosHelper({ command: 'curtain_exit', lockScreen: Boolean(lockScreen) });
  } else if (lockScreen && isMac) {
    lockMacScreenHostFallback();
  }
  const snapshot = broadcastCurtainState();
  log(`Privacy Curtain exited (wasActive=${wasActive}, lockScreen=${Boolean(lockScreen)})`);
  return { ok: true, wasActive, locked: Boolean(lockScreen), helperResult: res, curtain: snapshot };
}
function cancelMacosGameHold(taskId = null) {
  if (macosGameHold && (!taskId || macosGameHold.taskId === taskId)) {
    macosGameHold.child?.stdin.end();
  }
}

function stopMacosHelperDaemon() {
  const daemon = macosHelperDaemon;
  macosHelperDaemon = null;
  if (!daemon) return;
  for (const [, entry] of daemon.pending) {
    clearTimeout(entry.timer);
    entry.resolve({ ok: false, error: 'helper daemon stopped' });
  }
  daemon.pending.clear();
  try { daemon.child.stdin.end(); } catch {}
  try { daemon.child.kill(); } catch {}
}

function handleMacosDaemonEvent(eventObj) {
  if (eventObj.event === 'curtain_tripped') {
    const reason = eventObj.reason || 'physical_input';
    log(`Privacy Curtain tripped by helper: ${reason}`);
    curtainState.active = false;
    curtainState.trippedReason = reason;
    clearCurtainHostTimers();
    cancelNavigation();
    cancelMacosGameHold();
    collaborationStopped = true;
    collaborationStopEpoch += 1;
    invalidateCollaborationObservation('curtain-tripped');
    sendCollaborationBrowserState();
    sendComputerControlState({ active: false, surface: 'macos', action: '', label: '' });
    broadcastCurtainState();
    if (win && !win.isDestroyed()) {
      win.webContents.send('macos-user-takeover', {
        reason: `curtain_${reason}`,
        ts: eventObj.ts || Date.now(),
      });
    }
    return;
  }
  if (eventObj.event === 'user_takeover') {
    cancelNavigation();
    log(`macOS helper reported user takeover: ${eventObj.reason || 'unknown'}`);
    cancelMacosGameHold();
    collaborationStopped = true;
    collaborationStopEpoch += 1;
    invalidateCollaborationObservation('user-takeover');
    sendCollaborationBrowserState();
    sendComputerControlState({ active: false, surface: 'macos', action: '', label: '' });
    if (win && !win.isDestroyed()) {
      win.webContents.send('macos-user-takeover', {
        reason: eventObj.reason || 'user_input',
        ts: eventObj.ts || Date.now(),
      });
    }
  }
}

function ensureMacosHelperDaemon(config) {
  if (macosHelperDaemon && macosHelperDaemon.child.exitCode === null && !macosHelperDaemon.child.killed
      && macosHelperDaemon.inputEnabled === config.inputEnabled) {
    return macosHelperDaemon;
  }
  stopMacosHelperDaemon();
  if (!macosHelperSecret) macosHelperSecret = crypto.randomBytes(16).toString('hex');
  const childEnv = { ...process.env };
  if (config.inputEnabled) childEnv.CRAB_MACOS_INPUT = '1';
  const child = spawn(MACOS_HELPER_PATH, ['--daemon', '--secret', macosHelperSecret], { env: childEnv });
  let resolveReady;
  let readySettled = false;
  const ready = new Promise((resolve) => { resolveReady = resolve; });
  const daemon = {
    child,
    inputEnabled: config.inputEnabled,
    secret: macosHelperSecret,
    buf: '',
    pending: new Map(),
    ready,
  };
  const markReady = (ok) => {
    if (readySettled) return;
    readySettled = true;
    resolveReady(ok);
  };
  child.stdout.on('data', (chunk) => {
    daemon.buf += chunk.toString('utf8');
    let nl;
    while ((nl = daemon.buf.indexOf('\n')) !== -1) {
      const line = daemon.buf.slice(0, nl).trim();
      daemon.buf = daemon.buf.slice(nl + 1);
      if (!line) continue;
      let parsed;
      try { parsed = JSON.parse(line); } catch { continue; }
      if (parsed.event === 'daemon_ready') {
        markReady(true);
        continue;
      }
      if (parsed.event) {
        handleMacosDaemonEvent(parsed);
        continue;
      }
      if (parsed.id && daemon.pending.has(parsed.id)) {
        const entry = daemon.pending.get(parsed.id);
        daemon.pending.delete(parsed.id);
        clearTimeout(entry.timer);
        delete parsed.id;
        entry.resolve(parsed);
      }
    }
  });
  const onDeath = (reason) => {
    markReady(false);
    if (macosHelperDaemon === daemon) macosHelperDaemon = null;
    if (curtainState.active) {
      log(`Privacy Curtain watchdog: helper died while curtain active (${reason}); forcing host Lock Screen`);
      curtainState.active = false;
      curtainState.trippedReason = 'helper_crash';
      clearCurtainHostTimers();
      lockMacScreenHostFallback();
      broadcastCurtainState();
    }
    for (const [, entry] of daemon.pending) {
      clearTimeout(entry.timer);
      entry.resolve({ ok: false, error: reason });
    }
    daemon.pending.clear();
  };
  child.on('error', (e) => onDeath(`helper daemon failed: ${e.message}`));
  child.on('close', (code) => onDeath(`helper daemon exited (${code ?? 'signal'})`));
  setTimeout(() => markReady(false), 5000).unref();
  macosHelperDaemon = daemon;
  return daemon;
}

function macosComputerConfig() {
  // { "inputEnabled": bool, "allowlist": ["com.bundle.id", ...] }
  try {
    const raw = JSON.parse(fs.readFileSync(MACOS_CONFIG_PATH, 'utf8'));
    return {
      inputEnabled: raw.inputEnabled === true,
      allowlist: Array.isArray(raw.allowlist) ? raw.allowlist.filter((x) => typeof x === 'string').slice(0, 32) : [],
    };
  } catch {
    return { inputEnabled: false, allowlist: [] };
  }
}

function runMacosHelperOneShot(request, config, onSpawn = null) {
  return new Promise((resolve) => {
    if (!macosHelperSecret) macosHelperSecret = crypto.randomBytes(16).toString('hex');
    const requestPath = path.join(os.tmpdir(), `crab-helper-req-${crypto.randomBytes(8).toString('hex')}.json`);
    try {
      fs.writeFileSync(requestPath, JSON.stringify({
        ...request,
        allowlist: config.allowlist,
        secret: macosHelperSecret,
      }), { mode: 0o600 });
    } catch (e) { resolve({ ok: false, error: `request write failed: ${e.message}` }); return; }
    let out = '';
    let settled = false;
    const finish = (payload) => {
      if (settled) return;
      settled = true;
      try { fs.unlinkSync(requestPath); } catch {}
      try { resolve(JSON.parse(out)); } catch { resolve(payload); }
    };
    const childEnv = { ...process.env };
    if (config.inputEnabled) childEnv.CRAB_MACOS_INPUT = '1';
    const child = spawn(MACOS_HELPER_PATH, ['--request-file', requestPath, '--secret', macosHelperSecret], { env: childEnv });
    if (onSpawn) onSpawn(child);
    child.stdout.on('data', (d) => { out += d; });
    child.on('error', (e) => finish({ ok: false, error: `helper spawn failed: ${e.message}` }));
    child.on('close', () => finish({ ok: false, error: 'helper produced no output' }));
    const timeout = setTimeout(() => {
      if (settled) return;
      if (!onSpawn) { child.kill(); return; }
      child.stdin.end();
      setTimeout(() => {
        if (!settled) {
          child.kill('SIGKILL');
          finish({ ok: false, error: 'GAME_KEYS_RELEASE_UNCONFIRMED: helper did not respond to cancellation' });
        }
      }, 1000).unref();
    }, onSpawn ? 5000 : 15000);
    timeout.unref();
  });
}

function cancelNavigation(navOwner) {
  if (macosHelperDaemon) void runMacosHelper({ command: 'nav_cancel', navOwner }).catch(() => {});
}

async function runMacosHelper(request, onSpawn = null) {
  if (!macosHelperAvailable()) return { ok: false, error: 'helper not built' };
  const config = macosComputerConfig();
  // Game-key holds use dedicated one-shot processes so stdin EOF cancels key holds cleanly.
  if (onSpawn || request.command === 'hold_game_keys' || request.command === 'game_plan') {
    return runMacosHelperOneShot(request, config, onSpawn);
  }
  const daemon = ensureMacosHelperDaemon(config);
  const ready = await daemon.ready;
  if (!ready || daemon.child.exitCode !== null || daemon.child.killed) {
    if (request.navOwner || request.command.startsWith('nav_')) return { ok: false, error: 'Navigation requires daemon' };
    return runMacosHelperOneShot(request, config, null);
  }
  const id = crypto.randomBytes(8).toString('hex');
  const line = JSON.stringify({
    ...request,
    id,
    allowlist: config.allowlist,
    secret: daemon.secret,
  }) + '\n';
  return new Promise((resolve) => {
    const timeoutMs = request.previewQuery
      ? 2500
      : request.command === 'act' || request.command === 'activate' || request.command === 'overlay_annotate'
        ? 25000
        : 15000;
    const timer = setTimeout(() => {
      if (daemon.pending.delete(id)) {
        if (request.previewQuery || request.command === 'nav_commit') cancelNavigation(request.navOwner);
        else stopMacosHelperDaemon();
        resolve({ ok: false, error: 'helper daemon request timed out' });
      }
    }, timeoutMs);
    timer.unref();
    daemon.pending.set(id, { resolve, timer });
    try {
      daemon.child.stdin.write(line);
    } catch (e) {
      if (daemon.pending.delete(id)) {
        clearTimeout(timer);
        stopMacosHelperDaemon();
        resolve({ ok: false, error: `helper daemon write failed: ${e.message}` });
      }
    }
  });
}

// ── Window state persistence ──
const STATE_PATH = path.join(app.getPath('userData'), 'window-state.json');
const PET_STATE_PATH = path.join(app.getPath('userData'), 'pet-window-state.json');

function loadWindowState() {
  try { return JSON.parse(fs.readFileSync(STATE_PATH, 'utf-8')); }
  catch { return {}; }
}

let windowStateSaveTimer = null;

function saveWindowState({ sync = false } = {}) {
  if (windowStateSaveTimer) {
    clearTimeout(windowStateSaveTimer);
    windowStateSaveTimer = null;
  }
  if (!win || win.isDestroyed()) return;
  try {
    const bounds = win.getBounds();
    const payload = JSON.stringify({ ...bounds, maximized: win.isMaximized() });
    if (sync) {
      fs.writeFileSync(STATE_PATH, payload);
    } else {
      fs.promises.writeFile(STATE_PATH, payload).catch(() => {});
    }
  } catch {}
}

function scheduleWindowStateSave() {
  if (windowStateSaveTimer) clearTimeout(windowStateSaveTimer);
  windowStateSaveTimer = setTimeout(() => {
    windowStateSaveTimer = null;
    saveWindowState();
  }, 250);
}

function loadPetState() {
  try {
    const state = JSON.parse(fs.readFileSync(PET_STATE_PATH, 'utf-8'));
    if (!Number.isFinite(state.quietUntil) || state.quietUntil <= Date.now()) state.quietUntil = 0;
    return state;
  } catch { return {}; }
}

function savePetState() {
  try {
    const bounds = petWin && !petWin.isDestroyed() ? petWin.getBounds() : {};
    fs.writeFileSync(PET_STATE_PATH, JSON.stringify({ ...bounds, quietUntil: petQuietUntil }));
  } catch {}
}

function setPetQuietMode(minutes) {
  petQuietUntil = minutes ? Date.now() + minutes * 60_000 : 0;
  savePetState();
}

function schedulePetStateSave() {
  if (petStateSaveTimer) clearTimeout(petStateSaveTimer);
  petStateSaveTimer = setTimeout(() => {
    petStateSaveTimer = null;
    savePetState();
  }, 250);
}

// ── Logging ──
const LOG_PATH = require('path').join(require('os').homedir(), '.crabagent', 'electron.log');
const LOG_MAX_BYTES = 50 * 1024 * 1024;
let logWriteCount = 0;
let logBuffer = [];
let logFlushTimer = null;
let logFlushing = false;

function rotateLogIfNeeded() {
  try {
    if (fs.existsSync(LOG_PATH) && fs.statSync(LOG_PATH).size > LOG_MAX_BYTES) {
      fs.rmSync(LOG_PATH + '.1', { force: true });
      fs.renameSync(LOG_PATH, LOG_PATH + '.1');
    }
  } catch {}
}

async function rotateLogIfNeededAsync() {
  try {
    const stat = await fs.promises.stat(LOG_PATH);
    if (stat.size > LOG_MAX_BYTES) {
      await fs.promises.rm(LOG_PATH + '.1', { force: true });
      await fs.promises.rename(LOG_PATH, LOG_PATH + '.1');
    }
  } catch {}
}

async function flushLogBuffer() {
  if (logFlushTimer) {
    clearTimeout(logFlushTimer);
    logFlushTimer = null;
  }
  if (logFlushing || logBuffer.length === 0) return;
  logFlushing = true;
  try {
    while (logBuffer.length > 0) {
      const batch = logBuffer.splice(0, logBuffer.length);
      const prevCount = logWriteCount;
      logWriteCount += batch.length;
      if (Math.floor(logWriteCount / 2000) > Math.floor(prevCount / 2000)) {
        await rotateLogIfNeededAsync();
      }
      await fs.promises.appendFile(LOG_PATH, batch.join(''));
    }
  } catch {
    // Ignore transient disk/directory errors
  } finally {
    logFlushing = false;
  }
}

function flushLogBufferSync() {
  if (logFlushTimer) {
    clearTimeout(logFlushTimer);
    logFlushTimer = null;
  }
  if (logBuffer.length === 0) return;
  try {
    const chunk = logBuffer.splice(0, logBuffer.length).join('');
    fs.appendFileSync(LOG_PATH, chunk);
  } catch {}
}

function log(msg) {
  console.log(`[CrabAgent] ${msg}`);
  // Batched async disk logging prevents per-line fs.appendFileSync from
  // stalling Electron's main thread during active Python stdout/stderr output.
  logBuffer.push(new Date().toISOString() + ' ' + msg + '\n');
  if (logBuffer.length >= 64) {
    void flushLogBuffer();
  } else if (!logFlushTimer) {
    logFlushTimer = setTimeout(() => {
      logFlushTimer = null;
      void flushLogBuffer();
    }, 100);
  }
}

// ── Loading screen (shown while backend starts up) ──
const LOADING_HTML = `<!DOCTYPE html>
<html><head><meta charset="utf-8"><style>
  * { margin: 0; padding: 0; box-sizing: border-box; }
  body {
    background: #0d1117; color: #c9d1d9;
    font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', sans-serif;
    display: flex; flex-direction: column; align-items: center; justify-content: center;
    height: 100vh; user-select: none; -webkit-app-region: drag;
  }
  .logo { width: 48px; height: 48px; margin-bottom: 28px; }
  .spinner {
    width: 36px; height: 36px; margin-bottom: 20px;
    border: 3px solid rgba(88,166,255,0.15);
    border-top-color: #58a6ff; border-radius: 50%;
    animation: spin 0.8s linear infinite;
  }
  @keyframes spin { to { transform: rotate(360deg); } }
  .title { font-size: 16px; font-weight: 600; color: #e6edf3; margin-bottom: 6px; }
  .subtitle { font-size: 13px; color: #6e7681; }
</style></head>
<body>
  <svg class="logo" viewBox="0 0 48 48" fill="none">
    <path d="M24 4L6 14v20l18 10 18-10V14L24 4z" stroke="#58a6ff" stroke-width="2" fill="rgba(88,166,255,0.08)"/>
    <circle cx="24" cy="24" r="7" fill="#58a6ff"/>
    <path d="M24 17v14M17 24h14" stroke="#0d1117" stroke-width="2"/>
  </svg>
  <div class="spinner"></div>
  <div class="title">CrabAgent</div>
  <div class="subtitle">正在启动，请稍候…</div>
</body></html>`;

// Never enumerate or terminate processes by port. On macOS lsof can block
// indefinitely on a stalled volume, even when filtering TCP listeners.
async function checkBackendPort(port) {
  const net = require('node:net');
  await new Promise((resolve, reject) => {
    const probe = net.createServer();
    probe.once('error', reject);
    probe.listen({ host: '0.0.0.0', port, exclusive: true }, () => probe.close(resolve));
  });
}

// ── Resolve binary path (cross-platform) ──
function resolvePath(cmd) {
  try {
    if (isWin) {
      return execSync(`where ${cmd} 2>nul`, { encoding: 'utf-8', shell: 'cmd.exe' }).trim().split('\n')[0];
    }
    return execSync(`/bin/bash -l -c 'command -v ${cmd} 2>/dev/null'`, { encoding: 'utf-8' }).trim();
  } catch { return null; }
}

function startBackend() {
  return new Promise((resolve, reject) => {
    const env = { ...process.env, PYTHONUNBUFFERED: '1', CRAB_COLLAB_BROWSER_PORT: String(collaborationBridgePort || ''), CRAB_COLLAB_BROWSER_TOKEN: collaborationBridgeToken };

    // Priority 1: crabagent CLI from PATH (fastest, most reliable)
    const crabagentBin = app.isPackaged ? null : resolvePath('crabagent');
    if (crabagentBin && !app.isPackaged) {
      log(`Starting system crabagent: ${crabagentBin}`);
      python = spawn(crabagentBin, ['--serve', '--port', String(PORT)], { stdio: 'pipe', env });
      python.on('error', (e) => { log(`System crabagent error: ${e.message}`); reject(e); });
      python.on('exit', (c) => log(`System crabagent exited (${c})`));
      python.stdout.on('data', (d) => d.toString().split('\n').filter(Boolean).forEach((l) => log(`[py] ${l}`)));
      python.stderr.on('data', (d) => d.toString().split('\n').filter(Boolean).forEach((l) => log(`[py] ${l}`)));
      return setTimeout(resolve, 500);
    }

    // Priority 2: bundled crabagent-backend binary (self-contained app)
    const backendName = isWin ? 'crabagent-backend.exe' : 'crabagent-backend';

    // onedir mode: binary is inside a directory
    const bundledDir = path.join(process.resourcesPath, 'crabagent-backend');
    const bundledBin = path.join(bundledDir, backendName);
    const bundledBinFlat = path.join(process.resourcesPath, backendName);

    // Check onedir first, then flat onefile
    const actualBin = fs.existsSync(bundledBin) ? bundledBin
                    : fs.existsSync(bundledBinFlat) ? bundledBinFlat
                    : null;

    if (actualBin) {
      log(`Starting bundled backend: ${actualBin}`);
      const spawnOpts = {
        stdio: 'pipe',
        env,
        ...(isWin ? { windowsHide: true } : {}),
      };
      python = spawn(actualBin, ['--serve', '--port', String(PORT)], spawnOpts);
      python.on('error', (e) => { log(`Bundled backend error: ${e.message}`); reject(e); });
      python.on('exit', (c) => log(`Bundled backend exited (${c})`));
      python.stdout.on('data', (d) => d.toString().split('\n').filter(Boolean).forEach((l) => log(`[py] ${l}`)));
      python.stderr.on('data', (d) => d.toString().split('\n').filter(Boolean).forEach((l) => log(`[py] ${l}`)));
      return setTimeout(resolve, 500);
    }

    // Priority 3: python3 -m crabagent.cli
    const pythonBin = resolvePath(isWin ? 'python' : 'python3') || (isWin ? 'python' : 'python3');
    log(`Fallback to python3: ${pythonBin}`);
    python = spawn(pythonBin, ['-m', 'crabagent.cli', '--serve', '--port', String(PORT)], { stdio: 'pipe', env });
    python.on('error', (e) => { log(`Python backend error: ${e.message}`); reject(e); });
    python.on('exit', (c) => log(`Python backend exited (${c})`));
    python.stdout.on('data', (d) => d.toString().split('\n').filter(Boolean).forEach((l) => log(`[py] ${l}`)));
    python.stderr.on('data', (d) => d.toString().split('\n').filter(Boolean).forEach((l) => log(`[py] ${l}`)));
    setTimeout(resolve, 500);
  });
}

function waitForServer(maxWait = 60000) {
  return new Promise((resolve, reject) => {
    const t0 = Date.now();
    function check() {
      if (python && (python.exitCode != null || python.signalCode != null)) {
        return reject(new Error('Backend exited before becoming ready'));
      }
      const req = http.get(`${BACKEND_URL}/health`, (r) => {
        r.resume();
        if (r.statusCode === 200) resolve(); else retry();
      });
      req.setTimeout(2000, () => req.destroy(new Error('Health check timeout')));
      req.once('error', retry);
      function retry() { if (Date.now() - t0 > maxWait) reject(new Error('Timeout')); else setTimeout(check, 500); }
    }
    check();
  });
}

// ── Kill backend process (cross-platform) ──
let backendStop = null;
function killBackend() {
  if (!backendStop) {
    backendStop = stopBackend(python, { log }).catch((e) => {
      log(`Backend stop error: ${e.message}`);
    });
  }
  return backendStop;
}

let voiceOnline = false, voiceStatus = 'off', voiceStartupPending = true, autoPermit = false;
function refreshVoiceMenu(state = voiceStatus) {
  voiceStatus = state;
  const item = voiceTrayItem;
  if (!item) return;
  item.enabled = voiceOnline;
  item.checked = state !== 'off';
  item.label = ({start:'正在听写', starting:'语音助手 · 准备中', installing:'语音助手 · 下载资源'})[state] || '语音助手 · 右 Option';
}
let voiceTrayItem;
function voiceSender(event) {
  return win && !win.isDestroyed() && event.sender === win.webContents &&
    event.senderFrame === event.sender.mainFrame && event.sender.getURL().startsWith(BACKEND_URL + '/');
}
function installVoiceStartup() {
  const file = path.join(app.getPath('userData'), 'voice-autostart.json');
  const enabled = () => {
    try { return JSON.parse(fs.readFileSync(file,'utf8')).enabled === true; } catch { return false; }
  };
  ipcMain.handle('voice-models', (event, action, key) => {
    if (!voiceSender(event)) throw Error('Unauthorized voice request');
    return require('./voice-asr').manage(action,key);
  });
  ipcMain.handle('voice-startup', async (event, value) => {
    if (!voiceSender(event)) throw Error('Unauthorized voice request');
    if (typeof value === 'boolean') {
      if (value && !enabled()) {
        const {response} = await dialog.showMessageBox(win, {
          type:'question', buttons:['取消','允许自动开启'], defaultId:0, cancelId:0,
          message:'每次启动 CrabAgent 时启用全局语音助手？',
          detail:'此偏好适用于本机桌面客户端。按住右 Option 才录音，松开会提交任务并可能操作当前应用。外部任务附带应用标识、进程和窗口编号。音频在本机处理。',
        });
        if (response !== 1 || !voiceSender(event) || !voiceOnline) return {enabled:enabled(),start:false};
      }
      fs.writeFileSync(file, JSON.stringify({enabled:value}), {mode:0o600});
      return {enabled:value,start:false};
    }
    voiceOnline = true;
    refreshVoiceMenu();
    const on = enabled();
    const start = voiceStartupPending && on;
    voiceStartupPending = false;
    autoPermit = start;
    return {enabled:on,start};
  });
  ipcMain.on('voice-offline', event => { if (voiceSender(event)) disconnectVoice(); });
}
function disconnectVoice() {
  voiceOnline = autoPermit = false;
  stopVoice();
  refreshVoiceMenu('off');
}

// ── Create tray ──
function createTray() {
  // macOS menu bars require a transparent template image, not the opaque app icon.
  const trayFile = isMac ? 'trayTemplate.png' : 'icon.png';
  const iconPath = app.isPackaged
    ? path.join(process.resourcesPath, trayFile)
    : path.join(__dirname, 'build', trayFile);
  let trayIcon = nativeImage.createFromPath(iconPath).resize({ width: 22, height: 22 });

  if (trayIcon.isEmpty() && !isMac) {
    trayIcon = nativeImage.createFromPath(path.join(__dirname, 'build', 'icon.png')).resize({ width: 22, height: 22 });
  }
  if (isMac && !trayIcon.isEmpty()) trayIcon.setTemplateImage(true);

  tray = new Tray(trayIcon);
  tray.setToolTip('CrabAgent');

  const contextMenu = Menu.buildFromTemplate([
    {
      label: '显示窗口',
      click: () => showWindow(),
      accelerator: 'CmdOrCtrl+Shift+C',
    },
    ...(isMac ? [
      { id:'voice-toggle', type:'checkbox', label:'语音助手 · 右 Option', enabled:false,
        click: () => {
          if (voiceOnline && win && !win.isDestroyed() && win.webContents.getURL().startsWith(BACKEND_URL + '/'))
            win.webContents.send('voice-state', {event:'tray-toggle'});
        } },
      { id:'curtain-toggle', type:'checkbox', label:'开启隐私挂机模式（碰触即锁屏）', checked: curtainState.active,
        click: () => {
          if (curtainState.active) {
            void exitPrivacyCurtain({ lockScreen: true });
          } else {
            try {
              const { Notification } = require('electron');
              if (Notification && Notification.isSupported()) {
                new Notification({
                  title: 'CrabAgent 隐私挂机',
                  body: '3 秒后盖上隐私幕布，请松开鼠标与键盘（触碰任意键将立即锁屏）。',
                }).show();
              }
            } catch {}
            void enterPrivacyCurtain({ ttlSeconds: 7200, delayMs: 3000 });
          }
        } },
      { id:'asr-menu', label:'语音识别模式', submenu: require('./voice-asr').menu() },
      { label:'语音助手设置…', click: () => {
        showWindow();
        if (win?.webContents.getURL().startsWith(BACKEND_URL + '/'))
          void win.webContents.executeJavaScript(`window.location.hash = '#/settings/voice'`);
      } },
      {type:'separator'},
    ] : []),
    {
      label: '显示桌宠',
      click: () => showPet(),
    },
    {
      label: '隐藏桌宠',
      click: () => petWin?.hide(),
    },
    { type: 'separator' },
    {
      label: '打开工作目录',
      click: () => {
        const crabagentDir = path.join(app.getPath('home'), '.crabagent');
        if (isWin) {
          exec(`explorer "${crabagentDir}"`);
        } else {
          exec(`open "${crabagentDir}"`);
        }
      },
    },
    { type: 'separator' },
    {
      label: '设置',
      click: () => {
        showWindow();
        win?.webContents.executeJavaScript(
          `window.location.hash = '#/settings'`
        );
      },
    },
    {
      label: '重新载入界面',
      click: () => reloadMainWindow(false),
    },
    {
      label: '强制重新载入（忽略缓存）',
      click: () => reloadMainWindow(true),
    },
    { type: 'separator' },
    {
      label: '退出',
      click: () => {
        forceQuit = true;
        app.quit();
      },
    },
  ]);

  if (isMac) require('./voice-asr').attach(contextMenu);
  voiceTrayItem = contextMenu.getMenuItemById('voice-toggle');
  curtainTrayItem = contextMenu.getMenuItemById('curtain-toggle');
  refreshVoiceMenu();
  tray.setContextMenu(contextMenu);

  // Double-click tray icon to show window
  tray.on('double-click', () => showWindow());
}

// ── Reload the app UI ──
// The app builds its own application menu, and a custom menu loses Electron's
// built-in Cmd+R accelerator, so reload has to be wired explicitly. Without it
// the renderer can only be refreshed by quitting the app — which is how stale
// frontend caches (e.g. a model list fetched during a network blip) survived
// for a whole session.
function reloadMainWindow(ignoreCache = false) {
  if (!win || win.isDestroyed()) return;
  showWindow();
  if (ignoreCache) win.webContents.reloadIgnoringCache();
  else win.webContents.reload();
}

// ── Create application menu ──
function createAppMenu() {
  const template = [
    {
      label: 'CrabAgent',
      submenu: [
        {
          label: '关于 CrabAgent',
          click: () => {
            const { dialog } = require('electron');
            dialog.showMessageBox(win, {
              type: 'info',
              title: '关于 CrabAgent',
              message: `CrabAgent v${app.getVersion()}`,
              detail: 'AI 知识工作平台\n需要答案时对话，需要成果时工作。',
            });
          },
        },
        { type: 'separator' },
        {
          label: '设置...',
          accelerator: 'CmdOrCtrl+,',
          click: () => {
            showWindow();
            win?.webContents.executeJavaScript(`window.location.hash = '#/settings'`);
          },
        },
        {
          label: '显示桌宠',
          click: () => showPet(),
        },
        { type: 'separator' },
        {
          label: '退出 CrabAgent',
          accelerator: isMac ? 'Cmd+Q' : 'Ctrl+Q',
          click: () => { forceQuit = true; app.quit(); },
        },
      ],
    },
    {
      label: '编辑',
      submenu: [
        { role: 'undo', label: '撤销' },
        { role: 'redo', label: '重做' },
        { type: 'separator' },
        { role: 'cut', label: '剪切' },
        { role: 'copy', label: '复制' },
        { role: 'paste', label: '粘贴' },
        { role: 'selectAll', label: '全选' },
      ],
    },
    {
      label: '视图',
      submenu: [
        {
          label: '重新载入界面',
          accelerator: 'CmdOrCtrl+R',
          click: () => reloadMainWindow(false),
        },
        {
          label: '强制重新载入（忽略缓存）',
          accelerator: 'CmdOrCtrl+Shift+R',
          click: () => reloadMainWindow(true),
        },
        { type: 'separator' },
        { role: 'resetZoom', label: '实际大小' },
        { role: 'zoomIn', label: '放大' },
        { role: 'zoomOut', label: '缩小' },
        { type: 'separator' },
        { role: 'togglefullscreen', label: '进入全屏' },
      ],
    },
    {
      label: '窗口',
      submenu: [
        { role: 'minimize', label: '最小化' },
        { role: 'zoom', label: '缩放' },
        { type: 'separator' },
        {
          label: '显示主窗口',
          accelerator: 'CmdOrCtrl+Shift+C',
          click: () => showWindow(),
        },
        {
          label: '显示桌宠',
          click: () => showPet(),
        },
        { type: 'separator' },
        { role: 'front', label: '全部置于顶层' },
      ],
    },
    {
      label: '帮助',
      submenu: [
        {
          label: '开发者工具',
          accelerator: 'CmdOrCtrl+Alt+I',
          click: () => win?.webContents.toggleDevTools(),
        },
        { type: 'separator' },
        {
          label: 'CrabAgent 文档',
          click: () => { require('electron').shell.openExternal('https://github.com/xcl1989/crabagent'); },
        },
      ],
    },
  ];

  // macOS 需要把第一个菜单作为应用菜单
  if (isMac) {
    template.unshift({
      label: app.getName(),
      submenu: [
        { role: 'about', label: '关于 CrabAgent' },
        { type: 'separator' },
        { role: 'services', label: '服务' },
        { type: 'separator' },
        { role: 'hide', label: '隐藏 CrabAgent' },
        { role: 'hideOthers', label: '隐藏其他' },
        { role: 'unhide', label: '显示全部' },
        { type: 'separator' },
        { role: 'quit', label: '退出 CrabAgent' },
      ],
    });
  }

  Menu.setApplicationMenu(Menu.buildFromTemplate(template));
}

// ── Create main window ──
function createWindow() {
  const saved = loadWindowState();

  win = new BrowserWindow({
    width: saved.width || 1200,
    height: saved.height || 800,
    x: saved.x,
    y: saved.y,
    minWidth: 800,
    minHeight: 600,
    title: 'CrabAgent',
    show: false,  // show after ready
    backgroundColor: '#141413',
    ...(isMac ? {
      titleBarStyle: 'hiddenInset',
      trafficLightPosition: { x: 14, y: 14 },
    } : {}),
    // On Windows, use a consistent icon
    ...(isWin ? { icon: path.join(__dirname, 'build', 'icon.png') } : {}),
    webPreferences: {
      nodeIntegration: false,
      contextIsolation: true,
      preload: path.join(__dirname, 'preload.js'),
    },
  });

  win.webContents.on('did-start-navigation', (_event, _url, inPlace, main) => {
    if (main && !inPlace) disconnectVoice();
  });
  win.webContents.on('render-process-gone', disconnectVoice);
  win.once('closed', disconnectVoice);
  if (saved.maximized) win.maximize();

  // Load a local loading screen first (instant — no network needed)
  win.loadURL('data:text/html;charset=utf-8,' + encodeURIComponent(LOADING_HTML));

  // Show window immediately
  win.once('ready-to-show', () => {
    win.show();
  });

  // ── External link handling ─────────────────────────────────────
  // Open external links (http/https) in the system default browser,
  // not in a new Electron window. This prevents the main window from
  // being replaced by external pages.
  win.webContents.setWindowOpenHandler(({ url }) => {
    if (url.startsWith('http://') || url.startsWith('https://')) {
      require('electron').shell.openExternal(url);
      return { action: 'deny' };
    }
    return { action: 'allow' };
  });

  // Prevent navigation to external URLs in the main window
  win.webContents.on('will-navigate', (event, url) => {
    // Allow only navigation to the local backend
    const allowedPrefixes = ['http://localhost', 'http://127.0.0.1', 'data:text/html', 'file://'];
    if (!allowedPrefixes.some(p => url.startsWith(p))) {
      event.preventDefault();
      require('electron').shell.openExternal(url);
    }
  });

  // A native BrowserView sits above the renderer. Hide it whenever the SPA
  // leaves the collaboration route so it cannot cover another CrabAgent page.
  win.webContents.on('did-navigate-in-page', (_event, url) => {
    if (!url.includes('#/browser')) setCollaborationViewBounds(null, false);
  });

  // Save window state on resize/move (debounced so dragging doesn't spam disk I/O)
  win.on('resize', scheduleWindowStateSave);
  win.on('move', scheduleWindowStateSave);

  // Minimize to tray instead of closing
  win.on('close', (event) => {
    if (!forceQuit) {
      event.preventDefault();
      win.hide();
      return;
    }
    // Clean up
    saveWindowState({ sync: true });
  });

  win.on('closed', () => {
    if (collaborationBackgroundWindow && !collaborationBackgroundWindow.isDestroyed()) collaborationBackgroundWindow.destroy();
    collaborationBackgroundWindow = null;
    collaborationView = null;
    win = null;
  });
}

// ── Desktop pet ──
// It shares the main window's local origin and session, so its React surface can
// consume the existing authenticated global SSE stream without extra credentials.
const primedAuthTargets = new WeakSet();

function primeRendererAuth(target) {
  if (!target || target.isDestroyed() || !authToken) return;
  if (primedAuthTargets.has(target.webContents)) return; // already listening
  primedAuthTargets.add(target.webContents);
  // Only seed localStorage when it has no valid token yet, so auto-login never
  // clobbers a fresh token obtained from manual login or password rotation.
  target.webContents.on('did-finish-load', () => {
    if (!authToken) return;
    if (!target.webContents.getURL().startsWith(BACKEND_URL)) return;
    const token = JSON.stringify(authToken);
    target.webContents.executeJavaScript(
      `(() => { const cur = window.localStorage.getItem('crab_token'); if (!cur || cur === 'undefined' || cur === 'null') { window.localStorage.setItem('crab_token', ${token}); } })()`
    );
  });
}

function createPetWindow() {
  if (petWin && !petWin.isDestroyed()) return petWin;

  const saved = loadPetState();
  petQuietUntil = saved.quietUntil || 0;
  const display = require('electron').screen.getPrimaryDisplay();
  const workArea = display.workArea;
  const width = 228;
  const height = 320;
  const x = Number.isFinite(saved.x) ? saved.x : workArea.x + workArea.width - width - 24;
  const y = Number.isFinite(saved.y) ? saved.y : workArea.y + workArea.height - height - 36;

  petWin = new BrowserWindow({
    width,
    height,
    x,
    y,
    minWidth: width,
    minHeight: height,
    maxWidth: width,
    maxHeight: 520,
    frame: false,
    transparent: true,
    resizable: false,
    movable: true,
    skipTaskbar: true,
    alwaysOnTop: true,
    visibleOnAllWorkspaces: true,
    hasShadow: false,
    // Let the first click through even though this non-activating window is on top.
    acceptFirstMouse: true,
    show: false,
    webPreferences: {
      nodeIntegration: false,
      contextIsolation: true,
      preload: path.join(__dirname, 'preload.js'),
    },
  });
  petWin.setAlwaysOnTop(true, 'floating');
  petWin.setVisibleOnAllWorkspaces(true, { visibleOnFullScreen: false });
  petWin.webContents.setWindowOpenHandler(() => ({ action: 'deny' }));
  petWin.webContents.on('will-navigate', (event, url) => {
    if (!url.startsWith(BACKEND_URL)) event.preventDefault();
  });
  primeRendererAuth(petWin);
  petWin.loadURL(`${BACKEND_URL}/?surface=pet`);
  petWin.once('ready-to-show', () => petWin?.showInactive());
  // Window moves can fire at frame rate while dragging; debounce disk persistence.
  petWin.on('move', schedulePetStateSave);
  petWin.on('close', (event) => {
    if (!forceQuit) {
      event.preventDefault();
      petWin?.hide();
    }
  });
  petWin.on('closed', () => {
    petWin = null;
    petDrag = null;
    if (petDragTimer) clearInterval(petDragTimer);
    if (petStateSaveTimer) clearTimeout(petStateSaveTimer);
    petDragTimer = null;
    petStateSaveTimer = null;
  });
  return petWin;
}

function showPet() {
  const pet = createPetWindow();
  if (pet.isMinimized()) pet.restore();
  pet.showInactive();
}

function movePetToCursor() {
  if (!petWin || petWin.isDestroyed() || !petDrag) return;

  try {
    const { screen } = require('electron');
    const point = screen.getCursorScreenPoint();
    const offsetX = Number(petDrag.offsetX);
    const offsetY = Number(petDrag.offsetY);
    if (![point.x, point.y, offsetX, offsetY].every(Number.isFinite)) return;

    const display = screen.getDisplayNearestPoint(point);
    const bounds = display.workArea;
    const [width, height] = petWin.getSize();
    // Keep the whole pet on the active display and avoid invalid coordinates
    // while macOS moves the cursor through a screen edge or a display gap.
    const x = Math.max(bounds.x, Math.min(bounds.x + bounds.width - width, Math.trunc(point.x - offsetX)));
    const y = Math.max(bounds.y, Math.min(bounds.y + bounds.height - height, Math.trunc(point.y - offsetY)));
    if (!Number.isSafeInteger(x) || !Number.isSafeInteger(y)) return;

    // Detect drag direction and notify the renderer for directional animation.
    if (petLastX !== null) {
      const dx = x - petLastX;
      if (Math.abs(dx) > 2) {
        const direction = dx > 0 ? 'running-right' : 'running-left';
        petWin.webContents.send('pet-drag-direction', { direction });
      }
    }
    petLastX = x;

    petWin.setPosition(x, y);
  } catch (error) {
    log(`Pet drag skipped: ${error.message}`);
  }
}

// ── IPC handlers for window control ──
ipcMain.on('window-minimize', () => win?.minimize());
ipcMain.on('window-maximize', () => {
  if (win?.isMaximized()) win.unmaximize(); else win?.maximize();
});
ipcMain.on('window-close', () => win?.close());
ipcMain.handle('window-is-maximized', () => win?.isMaximized() ?? false);
ipcMain.handle('collaboration-browser-layout', (event, bounds, visible) => {
  if (event.sender !== win?.webContents) return false;
  return setCollaborationViewBounds(bounds, Boolean(visible));
});
ipcMain.handle('collaboration-browser-authorize-local', async (event, url) => {
  if (event.sender !== win?.webContents) throw new Error('Unauthorized browser request');
  return authorizeLocalPreview(url);
});
ipcMain.handle('collaboration-browser-revoke-local', async (event) => {
  if (event.sender !== win?.webContents) throw new Error('Unauthorized browser request');
  await revokeLocalPreviews();
});
ipcMain.handle('collaboration-browser-navigate', async (event, url) => {
  if (event.sender !== win?.webContents) throw new Error('Unauthorized browser request');
  const target = await checkedBrowserUrl(url);
  const view = ensureCollaborationView();
  await ensureCollaborationNetworkProxy(view.webContents.session);
  log('[CollabView] navigate to ' + target + ' current=' + view.webContents.getURL());
  void view.webContents.loadURL(target).then(() => {
    log('[CollabView] navigate OK, url now=' + view.webContents.getURL());
    view.webContents.focus();
    sendCollaborationBrowserState();
  }).catch((error) => {
    log('[CollabView] navigate FAILED: ' + error.message);
    sendCollaborationBrowserState();
  });
  return { url: target };
});
ipcMain.handle('macos-curtain-status', async (event) => {
  if (event.sender !== win?.webContents) throw new Error('Unauthorized curtain request');
  return getPrivacyCurtainStatus();
});

ipcMain.handle('macos-curtain-enter', async (event, opts) => {
  if (event.sender !== win?.webContents) throw new Error('Unauthorized curtain request');
  const payload = opts && typeof opts === 'object' ? opts : {};
  return enterPrivacyCurtain({
    ttlSeconds: payload.ttlSeconds ?? 7200,
    subtitle: typeof payload.subtitle === 'string' ? payload.subtitle : '',
    delayMs: payload.delayMs ?? 3000,
  });
});

ipcMain.handle('macos-curtain-exit', async (event, opts) => {
  if (event.sender !== win?.webContents) throw new Error('Unauthorized curtain request');
  const payload = opts && typeof opts === 'object' ? opts : {};
  return exitPrivacyCurtain({ lockScreen: payload.lockScreen !== false });
});

ipcMain.handle('macos-computer-get-status', async (event) => {
  if (event.sender !== win?.webContents) throw new Error('Unauthorized settings request');
  const config = macosComputerConfig();
  const permissions = await runMacosHelper({ command: 'permissions' });
  return {
    config,
    permissions: permissions.ok ? permissions.permissions : null,
    helperAvailable: macosHelperAvailable(),
    error: permissions.ok ? null : permissions.error,
  };
});

ipcMain.handle('macos-computer-set-config', async (event, config) => {
  if (event.sender !== win?.webContents) throw new Error('Unauthorized settings request');
  if (!config || typeof config !== 'object') throw new Error('Invalid config');
  const next = {
    inputEnabled: config.inputEnabled === true,
    allowlist: Array.isArray(config.allowlist)
      ? config.allowlist.filter((x) => typeof x === 'string' && x.trim()).map((x) => x.trim()).slice(0, 32)
      : [],
  };
  fs.mkdirSync(path.dirname(MACOS_CONFIG_PATH), { recursive: true });
  fs.writeFileSync(MACOS_CONFIG_PATH, JSON.stringify(next, null, 2), { mode: 0o600 });
  const permissions = await runMacosHelper({ command: 'permissions' });
  return {
    config: next,
    permissions: permissions.ok ? permissions.permissions : null,
    helperAvailable: macosHelperAvailable(),
    error: permissions.ok ? null : permissions.error,
  };
});

ipcMain.handle('macos-computer-open-settings', async (event, kind) => {
  if (event.sender !== win?.webContents) throw new Error('Unauthorized settings request');
  const panes = {
    accessibility: 'com.apple.preference.security?Privacy_Accessibility',
    screenRecording: 'com.apple.preference.security?Privacy_ScreenCapture',
  };
  const pane = panes[kind];
  if (!pane) throw new Error('Unknown settings pane');
  const child = spawn('open', [pane], { stdio: 'ignore' });
  child.on('error', (e) => log(`open system settings failed: ${e.message}`));
  // System Settings often opens behind the frontmost app; raise it explicitly.
  child.on('close', () => {
    const activate = spawn('osascript', ['-e', 'tell application "System Settings" to activate'], { stdio: 'ignore' });
    activate.on('error', (e) => log(`activate system settings failed: ${e.message}`));
  });
  return true;
});

ipcMain.handle('collaboration-browser-action', async (event, action) => {
  if (event.sender !== win?.webContents) throw new Error('Unauthorized browser request');
  const contents = ensureCollaborationView().webContents;
  if (action === 'back' && contents.canGoBack()) contents.goBack();
  if (action === 'forward' && contents.canGoForward()) contents.goForward();
  if (action === 'reload') contents.reload();
  if (action === 'stop') contents.stop();
  if (action === 'computer-stop') { cancelMacosGameHold(); collaborationStopped = true; await revokeLocalPreviews(); collaborationTaskId = null; invalidateCollaborationObservation(); }
  if (action === 'computer-resume') { collaborationStopped = false; collaborationTaskId = null; invalidateCollaborationObservation(); }
  sendCollaborationBrowserState();
});
ipcMain.on('pet-resize', (_event, requestedHeight) => {
  if (!petWin || petWin.isDestroyed() || !Number.isFinite(requestedHeight)) return;

  const [width, currentHeight] = petWin.getSize();
  const nextHeight = Math.max(320, Math.min(Math.ceil(requestedHeight), 520));
  if (nextHeight === currentHeight) return;

  // Preserve the character's screen position while the status bubble grows upward.
  const [x, y] = petWin.getPosition();
  petWin.setBounds({ x, y: y - (nextHeight - currentHeight), width, height: nextHeight });
});
ipcMain.on('pet-drag-start', (_event, { offsetX, offsetY }) => {
  petDrag = { offsetX, offsetY };
  petLastX = null;
  // Render immediate drag feedback; subsequent cursor movement corrects it.
  petWin?.webContents.send('pet-drag-direction', { direction: 'running-right' });
  if (petDragTimer) clearInterval(petDragTimer);
  petDragTimer = setInterval(movePetToCursor, 33);
});
ipcMain.on('pet-drag-move', () => movePetToCursor());
ipcMain.on('pet-drag-end', () => {
  petDrag = null;
  petLastX = null;
  if (petDragTimer) clearInterval(petDragTimer);
  petDragTimer = null;
  savePetState();
  // Notify renderer to restore idle/agent animation after drag.
  petWin?.webContents.send('pet-drag-direction', { direction: null });
});
ipcMain.handle('pet-auth-token', async (event) => {
  if (event.sender !== petWin?.webContents) return null;
  if (authToken) return authToken;
  if (win && !win.isDestroyed()) {
    try {
      const stored = await win.webContents.executeJavaScript("window.localStorage.getItem('crab_token')");
      if (typeof stored === 'string') {
        const trimmed = stored.trim();
        if (trimmed && trimmed !== 'undefined' && trimmed !== 'null') return trimmed;
      }
    } catch {}
  }
  return null;
});
ipcMain.handle('pet-action', (_event, action, sessionId) => {
  if (action === 'open-main') {
    showWindow();
    if (sessionId && win) {
      win.webContents.send('open-session', sessionId);
    }
  }
  if (action === 'hide') petWin?.hide();
  if (action === 'toggle-always-on-top' && petWin) {
    petWin.setAlwaysOnTop(!petWin.isAlwaysOnTop(), 'floating');
    return petWin.isAlwaysOnTop();
  }
  return false;
});

ipcMain.handle('pet-quiet-mode', (_event, minutes) => {
  const duration = Number(minutes);
  if (!Number.isFinite(duration) || duration < 0 || duration > 24 * 60) return false;
  setPetQuietMode(duration);
  return true;
});

ipcMain.handle('pet-quiet-status', () => {
  const remainingMs = Math.max(0, petQuietUntil - Date.now());
  if (!remainingMs && petQuietUntil) setPetQuietMode(0);
  return { active: remainingMs > 0, remainingMs };
});

ipcMain.on('pet-menu', (event) => {
  const menu = Menu.buildFromTemplate([
    { label: '打开 CrabAgent', click: () => showWindow() },
    petQuietUntil > Date.now()
      ? { label: '关闭安静模式', click: () => setPetQuietMode(0) }
      : { label: '安静 1 小时', click: () => setPetQuietMode(60) },
    { type: 'separator' },
    { label: '隐藏桌宠', click: () => petWin?.hide() },
    { label: '退出 CrabAgent', click: () => { forceQuit = true; app.quit(); } },
  ]);
  menu.popup({ window: BrowserWindow.fromWebContents(event.sender) || petWin });
});

function showWindow() {
  if (!win) return;
  if (win.isMinimized()) win.restore();
  if (!win.isVisible()) win.show();
  win.focus();
}

// ── Single instance lock ──
const gotLock = app.requestSingleInstanceLock();
if (!gotLock) {
  // Another instance is already running, focus its window
  app.quit();
} else {
  app.on('second-instance', () => {
    showWindow();
  });
}

// ── Helper: auto-login via admin credentials (only works while default password is unchanged) ──
async function autoLogin() {
  authToken = null;
  try {
    const body = JSON.stringify({ username: 'admin', password: 'xcl1989' });
    const token = await new Promise((resolve, reject) => {
      const req = http.request(`${BACKEND_URL}/api/auth/login`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(body) },
      }, (res) => {
        let data = '';
        res.on('data', (c) => (data += c));
        res.on('end', () => {
          if (res.statusCode !== 200) {
            return reject(new Error(`HTTP ${res.statusCode}`));
          }
          try {
            const parsed = JSON.parse(data);
            if (typeof parsed?.access_token === 'string' && parsed.access_token.trim()) {
              resolve(parsed.access_token);
            } else {
              reject(new Error('Missing access_token'));
            }
          } catch (e) {
            reject(e);
          }
        });
      });
      req.on('error', reject);
      req.write(body);
      req.end();
    });
    authToken = token;
    primeRendererAuth(win);
    log('Auto-login done');
  } catch (e) {
    authToken = null;
    log(`Auto-login skipped: ${e.message}`);
  }
}

// ── Clear browser cache to prevent stale assets after update ──
function clearBrowserCache() {
  const dataPath = app.getPath('userData');
  const cacheDirs = ['Cache', 'Code Cache', 'GPUCache'];
  for (const dir of cacheDirs) {
    const p = path.join(dataPath, dir);
    if (fs.existsSync(p)) {
      try { fs.rmSync(p, { recursive: true, force: true }); log(`Cleared cache: ${dir}`); } catch {}
    }
  }
}

// ── App lifecycle ──
let voiceHud;
let stopVoice = () => {};
let stopMeeting = () => Promise.resolve();
app.whenReady().then(async () => {
  if (isMac) {
    voiceHud = require('./voice-hud').createHud({
      BrowserWindow, ipcMain, screen: require('electron').screen,
      showWindow: sid => {
        showWindow();
        if (sid && win && !win.isDestroyed()) win.webContents.send('open-session', sid);
      },
      control: (action, id, key, text) => {
        cancelNavigation();
        const wc = win?.webContents;
        if (wc && !wc.isDestroyed() && wc.getURL().startsWith(BACKEND_URL + '/')) {
          wc.send('voice-state', { event: action, interrupt: id, id: key, text });
        }
      },
    });
    stopVoice = require('./voice-bridge').installVoiceBridge({
      hud: voiceHud, invalidate: () => cancelNavigation(),
      ipcMain, getWindow: () => win, origin: BACKEND_URL,
      powerMonitor: require('electron').powerMonitor,
      status: refreshVoiceMenu, log,
      ask: async startup => {
        const automatic = startup && autoPermit && voiceOnline;
        autoPermit = false;
        if (!automatic) {
          const { response } = await dialog.showMessageBox(win, {
            type: 'question', buttons: ['取消', '开启语音助手'], defaultId: 0, cancelId: 0,
            message: '开启全局语音助手？',
            detail: '首次可能下载 Apple 中文听写资源。按住右 Option 才录音，松开提交，Esc 取消。外部任务会附带应用标识、进程和窗口编号，并可能操作目标窗口。音频在本机处理。',
          });
          if (response !== 1) return false;
        }
        if (!await require('electron').systemPreferences.askForMediaAccess('microphone')) {
          throw Error('请在系统设置 → 隐私与安全性 → 麦克风中允许 CrabAgent');
        }
        if (!automatic) require('./voice-asr').firstUse();
        return true;
      },
      launch: () => {
        if (!macosHelperAvailable()) throw Error('未找到 Mac 语音组件');
        return spawn(MACOS_HELPER_PATH, ['--voice','--local-refine'], { stdio: ['pipe','pipe','ignore'] });
      },
    });
    installVoiceStartup();
    stopMeeting = require('./meeting-bridge').installMeetingBridge({
      ipcMain,
      getWindow: () => win,
      origin: BACKEND_URL,
      powerMonitor: require('electron').powerMonitor,
      log,
      beforeStart: () => { stopVoice(); },
      getAsrStatus: () => {
        const asr = require('./voice-asr');
        const m = asr.mode();
        return { mode: m, ready: m !== 'apple' && asr.available(m) };
      },
      getPermissions: async () => {
        const { systemPreferences } = require('electron');
        const mic = typeof systemPreferences.getMediaAccessStatus === 'function'
          ? systemPreferences.getMediaAccessStatus('microphone')
          : 'unknown';
        const screen = typeof systemPreferences.getMediaAccessStatus === 'function'
          ? systemPreferences.getMediaAccessStatus('screen') === 'granted'
          : false;
        return { helperAvailable: macosHelperAvailable(), microphone: mic, screenRecording: screen };
      },
      openSettings: async (kind) => {
        const map = {
          microphone: 'x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone',
          screenRecording: 'x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture',
        };
        const target = map[kind];
        if (!target) return false;
        await shell.openExternal(target);
        return true;
      },
      launch: ({ mic, sys, audioOut }) => {
        if (!macosHelperAvailable()) throw Error('未找到 Mac 音频采集组件');
        const args = ['--meeting', `--mic=${mic ? '1' : '0'}`, `--sys=${sys ? '1' : '0'}`];
        if (audioOut) args.push(`--audio-out=${audioOut}`);
        return spawn(MACOS_HELPER_PATH, args, { stdio: ['pipe', 'pipe', 'ignore'] });
      },
    });
    const { powerMonitor } = require('electron');
    if (powerMonitor) {
      powerMonitor.on('lock-screen', () => {
        if (curtainState.active) {
          curtainState.active = false;
          curtainState.trippedReason = 'system_lock';
          clearCurtainHostTimers();
          broadcastCurtainState();
        }
      });
      powerMonitor.on('suspend', () => {
        if (curtainState.active) {
          curtainState.active = false;
          curtainState.trippedReason = 'system_suspend';
          clearCurtainHostTimers();
          broadcastCurtainState();
        }
      });
      powerMonitor.on('unlock-screen', () => {
        if (win && !win.isDestroyed()) {
          try { win.webContents.send('macos-screen-unlocked', { ts: Date.now() }); } catch {}
        }
      });
    }
    app.on('before-quit', () => {
      if (curtainState.active) {
        clearCurtainHostTimers();
        curtainState.active = false;
      }
      require('./voice-asr').cancel();
      stopVoice();
      void stopMeeting();
    });
  }
  rotateLogIfNeeded();
  log(`Desktop startup: port=${PORT}`);
  await startCollaborationBridge();

  // Clear browser cache on each launch (prevents stale JS/CSS after updates)
  clearBrowserCache();

  // Show window immediately (blank until backend is ready)
  createAppMenu();
  createWindow();
  createTray();

  // Show the window before readiness checks; never attach to an unrelated server.
  await checkBackendPort(PORT);
  await startBackend();
  log('Waiting for backend...');
  await waitForServer();
  log('Backend ready!');

  // Auto-login, then load the real SPA (replaces loading screen)
  await autoLogin();
  if (win) {
    primeRendererAuth(win);
    win.loadURL(process.env.CRAB_APP_ROUTE || BACKEND_URL);
  }
  createPetWindow();

  // macOS: re-show window on dock click
  app.on('activate', () => {
    if (win === null) {
      createWindow();
    } else {
      showWindow();
    }
  });
}).catch((e) => {
  log(`Error: ${e.message}`);
  const detail = e.code === 'EADDRINUSE'
    ? `端口 ${PORT} 正被其他服务使用。为保护正在运行的任务，未关闭该服务。请先退出占用端口的服务，再启动桌面端。`
    : `启动失败：${e.message}\n日志：${LOG_PATH}`;
  dialog.showErrorBox('CrabAgent 启动失败', detail);
  forceQuit = true;
  app.quit();
});

app.on('window-all-closed', () => {
  // Don't quit on window close (we hide to tray)
  // Only quit when forceQuit is set
});

let backendStopped = false;
app.on('before-quit', (event) => {
  cancelMacosGameHold();
  stopMacosHelperDaemon();
  saveWindowState({ sync: true });
  flushLogBufferSync();
  forceQuit = true;
  if (backendStopped || !python) return;
  event.preventDefault();
  if (backendStop) return;
  collaborationBridge?.close();
  collaborationNetworkProxy?.close();
  killBackend().finally(() => {
    flushLogBufferSync();
    backendStopped = true;
    app.quit();
  });
});
