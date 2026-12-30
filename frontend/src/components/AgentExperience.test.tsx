// @vitest-environment jsdom
import {act} from 'react';
import {createRoot} from 'react-dom/client';
import {it,expect,vi} from 'vitest';
import {SubAgentCard} from './SubAgentCard';
import {AgentRunBoard} from './AgentRunBoard';
import {TurnStats} from './TurnStats';
import {taskTitle} from '../lib/agentPresentation';
import {sseEventToMessages,dbMessagesToChat} from '../lib/messageTransforms';
vi.mock('react-i18next',()=>({useTranslation:()=>({t:(k:string)=>k,i18n:{language:'zh-CN'}})}));
(globalThis as any).IS_REACT_ACT_ENVIRONMENT=true;
const task='在 /Users/demo/Documents/Coding/CrabAgent 实际修改代码，负责后端任务成果摘要准确性，避免重复';
it('uses distinct task titles and keeps nested tool output independent of the card toggle',()=>{
  expect(taskTitle(task)).toBe('后端任务成果摘要准确性');
  const host=document.createElement('div'), root=createRoot(host);
  act(()=>root.render(<SubAgentCard task={task} agentDisplay="Code Expert" status="running" content={'\n→ bash({"summary":"执行测试"})\n← bash: [no output]'}/>));
  const btn=host.querySelector('button')!;
  expect(btn.textContent).not.toContain('/Users');
  act(()=>btn.click());
  expect(host.textContent).toContain('执行测试');
  expect(host.textContent).not.toContain('[no output]');
  act(()=>host.querySelector('details summary')!.dispatchEvent(new MouseEvent('click',{bubbles:true})));
  expect(btn.getAttribute('aria-expanded')).toBe('true');
  act(()=>root.unmount());
});
it('filters five agents and selects by stable agent id',()=>{
  const host=document.createElement('div'),root=createRoot(host),click=vi.fn();
  const tasks=Array.from({length:5},(_,i)=>({task:task+i,agentName:'coder',displayName:'Code Expert',subId:`a${i}`,status:i===3?'error' as const:'running' as const,content:'',icon:'',startedAt:Date.now(),toolCalls:2}));
  act(()=>root.render(<AgentRunBoard tasks={tasks} onTaskClick={click}/>));
  const buttons=Array.from(host.querySelectorAll<HTMLButtonElement>('aside button'));
  act(()=>buttons.find(b=>b.textContent?.includes('失败'))!.click());
  expect(host.querySelectorAll('aside button[title]')).toHaveLength(1);
  act(()=>host.querySelector<HTMLButtonElement>('aside button[title]')!.click());
  expect(click).toHaveBeenCalledWith(tasks[3]);
  act(()=>root.unmount());
});
it('preserves identity on reload and surfaces errors',()=>{
  const [msg]=dbMessagesToChat([{id:11,role:'sub_agent',content:JSON.stringify({text:'ok',sub_agent_id:'s1',elapsed:1})}] as any);
  expect(msg.sub_agent_id).toBe('s1');
  const [failed]=sseEventToMessages({type:'sub_agent_error',data:{sub_agent_id:'s1',error:'timeout'}} as any,[msg]);
  expect(failed.sub_agent_error).toBe('timeout');
});
it('shows flat latest-call token breakdown, tools, elapsed, and frozen changes without collapsible stats toggle',()=>{
  const host=document.createElement('div'),root=createRoot(host);
  act(()=>root.render(<TurnStats stats={{model:'test',elapsed:1.5,tokens:999,iterations:7,totalPrompt:4200,totalCached:3000,totalCompletion:800,lastPrompt:600,lastCached:500,lastCompletion:90,toolCount:3,changes:{incomplete:false,files:[{file:'a.ts',added:2,removed:1,diff:'+test'}]}}}/>));
  expect(host.textContent).toContain('1.5s');
  expect(host.textContent).toContain('3 次工具调用');
  expect(host.textContent).toContain('输入 600');
  expect(host.textContent).toContain('缓存 500');
  expect(host.textContent).toContain('输出 90');
  expect(host.textContent).not.toContain('4,200');
  expect(host.textContent).toContain('a.ts');
  // Only the managed-changes block uses <details>, not the stats bar itself.
  expect(host.querySelectorAll('details').length).toBe(2);
  act(()=>root.unmount());
});
it('shows live activity hint while collapsed and renders markdown results when completed',()=>{
  const host=document.createElement('div'), root=createRoot(host);
  act(()=>root.render(
    <SubAgentCard
      task="检查代码质量"
      agentName="coder"
      agentDisplay="Code Expert"
      status="running"
      content={'\n→ bash({"summary":"运行单元测试"})\n← bash: ok'}
    />
  ));
  expect(host.textContent).toContain('运行单元测试');
  expect(host.textContent).toContain('1 次调用');

  act(()=>root.render(
    <SubAgentCard
      task="检查代码质量"
      agentName="coder"
      agentDisplay="Code Expert"
      status="completed"
      elapsed={4}
      tokens={1200}
      expanded={true}
      content={'## 结论\n\n- **全部通过**\n\n→ bash({"summary":"运行单元测试"})\n← bash: ok'}
    />
  ));
  expect(host.querySelector('strong')?.textContent).toBe('全部通过');
  expect(host.textContent).toContain('执行过程');
  act(()=>root.unmount());
});
