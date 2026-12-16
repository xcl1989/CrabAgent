import {it,expect} from 'vitest';
import {voiceRun} from './voiceRun';
import type {Feedback} from './voiceFeedback';

it('serializes immediate interruption, cancel and amendments on the original clip', async () => {
  const calls:string[] = [], frames:Feedback[] = [];
  const run = voiceRun('original','查看报表', f=>frames.push(f), async action=>{
    calls.push(action);
    return {status: action==='hold'?'listening':action==='speech'?'amended':'running'};
  });
  const hold = run.interrupt('hold');
  expect(calls).toEqual([]);
  run.ready(); await hold;
  run.event({type:'thinking_delta',data:{}});
  expect(frames[frames.length-1].paused).toBe(true);
  await run.interrupt('cancel');
  run.interrupt('hold'); await run.interrupt('final','不对，是第二个');
  expect(frames[frames.length-1].phase).toBe('已接收插话');
  run.event({type:'agent_end',data:{}}); await run.interrupt('stop');
  expect(calls).toEqual(['hold','cancel','hold','speech']);
  expect(frames.every(f=>f.id==='original')).toBe(true);
});

it('stop overtakes a blocked hold and ignores its late response', async () => {
  const frames:Feedback[] = [];
  let finish!: (v:{status:string}) => void;
  const stuck = new Promise<{status:string}>(r => { finish = r; });
  const calls:string[] = [];
  const run = voiceRun('one','报表', f => frames.push(f), async action => {
    calls.push(action);
    return action === 'hold' ? stuck : {status:'aborted'};
  });
  run.ready();
  const holding = run.interrupt('hold');
  await Promise.resolve();
  await run.interrupt('stop');
  finish({status:'listening'}); await holding;
  expect(calls).toEqual(['hold','stop']);
  expect(frames[frames.length-1]).toMatchObject({phase:'终止请求已接收',done:false});
  run.event({type:'agent_end',data:{cancelled:true}});
  expect(frames[frames.length-1]).toMatchObject({phase:'已停止',done:true});
});
