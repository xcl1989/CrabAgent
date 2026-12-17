import {spokenAnswer, voicePreferences, type VoiceQuestion} from './voiceQuestion';
import { voiceFeedback, type Feedback } from './voiceFeedback';
import type { SSEEvent } from '../api/events';

// Keep the original clip for the entire run, including repeated dictation and HUD actions.
export function voiceRun(id: string, request: string, send: (f: Feedback) => void,
  control: (action: string, text?: string) => Promise<{status: string}>,
  submit?: (key: string, answer: string) => Promise<boolean>) {
  let active = true, paused = false, busy = false, stopping = false;
  const pending = new Map<string, VoiceQuestion>();
  const resolved = new Set<string>();
  const current = () => pending.values().next().value;
  let recording: VoiceQuestion | undefined, posting: VoiceQuestion | undefined;
  function showQuestion(phase = '等待回答') {
    const q = current();
    if (!active || stopping || !q) return;
    const listening = recording === q;
    send({id, question:q, prefs:voicePreferences(), done:false, busy:listening || posting === q,
      phase: listening ? '正在听取回答' : posting === q ? '提交回答中' : phase,
      text:q.question, tool:listening ? '松开提交 · Esc 取消录音' : '按住右 Option 回答'});
  }
  function resolve(key: string) {
    if (!pending.has(key)) return;
    const first = current()?.key === key;
    pending.delete(key); resolved.add(key);
    if (!first || !active || stopping) return;
    if (current()) showQuestion();
    else display('问题已处理', paused ? '点击继续恢复执行' : '等待后续进展…');
  }
  async function answer(q: VoiceQuestion, value?: string) {
    if (posting === q || !submit || q !== current()) return;
    if (!value) return showQuestion('请明确选择或重新回答');
    posting = q; showQuestion();
    try {
      if (await submit(q.key, value)) resolve(q.key);
    } finally {
      if (posting === q) posting = undefined;
      if (current() === q) showQuestion('提交未确认，请重试');
    }
  }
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
    if (frame.done) send({...frame, prefs:voicePreferences()});
    else if (!pending.size && !paused && !busy) send(frame);
  });
  const event = (e: Pick<SSEEvent,'type'|'data'>) => {
    if (!active || e.data.replay) return;
    const d = e.data;
    if (e.type === 'request_resolved') resolve(String(d.request_key || d.input_id));
    if (submit && e.type === 'user_input_request' && typeof d.input_id === 'string' && d.input_id && typeof d.question === 'string') {
      const key = d.input_id;
      if (resolved.has(key) || pending.has(key)) return;
      const options = Array.isArray(d.options) ? d.options.filter((v): v is string => typeof v === 'string') : [];
      pending.set(key, {key, question:d.question, options, multiple:d.multiple === true,
        recommended: typeof d.recommended === 'string' && options.includes(d.recommended) ? d.recommended : undefined});
      if (pending.size === 1) showQuestion();
      return;
    }
    feed(e);
  };
  function interrupt(action: string, text?: string, key?: string) {
    if (!active || (stopping && action !== 'stop')) return;
    const q = current();
    if (action === 'answer') {
      if (q && q.key === key && recording !== q) return answer(q, text);
      return;
    }
    // Bind recording at key-down, so a late transcript cannot answer the next question.
    if (action === 'hold' && q) { recording = q; showQuestion(); return; }
    if (recording && (action === 'final' || action === 'cancel')) {
      const held = recording; recording = undefined;
      if (held !== q) return;
      if (action === 'cancel' || !text?.trim()) return showQuestion();
      return answer(q, spokenAnswer(q, text));
    }
    if (q && action !== 'stop' && !busy) return;
    if (!['hold','cancel','final','pause','resume','stop'].includes(action)) return;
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
        if (current()) showQuestion('停止未确认');
        else display('停止未确认', '请重试停止，或在主窗口检查运行状态');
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
      if (current() && !busy) showQuestion();
      else if (status === 'listening') display('已暂停派发', '正在听取补充指令 · Esc 取消插话');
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
  return { id, event, interrupt, resolve, ready: release, detach() {
    // Never resume unattended automation after a lock, navigation or loss of the HUD.
    if (active && !stopping && (paused || busy)) void control('stop').catch(() => {});
    if (active) send({ id, phase: '已切换', text: '', tool: '', paused: false, busy: false, done: true });
    active = false; release();
  } };
}
