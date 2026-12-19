const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const Module = require('node:module');
const {download} = require('../voice-install');
function temp(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(),'voice-test-'));
  t.after(()=>fs.rmSync(dir,{recursive:true,force:true}));
  return dir;
}
test('complete part is verified before publication; bad part never becomes active',async t=>{
  const dest=path.join(temp(t),'weights');
  const hash=require('node:crypto').createHash('sha256').update('abc').digest('hex');
  fs.writeFileSync(dest+'.part','bad');
  await assert.rejects(download('',dest,3,hash),/校验失败/);
  assert.equal(fs.existsSync(dest),false);
  fs.writeFileSync(dest+'.part','abc');
  await download('',dest,3,hash);
  assert.equal(fs.readFileSync(dest,'utf8'),'abc');
});
test('first manual use defaults to Apple, remembers skip; tray offers explicit retry',async t=>{
  const home=temp(t), calls=[];
  const original=Module._load;
  const fake={showMessageBox:async opts=>{calls.push(opts);return {response:0};}};
  t.mock.method(Module,'_load',function(name,...args){
    if(name==='electron')return {dialog:fake};
    return original.call(this,name,...args);
  });
  const file=require.resolve('../voice-asr');
  const vm=require('node:vm');
  const mod={exports:{}};
  vm.runInNewContext(fs.readFileSync(file,'utf8'),{module:mod,__dirname:path.dirname(file),
    process:{platform:'darwin',arch:'arm64'},require:name=>name==='node:os'?{homedir:()=>home}:Module.createRequire(file)(name)});
  const asr=mod.exports;
  asr.firstUse();asr.firstUse();await new Promise(setImmediate);asr.firstUse();
  assert.equal(calls.length,1);assert.equal(calls[0].defaultId,0);assert.equal(asr.mode(),'apple');
  assert.equal(fs.readFileSync(path.join(home,'.crabagent/asr/mode'),'utf8'),'apple');
  await asr.menu()[0].click();assert.equal(calls.length,2);assert.match(calls[1].buttons[1],/1.61 GB/);
});
test('switch mirror on failure, but not on explicit cancellation',async()=>{
  const {fromMirrors}=require('../voice-install');
  const c=new AbortController(), calls=[];
  const sources=['ModelScope','Hugging Face'];
  assert.equal(await fromMirrors(sources,c.signal,async s=>{calls.push(s);if(s===sources[0])throw Error('timeout');}),sources[1]);
  assert.deepEqual(calls,sources);
  calls.length=0;
  await assert.rejects(fromMirrors(sources,c.signal,async s=>{calls.push(s);c.abort();throw Error('stop');}),{name:'AbortError'});
  assert.deepEqual(calls,[sources[0]]);
});
test('resumed bytes are not counted as download speed',()=>{
  const sample=require('../voice-install').meter(10000,5000,0);
  assert.deepEqual(sample(6000,1000),{completed:6000,total:10000,speed:1000,eta:4});
  assert.equal(sample(6000,2000).eta,null);
});
test('reject arbitrary renderer model identifiers',async()=>{
  const {manage}=require('../voice-asr');
  await assert.rejects(manage('select','../../bad'));
  await assert.rejects(manage('repair','constructor'));
});
