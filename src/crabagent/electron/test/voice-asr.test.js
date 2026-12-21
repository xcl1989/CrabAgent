const {test} = require('node:test');
const assert = require('node:assert/strict');
const {EventEmitter} = require('node:events');
const {PassThrough} = require('node:stream');
const {createRefiner} = require('../voice-asr');
function setup(mode='precise') {
  const replies=[], kids=[];
  const r=createRefiner((id,text)=>replies.push([id,text]),()=>{
    const p=Object.assign(new EventEmitter(), {stdin:new PassThrough(),stdout:new PassThrough(),kill(){this.dead=true;}});
    kids.push(p);return p;
  },()=>mode);
  return {r,kids,replies};
}
test('Apple-only skips worker; malformed audio uses fallback',()=>{
  const {r,kids,replies}=setup('apple');r.start('a');r.refine({id:'a',pcm:'AA=='});
  assert.equal(kids.length,0);assert.deepEqual(replies,[['a','']]);r.close();
});
test('late or duplicate results cannot replace another clip',()=>{
  const {r,kids,replies}=setup();r.start('a');r.refine({id:'a',pcm:'AA=='});r.end('a');
  assert.ok(kids[0].dead);r.start('b');r.refine({id:'b',pcm:'AA=='});
  kids[0].stdout.write('{"id":"a","text":"old"}\n');
  for (const id of ['a','b','b']) kids[1].stdout.write(JSON.stringify({id,text:'ok'})+'\n');
  assert.deepEqual(replies,[['a',''],['b','ok']]);r.close();
});
test('worker exit falls back once and next clip restarts it',()=>{
  const {r,kids,replies}=setup();r.start('a');r.refine({id:'a',pcm:'AA=='});
  kids[0].emit('close');r.start('b');assert.equal(kids.length,2);
  assert.deepEqual(replies,[['a','']]);r.close();
});

test('native choice wins over a late Qwen success, cold then warm, no transcript in diagnostics',()=>{
  const {r,kids}=setup();r.start('a');
  kids[0].stdout.write('{"ready":true}\n');
  r.refine({id:'a',pcm:'AAAA'});
  kids[0].stdout.write('{"id":"a","text":"private"}\n');
  assert.deepEqual(r.diagnostic({id:'a',asr:'native_timeout',asrMs:3701}),
    {engine:'apple',selected:'precise',reason:'native_timeout',cold:true,ms:3701});
  r.end('a');r.start('b');
  assert.equal(r.diagnostic({id:'a'}),undefined);
  r.refine({id:'b',pcm:'AAAA'});
  kids[0].stdout.write('{"id":"b","text":"private"}\n');
  const d=r.diagnostic({id:'b',asr:'qwen',asrMs:408,text:'private'});
  assert.deepEqual(d,{engine:'precise',selected:'precise',reason:null,cold:false,ms:408});
  assert.equal(require('../voice-asr').asrLabel(d),'Qwen 1.7B · 408 ms'); r.close();
});
test('diagnostics distinguish startup failure, model load timeout and inference timeout',async()=>{
  for (const reason of ['startup_error','load_timeout','timeout']) {
    const p=Object.assign(new EventEmitter(),{stdin:new PassThrough(),stdout:new PassThrough(),kill(){}});
    const r=createRefiner(()=>{},()=>p,()=>'light',10000,5);
    r.start('a');
    if(reason==='startup_error') p.emit('error',new Error('private'));
    if(reason==='timeout') p.stdout.write('{"ready":true}\n');
    r.refine({id:'a',pcm:'AAAA'});
    await new Promise(resolve=>setTimeout(resolve,20));
    assert.equal(r.diagnostic({id:'a',asr:'apple'}).reason,reason);r.close();
  }
});

test('packaged worker path is a real file outside Electron virtual ASAR',()=>{
  const {workerPath}=require('../voice-asr');
  const path=require('node:path');
  for (const dir of ['app.asar','app.asar.unpacked','electron']) {
    const base=path.join('Resources',dir);
    assert.equal(workerPath(base),path.join(dir==='app.asar' ? base+'.unpacked' : base,'voice_asr.py'));
  }
});
