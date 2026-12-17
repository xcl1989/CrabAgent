import { api } from '../api/client';
import { connectSSE } from '../api/events';
import * as sessions from '../api/sessions';
import { voicePreferences } from './voiceQuestion';
import { voiceRun } from './voiceRun';
import type { Feedback } from './voiceFeedback';

export function voiceCommand(raw: string, strategy: string) {
  const prefix = /^(新任务|新开一个会话|接着刚才的|继续上一个任务|接着当前对话)[，,。:：\s]*/.exec(raw);
  if (!prefix) return { message: raw, strategy, explicit: false };
  const command = prefix[1];
  return { message: raw.slice(prefix[0].length).trim(), explicit: true,
    strategy: command.startsWith('新') ? 'new' : command === '接着当前对话' ? 'current' : 'recent' };
}

type Options = {
  current?: string; workspace: string; model?: string; provider?: string; effort?: string; agent?: string;
  notify: (frame: Feedback) => void;
  submit: (sid: string, key: string, answer: string) => Promise<boolean>;
  refresh: () => void;
  error: (message: string) => void;
};
type Route = {execution: {model:string; provider:string; effort:string; agent:string}; session: sessions.Session; created: boolean; personal: boolean};

// A clip owns its own subscription. Never hand it off to the currently visible chat.
export function startVoiceSession(id: string, text: string, target: sessions.VoiceTarget, opts: Options) {
  const prefs = voicePreferences();
  const {message, ...command} = voiceCommand(text, prefs.strategy);
  let sid = '', label = '', closed = false, admitted = false, sent = false;
  let stream: EventSource | undefined;
  let timer: ReturnType<typeof setTimeout> | undefined;
  function close() {
    closed = true;
    clearTimeout(timer);
    stream?.close();
  }
  const run = voiceRun(id, message, frame => {
    if (closed) return;
    opts.notify({...frame, sessionId: sid, routeLabel:label});
    if (frame.done) { close(); opts.refresh(); }
  }, (action, value) => sessions.voiceControl(sid,id,action,value),
  (key, answer) => opts.submit(sid,key,answer));

  function fail(error: unknown) {
    if (closed) return;
    const detail = error instanceof Error ? error.message : '无法连接语音会话';
    opts.error(detail);
    run.event({type:'send_failed',data:{text:detail}});
  }
  async function connect() {
    if (!message) throw Error('请在会话指令后说出任务内容');
    const {session,created,personal,execution} = await api.post<Route>('/sessions/voice-route', {
      execution: command.strategy === 'current'
        ? {model: opts.model, provider: opts.provider, effort: opts.effort, agent: opts.agent}
        : {model: prefs.model, provider: prefs.provider, effort: prefs.effort, agent: prefs.agent},
      ...command, current:opts.current || '', space:prefs.space, minutes:prefs.minutes,
      workspace:prefs.space === 'fixed' ? prefs.workspace : opts.workspace,
      app:target.bundleId, title:message.slice(0,48),
    });
    if (closed) return;
    sid = session.session_id;
    const name = personal ? '个人助手' : session.workspace.split('/').pop() || '默认目录';
    label = [created ? '新会话' : '继续', prefs.showSpace && name, prefs.showModel && execution.model,
      prefs.showSession && (session.title || '当前对话')].filter(Boolean).join(' · ');
    if (!prefs.showSpace && !prefs.showSession && !prefs.showModel) label = '';
    opts.notify({id,sessionId:sid,routeLabel:label,phase:'连接会话',text:message,tool:'',done:false});
    stream = connectSSE(sid, event => {
      if (closed || event.data.replay) return;
      if (event.type === 'message_created' && event.data.connected) {
        clearTimeout(timer);
        if (sent) {
          if (admitted && !event.data.running) run.event({type:'agent_end',data:{}});
          return;
        }
        if (event.data.running) return fail(Error('目标会话正忙，未发送'));
        sent = true;
        // Do not carry project files, editing mode or a project-specific agent into a new space.
        void sessions.sendPrompt(sid,message,execution.model,undefined,execution.agent,
          execution.effort,execution.provider,undefined,undefined,false,target,id).then(() => {
          admitted = true; run.ready();
          if (closed) return;
          opts.refresh();
        }).catch(fail);
      } else if (sent) run.event(event);
    }, () => {
      if (!closed) run.event({type:'lost',data:{}});
    });
  }
  timer = setTimeout(() => fail(Error('连接语音会话超时')), 15000);
  void connect().catch(fail);
  return {
    ...run,
    interrupt(action: string, value?: string, key?: string) {
      if (action === 'stop' && !sent) {
        run.event({type:'agent_end', data:{cancelled:true}});
        return;
      }
      return run.interrupt(action, value, key);
    },
    detach() { run.detach(); close(); },
  };
}
