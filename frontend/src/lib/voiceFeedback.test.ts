import { expect, it } from 'vitest';
import { voiceFeedback, type Feedback } from './voiceFeedback';

it('only forwards display text and the current tool summary, then stops', () => {
  const frames: Feedback[] = [];
  const emit = voiceFeedback('one', '打开报表', f => frames.push(f));
  const push = (type: string, data = {}) => emit({ type, data });
  push('thinking_delta', {text:'private'});
  push('tool_call', {name:'macos_observe', arguments:{summary:'读取窗口', other:'private'}});
  push('tool_result', {result:'private'});
  push('iteration_start');
  expect(frames[frames.length - 1]?.text).toBe('读取窗口');
  push('tool_confirm_request');
  expect(frames[frames.length - 1]?.phase).toBe('等待授权');
  push('text_delta', {text:'已'}); push('text_delta', {text:'打开'});
  expect(frames[frames.length - 1]?.text).toBe('已打开');
  push('text_done', {text:'已打开'}); push('agent_end');
  push('text_delta', {text:'private'});
  expect(frames[frames.length - 1]).toMatchObject({id:'one', done:true, text:'已打开'});
  expect(JSON.stringify(frames)).not.toContain('private');
});

it('does not turn errors or cancellations into successful results', () => {
  for (const type of ['agent_error','send_failed','agent_end']) {
    const frames: Feedback[] = [];
    const emit = voiceFeedback('two','请求', f => frames.push(f));
    emit({type:'agent_end',data:{replay:true}});
    emit({type,data:{cancelled:true}});
    emit({type:'agent_end',data:{}});
    expect(frames).toHaveLength(2);
    expect(frames[1].done).toBe(true);
    expect(frames[1].phase).not.toBe('本轮结束');
  }
});
