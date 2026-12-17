// @vitest-environment jsdom
import {expect,it,vi} from 'vitest';
import {startVoiceSession,voiceCommand} from './voiceSession';
import type {SSEEvent} from '../api/events';
const h=vi.hoisted(()=>({route:vi.fn(),prompt:vi.fn(),close:vi.fn(),connect:vi.fn(),control:vi.fn()}));
vi.mock('../api/client',()=>({api:{post:h.route}}));
vi.mock('../api/sessions',()=>({sendPrompt:h.prompt,voiceControl:h.control}));
vi.mock('../api/events',()=>({connectSSE:h.connect}));
const target={pid:22,bundleId:'com.apple.Safari'};
const opts={current:'main',workspace:'/project',notify:vi.fn(),submit:vi.fn(async()=>true),refresh:vi.fn(),error:vi.fn()};
it('uses explicit commands only at the beginning',()=>{
  expect(voiceCommand('新任务，整理数据','smart')).toEqual({message:'整理数据',strategy:'new',explicit:true});
  expect(voiceCommand('接着刚才的，发给我','new').strategy).toBe('recent');
  expect(voiceCommand('继续上一个任务：写总结','new').message).toBe('写总结');
  expect(voiceCommand('接着当前对话，帮我看看','new').strategy).toBe('current');
  expect(voiceCommand('查询刚才的记录','smart').strategy).toBe('smart');
});
it('waits for the background subscription, reconnects once and answers on its original session',async()=>{
  h.route.mockResolvedValue({execution:{model:'voice',provider:'p',agent:'coder',effort:'high'},session:{session_id:'bg',workspace:'/personal'},personal:true,created:true});
  h.prompt.mockResolvedValue({status:'processing'});
  let emit!:(e:SSEEvent)=>void;
  h.connect.mockImplementation((_id,cb)=>{emit=cb;return {close:h.close};});
  const run=startVoiceSession('clip','新任务，写报告',target,opts);
  await vi.waitFor(()=>expect(h.connect).toHaveBeenCalled());
  expect(h.route).toHaveBeenCalledWith('/sessions/voice-route',expect.objectContaining({strategy:'new',space:'personal',minutes:15}));
  expect(h.prompt).not.toHaveBeenCalled();
  const push=(type:string,data={})=>emit({type,data,timestamp:1});
  push('message_created',{connected:true,running:false});
  await Promise.resolve();
  push('message_created',{connected:true,running:true});
  expect(h.prompt).toHaveBeenCalledTimes(1);
  expect(h.prompt.mock.calls[0].slice(0,7)).toEqual(['bg','写报告','voice',undefined,'coder','high','p']);
  push('user_input_request',{input_id:'q',question:'什么格式？'});
  await run.interrupt('hold'); await run.interrupt('final','Word');
  expect(opts.submit).toHaveBeenCalledWith('bg','q','Word');
  push('agent_end'); expect(h.close).toHaveBeenCalledOnce();
  expect(opts.notify).toHaveBeenLastCalledWith(expect.objectContaining({done:true,sessionId:'bg',routeLabel:expect.stringContaining('个人助手')}));
});
it('does not dispatch after disabling voice during routing',async()=>{
  h.connect.mockClear();
  const run=startVoiceSession('clip2','另一个任务',target,opts);
  run.detach(); await Promise.resolve();
  expect(h.connect).not.toHaveBeenCalled();
});

it('stop before admission cancels dispatch even if routing later succeeds',async()=>{
  h.connect.mockClear();
  const run=startVoiceSession('clip3','写报告',target,opts);
  await run.interrupt('stop'); await Promise.resolve();
  expect(h.connect).not.toHaveBeenCalled();
  expect(opts.notify).toHaveBeenLastCalledWith(expect.objectContaining({done:true,phase:'已停止'}));
});

it('separates the main chat config from the voice defaults and reports unavailable models',async()=>{
  const {preferenceKey}=await import('./voiceQuestion');
  const voice={model:'fast',provider:'local',agent:'coder',effort:'low'};
  const main={model:'deep',provider:'project',agent:'analyst',effort:'high'};
  const store = new Map<string,string>();
  vi.stubGlobal('localStorage',{getItem:store.get.bind(store),setItem:store.set.bind(store),removeItem:store.delete.bind(store)});
  localStorage.setItem(preferenceKey,JSON.stringify(voice));
  h.route.mockRejectedValue(new Error('模型不可用')); h.prompt.mockClear();
  for (const [text,execution] of [['分析文档',voice],['接着当前对话，分析文档',main]] as const) {
    startVoiceSession('clip',text,target,{...opts,...main});
    await vi.waitFor(()=>expect(opts.notify).toHaveBeenLastCalledWith(expect.objectContaining({phase:'未发送',text:'模型不可用'})));
    expect(h.route).toHaveBeenLastCalledWith('/sessions/voice-route',expect.objectContaining({execution}));
  }
  expect(h.prompt).not.toHaveBeenCalled(); localStorage.removeItem(preferenceKey);vi.unstubAllGlobals();
});
