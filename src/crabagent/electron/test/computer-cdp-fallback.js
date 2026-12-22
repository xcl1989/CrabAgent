// Run from repository root:
//   CRAB_APP_USER_DATA_DIR=/tmp/crab-cdp-fallback-profile src/crabagent/electron/node_modules/.bin/electron src/crabagent/electron/test/computer-cdp-fallback.js
// Verifies that collaboration browser computer_observe automatically falls back to
// CDP Page.captureScreenshot when Electron's capturePage() returns an empty image
// or throws (matching macOS lock-screen / display-sleep GPU compositor suspension).
const { app, BrowserWindow, nativeImage } = require('electron');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const http = require('node:http');
const path = require('node:path');
const vm = require('node:vm');

const html = `<!doctype html><meta charset="utf-8"><style>
  body { margin: 0; background: #1e293b; color: #f8fafc; font: 24px sans-serif; padding: 32px; }
  button { padding: 12px 24px; font-size: 18px; }
</style><h1>CrabAgent CDP Fallback Test</h1><button id="ok">Continue</button>`;

async function run() {
  const server = http.createServer((req, res) => {
    res.setHeader('Content-Type', 'text/html');
    res.end(html);
  });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const url = `http://127.0.0.1:${server.address().port}/`;

  const main = fs.readFileSync(path.join(__dirname, '../main.js'), 'utf8');
  const prelude = main
    .slice(0, main.indexOf('// ── Window state persistence ──'))
    .replace("const COLLABORATION_START_URL = 'https://www.google.com/';", `const COLLABORATION_START_URL = '${url}';`);
  const mainRequire = (n) => (n.startsWith('./') ? require(path.join(__dirname, '..', n)) : require(n));
  const logs = [];
  const sandbox = {
    require: mainRequire,
    process,
    console,
    Buffer,
    URL,
    AbortController,
    performance,
    setTimeout,
    clearTimeout,
    __dirname: path.join(__dirname, '..'),
    log: (m) => logs.push(String(m)),
    window: null,
  };
  vm.createContext(sandbox);
  vm.runInContext(
    prelude +
      `\nlocalPreviewPolicy.grant('${url}');` +
      '\nthis.bridge = handleCollaborationBridge; this.setWindow = (v) => { win = v; };',
    sandbox,
  );

  const window = new BrowserWindow({
    width: 1200,
    height: 800,
    show: false,
    webPreferences: { sandbox: true, backgroundThrottling: false, paintWhenInitiallyHidden: true },
  });
  sandbox.setWindow(window);
  const bridge = sandbox.bridge;
  const view = sandbox.ensureCollaborationView();
  await sandbox.ensureCollaborationNetworkProxy(view.webContents.session);
  await view.webContents.loadURL(url);
  await new Promise((r) => setTimeout(r, 300));

  const originalCapturePage = view.webContents.capturePage.bind(view.webContents);

  // 1. Simulate lock-screen empty NativeImage from capturePage() -> must fall back to CDP.
  view.webContents.capturePage = async () => nativeImage.createEmpty();
  const emptyFallback = await bridge('computer_observe', {});
  assert.match(emptyFallback.data_url, /^data:image\/jpeg;base64,[A-Za-z0-9+/=]+$/);
  assert.ok(emptyFallback.screenshot.width > 0 && emptyFallback.screenshot.height > 0);
  assert.equal(view.webContents.debugger.isAttached(), false, 'CDP debugger must detach after fallback');
  assert.ok(
    logs.some((line) => line.includes('capturePage returned empty image; falling back to CDP')),
    'expected empty-image fallback log',
  );

  // 2. Simulate capturePage() error -> must also fall back to CDP cleanly.
  view.webContents.capturePage = async () => {
    throw new Error('simulated display sleep error');
  };
  const errFallback = await bridge('computer_observe', {});
  assert.match(errFallback.data_url, /^data:image\/jpeg;base64,[A-Za-z0-9+/=]+$/);
  assert.ok(errFallback.screenshot.width > 0 && errFallback.screenshot.height > 0);
  assert.equal(view.webContents.debugger.isAttached(), false, 'CDP debugger must detach after error fallback');
  assert.ok(
    logs.some((line) => line.includes('simulated display sleep error') && line.includes('falling back to CDP')),
    'expected error fallback log',
  );

  // 3. Restore original capturePage() and confirm normal path still works.
  view.webContents.capturePage = originalCapturePage;
  const normal = await bridge('computer_observe', {});
  assert.match(normal.data_url, /^data:image\/jpeg;base64,[A-Za-z0-9+/=]+$/);
  assert.ok(normal.screenshot.width > 0 && normal.screenshot.height > 0);

  server.close();
  console.log('PASS computer-cdp-fallback', {
    emptyFallbackSize: emptyFallback.screenshot,
    errFallbackSize: errFallback.screenshot,
    normalSize: normal.screenshot,
  });
  app.exit(0);
}

app.whenReady().then(run).catch((e) => {
  console.error(e);
  app.exit(1);
});
