import type { SSEEvent } from '../api/events';

import type {VoiceQuestion, defaults} from './voiceQuestion';
export type Feedback = { sessionId?: string; routeLabel?: string; question?: VoiceQuestion; prefs?: typeof defaults; id: string; phase: string; text: string; tool: string; done: boolean; paused?: boolean; busy?: boolean };
const str = (x: unknown) => typeof x === 'string' ? x : '';

// Only forward display text for this accepted voice clip. No tool payloads or reasoning tokens.
export function voiceFeedback(id: string, request: string, send: (f: Feedback) => void) {
  let done = false, reply = '', tool = '', summary = '', streaming = false;
  let previous = '';
  const publish = (phase: string, text = '', end = false) => {
    if (done) return;
    if (phase === '思考中' && previous === phase) return;
    previous = phase;
    done = end;
    send({ id, phase, text: text.slice(-6000), tool, done });
  };
  publish('正在发送', request);
  return ({ type, data }: Pick<SSEEvent, 'type' | 'data'>) => {
    if (done || data.replay) return;
    switch (type) {
      case 'agent_start': case 'iteration_start': case 'thinking_delta':
        publish('思考中', summary || request); break;
      case 'tool_call': {
        let args = data.arguments;
        if (typeof args === 'string') { try { args = JSON.parse(args); } catch { args = null; } }
        tool = str(data.name).slice(0, 80);
        streaming = false;
        summary = str((args as {summary?: unknown} | null)?.summary).slice(0, 160) || tool;
        publish('调用工具', summary); break;
      }
      case 'tool_result': streaming = false; publish('分析工具结果', summary || str(data.name)); break;
      case 'tool_confirm_request': publish('等待授权', '请在 CrabAgent 中确认本次操作'); break;
      case 'user_input_request': publish('等待回答', str(data.question) || '请在 CrabAgent 中回答'); break;
      case 'llm_retry': publish('正在重试', '等待模型重新连接'); break;
      case 'text_delta': case 'text_done':
        if (type === 'text_delta') reply = ((streaming ? reply : '') + str(data.text)).slice(-6000);
        else reply = str(data.text) || reply;
        streaming = type === 'text_delta'; tool = ''; summary = '';
        publish('正在回复', reply); break;
      case 'agent_error': publish('运行出错', '请在 CrabAgent 查看错误详情', true); break;
      case 'agent_end':
        if (data.cancelled) publish('已停止', '本次执行已取消', true);
        else publish('本轮结束', reply || '请在 CrabAgent 查看执行详情', true);
        break;
      case 'send_failed': publish('未发送', str(data.text) || '请返回 CrabAgent 检查会话', true); break;
      case 'lost': publish('连接中断', '请在 CrabAgent 查看最新进展'); break;
    }
  };
}
