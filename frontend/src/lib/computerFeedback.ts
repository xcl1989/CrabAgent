import type { SSEEvent } from '../api/events';
import { voiceFeedback, type Feedback } from './voiceFeedback';

export type ComputerFrame = Pick<Feedback, 'id'|'phase'|'text'|'tool'|'done'> & {
  sessionId: string; start?: boolean; dismiss?: boolean;
};

// Follow only live desktop work on this chat stream. Never replay a previous reply
// or forward tool arguments, screenshots, reasoning, or voice control preferences.
export function computerFeedback(sessionId: string, send: (frame: ComputerFrame) => void) {
  let feed: ReturnType<typeof voiceFeedback> | undefined;
  let id = '';
  function close() {
    if (feed) send({id, sessionId, dismiss:true, phase:'', text:'', tool:'', done:true});
    feed = undefined;
  }
  function push(event: Pick<SSEEvent,'type'|'data'>) {
    const {type,data} = event;
    if (data.replay) return;
    if (type === 'agent_start') return close();
    if (!feed) {
      if (type !== 'tool_call' || typeof data.name !== 'string' || !data.name.startsWith('macos_')) return;
      id = crypto.randomUUID();
      let start = true;
      feed = voiceFeedback(id, '正在操作 Mac 应用', frame => {
        if (frame.phase === '正在发送') return;
        send({...frame, sessionId, start});
        start = false;
        if (frame.done) feed = undefined;
      });
    }
    feed(event);
  }
  return {push, close};
}
