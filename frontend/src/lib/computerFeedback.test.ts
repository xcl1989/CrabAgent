import { expect, it } from 'vitest';
import { computerFeedback, type ComputerFrame } from './computerFeedback';

it('starts only on live Mac calls and forwards safe progress and final text', () => {
  const frames: ComputerFrame[] = [];
  const hud = computerFeedback('0123456789abcdef', f => frames.push(f));
  const push = (type:string, data = {}) => hud.push({type,data});
  push('tool_call',{name:'macos_click',replay:true});
  push('tool_call',{name:'computer_observe'});
  push('text_done',{text:'private'});
  expect(frames).toHaveLength(0);
  push('tool_call',{name:'macos_type',arguments:{summary:'填写表格',text:'private'}});
  push('tool_result',{result:'private'});
  push('thinking_delta',{text:'private'});
  push('text_delta',{text:'已填写'});
  push('agent_end');
  hud.close();
  push('text_delta',{text:'private'});
  expect(frames.filter(f => f.start)).toHaveLength(1);
  expect(frames[0]).toMatchObject({text:'填写表格',sessionId:'0123456789abcdef'});
  expect(frames[frames.length - 1]).toMatchObject({done:true,text:'已填写'});
  expect(JSON.stringify(frames)).not.toContain('private');
});

it('dismisses an interrupted stream and gives the next run a distinct identity', () => {
  const frames: ComputerFrame[] = [];
  const hud = computerFeedback('0123456789abcdef', f => frames.push(f));
  const start = () => hud.push({type:'tool_call',data:{name:'macos_windows'}});
  start(); hud.close(); hud.push({type:'agent_end',data:{}}); start();
  expect(frames[1]).toMatchObject({dismiss:true,id:frames[0].id});
  expect(frames[2].id).not.toBe(frames[0].id);
});
