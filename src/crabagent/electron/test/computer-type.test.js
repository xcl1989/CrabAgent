'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const source = require('node:fs').readFileSync(require.resolve('../main.js'), 'utf8');
const bridge = source.slice(source.indexOf('function isSensitiveInput('), source.indexOf('async function startCollaborationBridge('));

// Run the actual bridge and its renderer scripts without opening an Electron window.
function setup({ ignore = false, focus = true, type = 'text' } = {}) {
  const document = {};
  const el = { type, isConnected: true, tagName: 'INPUT', id: 'nickname', name: '', value: 'old',
    getAttribute() {}, closest() {}, matches: selector => selector !== ':disabled',
    focus() { if (focus) document.activeElement = this; }, getRootNode: () => document, select() {} };
  const location = { href: 'https://example.test/' };
  const window = { __crabCollabElements: new Map([[1, { el }]]) };
  const webContents = {
    getURL: () => location.href,
    async executeJavaScript(script) { return vm.runInNewContext(script, { document, location, window }); },
    async insertText(text) { await Promise.resolve(); if (!ignore) el.value = text; },
    delete() { el.value = ''; },
  };
  const run = vm.runInNewContext(bridge + '\nhandleCollaborationBridge', {
    ensureCollaborationView: () => ({ webContents }), collaborationStopped: false,
    requireCurrentPageVersion() {}, comparableUrl: url => url, COLLAB_MAX_ELEMENTS: 50,
    collaborationObservation: { elements: new Map([[1, `INPUT|${type}|nickname||`]]) },
    collaborationPending: new Map(), collaborationPageVersion: 1, collaborationAiDispatching: false,
  });
  return text => run('type', { index: 1, text });
}

test('awaits insertion and verifies replacement or clearing without echoing values', async () => {
  for (const text of ['新名字', '']) {
    const result = await setup()(text);
    assert.equal(result.verified, true);
    assert.equal(JSON.stringify(result).includes('新名字'), false);
  }
});
test('ignored input is not reported as typed', async () => {
  assert.equal((await setup({ ignore: true })('nickname')).status, 'failed');
});
test('focus loss, sensitive fields and missing text reject before insertion', async () => {
  await assert.rejects(setup({ focus: false })('name'), /FOCUS_LOST/);
  await assert.rejects(setup({ type: 'password' })('name'), /SENSITIVE_INPUT/);
  await assert.rejects(setup()(), /Missing input text/);
});

test('quiet wait disconnects for stable and continuously changing pages', async () => {
  const wait = vm.runInNewContext(bridge + '\nwaitForCollaborationQuiet', { setTimeout, clearTimeout });
  for (const busy of [false, true]) {
    let now = 0, notify, disconnected = false;
    const renderer = {
      document: { readyState: 'complete' }, performance: { now: () => now },
      MutationObserver: class {
        constructor(callback) { notify = callback; }
        observe() {}
        disconnect() { disconnected = true; }
      },
      setTimeout(fn, ms) { now += ms; if (busy) notify(); fn(); },
    };
    assert.equal(await wait({ executeJavaScript: script => vm.runInNewContext(script, renderer) }), !busy);
    assert.ok(disconnected);
    assert.equal(now, busy ? 800 : 150);
  }
});

test('auto prefers labeled DOM but keeps visual surfaces, unclear dialogs and legacy screenshots', () => {
  const prefer = vm.runInNewContext(bridge + '\npreferBrowserDom');
  const snapshot = { elements: [{ tag: 'input', accessible: 'Name', in_viewport: true }] };
  assert.equal(prefer(snapshot, 'auto'), true);
  assert.equal(prefer(snapshot), false);
  assert.equal(prefer({ ...snapshot, visible_dialogs: 1 }, 'auto'), false);
  assert.equal(prefer({ ...snapshot, visual_surface: true }, 'auto'), false);
  assert.equal(prefer({ ...snapshot, dom_settled: false }, 'auto'), false);
  assert.equal(prefer(snapshot, 'visual'), false);
});

test('screenshot crops scale viewport coordinates and reject out-of-bounds regions', () => {
  const crop = vm.runInNewContext(bridge + '\nbrowserCrop');
  const view = { width: 640, height: 400 }, size = { width: 1280, height: 800 };
  const region = { x: 10, y: 15, width: 50, height: 40 };
  assert.deepEqual({ ...crop(region, view, size) }, { x: 20, y: 30, width: 100, height: 80 });
  assert.throws(() => crop({ ...region, x: 610 }, view, size), /INVALID_REGION/);
});
