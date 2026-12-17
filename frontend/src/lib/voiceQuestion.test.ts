import {it,expect,vi} from 'vitest';
import {spokenAnswer} from './voiceQuestion';
import {voiceRun} from './voiceRun';
import type {Feedback} from './voiceFeedback';
const q = {key:'a',question:'格式？',multiple:true,options:['Excel','Word','PPT'],recommended:'Word'};
it('interprets complete choices but preserves free speech',()=>{
  for (const [s,result] of [['选二','Word'],['第二个。','Word'],['按推荐的','Word'],['最后一个','PPT'],['第一和第三','Excel, PPT'],['除了第二个，其他都要','Excel, PPT'],['全选','Excel, Word, PPT'],['就按推荐的办，不过包含去年','就按推荐的办，不过包含去年']]) expect(spokenAnswer(q,s)).toBe(result);
  expect(spokenAnswer(q,'第五个')).toBeUndefined();
  expect(spokenAnswer({...q,multiple:false},'第一和第三')).toBeUndefined();
  expect(spokenAnswer({...q,options:[]},'第二个')).toBe('第二个');
});
function fixture(){
  const frames:Feedback[]=[];
  const control=vi.fn(async()=>({status:'running'}));
  const submit=vi.fn(async(_key:string,_value:string)=>true);
  const r=voiceRun('clip','任务',f=>frames.push(f),control,submit);
  r.ready();
  const ask=(key:string)=>r.event({type:'user_input_request',data:{...q,input_id:key}});
  return {r,ask,control,submit,last:()=>frames[frames.length-1]};
}
it('routes speech to the original question, never to amendments',async()=>{
  const {r,ask,control,submit,last}=fixture(); ask('a');
  await r.interrupt('hold'); await r.interrupt('cancel');
  expect(last().busy).toBe(false);
  await r.interrupt('hold'); await r.interrupt('final','第二个');
  expect(submit).toHaveBeenCalledWith('a','Word'); expect(control).not.toHaveBeenCalled();
  ask('a'); expect(last().question).toBeUndefined();
});
it('ignores stale clicks and late speech after another surface answers',async()=>{
  const {r,ask,submit,last}=fixture(); ask('a'); ask('b'); await r.interrupt('hold');
  r.event({type:'request_resolved',data:{request_key:'a'}});
  await r.interrupt('final','第一'); await r.interrupt('answer','Word','a');
  expect(last().question?.key).toBe('b'); expect(submit).not.toHaveBeenCalled();
  submit.mockResolvedValueOnce(false);
  await Promise.all([r.interrupt('answer','Word','b'),r.interrupt('answer','Word','b')]);
  expect(submit).toHaveBeenCalledTimes(1); expect(last().busy).toBe(false);
  await r.interrupt('answer','PPT','b'); expect(last().question).toBeUndefined();
});
it('never converts permission prompts into questions',async()=>{
  const {r,submit,last}=fixture(); r.event({type:'tool_confirm_request',data:{}});
  await r.interrupt('answer','允许','a'); expect(submit).not.toHaveBeenCalled(); expect(last().phase).toBe('等待授权');
});
