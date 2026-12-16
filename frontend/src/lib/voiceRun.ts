import { voiceFeedback, type Feedback } from './voiceFeedback';
import type { SSEEvent } from '../api/events';

// Keep the original clip for the entire run, including repeated dictation and HUD actions.
export function voiceRun(id: string, request: string, send: (f: Feedback) => void,
  control: (action: string, text?: string) => Promise<{status: string}>) {
  let active = true, paused = false, busy = false, stopping = false;
  let last: Feedback;
  let release!: () => void;
  const admitted = new Promise<void>(resolve => { release = resolve; });
  let queue = admitted;
  const display = (phase: string, text: string) => {
    if (active) send({id, phase, text, tool: '', paused, busy, done:false});
  };
  const feed = voiceFeedback(id, request, frame => {
    last = frame;
    if (frame.done) { active = false; release(); }
    if (frame.done || (!paused && !busy)) send(frame);
  });
  const event = (e: Pick<SSEEvent,'type'|'data'>) => feed(e);
  function interrupt(action: string, text?: string) {
    if (!active || (stopping && action !== 'stop') || !['hold','cancel','final','pause','resume','stop'].includes(action)) return;
    // Stop must not wait for a pending pause/hold HTTP response.
    if (action === 'stop') {
      stopping = busy = true;
      display('正在停止', '正在终止本次执行…');
      return admitted.then(async () => {
        if (!active) return;
        const result = await control('stop');
        if (result.status !== 'aborted') throw new Error('stop not acknowledged');
        if (active) display('终止请求已接收', '正等待执行结束确认…');
      }).catch(() => {
        stopping = busy = false;
        display('停止未确认', '请重试停止，或在主窗口检查运行状态');
      });
    }
    const cmd = action === 'final' ? (text?.trim() ? 'speech' : 'cancel') : action;
    busy = true;
    display('正在处理', cmd === 'hold' ? '正在暂停后续操作…' : text || '正在同步执行状态…');
    queue = queue.then(async () => {
      if (!active || stopping) return;
      const {status} = await control(cmd, text);
      if (!active || stopping) return;
      paused = status === 'paused' || status === 'listening';
      busy = status === 'listening' || status === 'aborted';
      if (status === 'listening') display('已暂停派发', '正在听取补充指令 · Esc 取消插话');
      else if (status === 'paused') display('已暂停派发', '点击继续，或按住右 Option 补充要求');
      else if (status === 'aborted') display('正在停止', '已请求终止本次执行');
      else if (status === 'amended') display('已接收插话', text || '正在调整操作');
      else send(last);
    }).catch(() => {
      if (stopping) return;
      paused = true; busy = false;
      display('控制未确认', '请返回 CrabAgent 检查状态，或点击停止');
    });
    return queue;
  }
  return { id, event, interrupt, ready: release, detach() {
    // Never resume unattended automation after a lock, navigation or loss of the HUD.
    if (active && !stopping && (paused || busy)) void control('stop').catch(() => {});
    active = false; release();
  } };
}
