const { test } = require('node:test');
const assert = require('node:assert/strict');
const { EventEmitter } = require('node:events');
const { PassThrough } = require('node:stream');
const { installVoiceBridge } = require('../voice-bridge');
function fixture() {
  const power = new EventEmitter(), sent = [], kids = [];
  const origin = 'http://127.0.0.1:5210';
  const wc = { isDestroyed: () => false, getURL: () => origin+'/', mainFrame:{}, send: (_, msg) => sent.push(msg) };
  let toggle;
  installVoiceBridge({ ipcMain: { handle: (_, cb) => { toggle = cb; } }, powerMonitor: power, origin,
    getWindow: () => ({ webContents: wc }), ask: async () => true,
    launch: () => { const child = Object.assign(new EventEmitter(), { stdout: new PassThrough(), kill() { this.dead = true; } }); kids.push(child); return child; } });
  return { power, kids, sent, toggle, frame: { sender: wc, senderFrame: wc.mainFrame } };
}
test('UTF-8 split and lock: kill and ignore late data', async () => {
  const { toggle, frame, kids, power, sent } = fixture();
  await toggle(frame, true);
  const line = Buffer.from('{"event":"final","text":"中文"}\n');
  for (const byte of line) kids[0].stdout.write(Buffer.from([byte]));
  power.emit('lock-screen'); kids[0].stdout.write(line);
  assert.equal(kids[0].dead, true);
  assert.deepEqual(sent, [{ event:'final', text:'中文' }, { event:'off', text:'' }]);
});
test('reject subframes; cancellation wins against delayed consent', async () => {
  const { toggle, frame, kids } = fixture();
  await assert.rejects(toggle({ ...frame, senderFrame: {} }, true));
  const enabling = toggle(frame, true);
  await toggle(frame, false); await enabling;
  assert.equal(kids.length, 0);
});
test('only the original window and current external voice clip can update the HUD', async () => {
  const ipcMain = new EventEmitter(), powerMonitor = new EventEmitter(), frames = [], throttling = [];
  let toggle;
  ipcMain.handle = (_, cb) => { toggle = cb; };
  const origin = 'http://127.0.0.1:5210';
  const wc = { mainFrame:{}, getURL: () => origin+'/', isDestroyed: () => false, send() {},
    setBackgroundThrottling: flag => throttling.push(flag) };
  const child = Object.assign(new EventEmitter(), { stdout:new PassThrough(), kill() {} });
  const event = { sender:wc, senderFrame:wc.mainFrame };
  installVoiceBridge({ ipcMain, getWindow: () => ({webContents:wc}), origin, powerMonitor,
    launch: () => child, ask: async () => true, hud:{update: f => frames.push(f.id), close: () => frames.push('closed')} });
  await toggle(event, true);
  const send = (id, done = false) => ipcMain.emit('voice-feedback', event, {id,done});
  send('other');
  child.stdout.write('{"event":"final","id":"one","target":{"pid":42}}\n');
  ipcMain.emit('voice-feedback', {...event,senderFrame:{}}, {id:'one'});
  send('old'); send('one');
  const received = [];
  wc.send = (_, msg) => received.push(msg);
  for (const event of ['hold','start','final']) {
    child.stdout.write(JSON.stringify({event, id:'two',target:{pid:42}})+'\n');
  }
  assert.deepEqual(received.map(m => m.interrupt), ['one','one','one']);
  send('two'); send('one',true); send('one');
  powerMonitor.emit('lock-screen'); send('one');
  assert.deepEqual(frames,['one','one','closed']);
  assert.deepEqual(throttling,[false,true]);
});

test('chat HUD requires a trusted Mac start, strips voice features and yields to voice', async () => {
  const ipcMain = new EventEmitter(), powerMonitor = new EventEmitter(), frames = [];
  const origin = 'http://127.0.0.1:5210';
  const wc = {mainFrame:{}, getURL:()=>origin+'/', isDestroyed:()=>false, send(){}, setBackgroundThrottling(){}};
  const event = {sender:wc,senderFrame:wc.mainFrame};
  const child = Object.assign(new EventEmitter(), {stdout:new PassThrough(),kill(){}});
  let toggle;
  ipcMain.handle = (_, cb) => { toggle = cb; };
  installVoiceBridge({ipcMain,powerMonitor,origin,getWindow:()=>({webContents:wc}),ask:async()=>true,
    launch:()=>child,hud:{update:f=>frames.push(f),close:()=>frames.push('closed')}});
  const frame = {id:require('node:crypto').randomUUID(),sessionId:'abcdef0123456789',tool:'macos_click',
    prefs:{result:true},question:{key:'not-allowed'}};
  const send = (extra={}, e=event) => ipcMain.emit('computer-feedback',e,{...frame,...extra});
  send(); send({start:true},{...event,senderFrame:{}}); send({start:true,tool:'bash'});
  assert.equal(frames.length,0);
  send({start:true}); send({sessionId:'1111111111111111'});
  assert.equal(frames.length,1); assert.equal(frames[0].chat,true);
  assert.equal(frames[0].prefs,undefined); assert.equal(frames[0].question,undefined);
  powerMonitor.emit('lock-screen'); send(); assert.equal(frames.at(-1),'closed');
  send({start:true}); await toggle(event,true);
  child.stdout.write('{"event":"final","id":"clip","target":{"pid":42}}\n');
  ipcMain.emit('voice-feedback',event,{id:'clip'}); send({start:true});
  ipcMain.emit('voice-feedback',event,{id:'clip',done:true}); send({done:true});
  assert.deepEqual(frames.slice(3),[{id:'clip'},{id:'clip',done:true}]);
});
