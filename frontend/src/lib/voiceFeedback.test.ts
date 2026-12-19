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

it('formats ACP macOS MCP calls and offloaded screenshot reads into friendly Chinese HUD labels', () => {
  const frames: Feedback[] = [];
  const emit = voiceFeedback('three', '看一下回款数据', f => frames.push(f));
  emit({
    type: 'tool_call',
    data: {
      name: 'other:Run mcp_crab-macos_macos_act',
      arguments: { toolSummary: '点击回款报表', coord_space: 'window' },
    },
  });
  expect(frames[frames.length - 1]).toMatchObject({ phase: '调用工具', tool: '操作应用窗口', text: '点击回款报表' });

  emit({
    type: 'tool_call',
    data: {
      name: 'read:File ../../../.gemini/antigravity-cli/brain/abc/.system_generated/steps/29/media_0.jpg',
      arguments: { Path: '/Users/x/.gemini/antigravity-cli/brain/abc/.system_generated/steps/29/media_0.jpg' },
    },
  });
  expect(frames[frames.length - 1]).toMatchObject({ phase: '调用工具', tool: '查看截图', text: '正在查看窗口截图' });

  emit({
    type: 'tool_call',
    data: {
      name: 'other:Run mcp_crab-macos_macos_annotate',
      arguments: {},
    },
  });
  expect(frames[frames.length - 1]).toMatchObject({ phase: '调用工具', tool: '添加屏幕标注', text: '添加屏幕标注' });
});

it('never wipes a completed reply if a late text_delta arrives after text_done', () => {
  const frames: Feedback[] = [];
  const emit = voiceFeedback('four', '回款报表', f => frames.push(f));
  emit({ type: 'text_delta', data: { text: '本月总回款 680.62万（同比 -11.08%' } });
  emit({ type: 'text_done', data: { text: '本月总回款 680.62万（同比 -11.08%' } });
  emit({ type: 'text_delta', data: { text: ')' } });
  emit({ type: 'agent_end', data: {} });
  expect(frames[frames.length - 1]?.text).toBe('本月总回款 680.62万（同比 -11.08%)');
});
