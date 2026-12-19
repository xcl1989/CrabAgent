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
