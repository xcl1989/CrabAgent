// @vitest-environment jsdom
import {act} from 'react';
import {createRoot} from 'react-dom/client';
import {it,expect,vi} from 'vitest';
import VoiceSettings from './VoiceSettings';
import {voicePreferences, preferenceKey} from '../lib/voiceQuestion';
vi.mock('../api/sessions',()=>({listWorkspaces:async()=>[]}));
const mockGetAcpModelCatalogue = vi.fn(async(_agent?: string)=>({
  available: true,
  models: [{id: 'gemini-helium', name: 'Gemini Helium'}],
  thinking_levels: ['low', 'medium', 'high'],
  default_model: 'gemini-helium',
  default_thinking_level: 'medium',
  usage: null,
}));
vi.mock('../api/agents',()=>({
  listAgentProfiles:async()=>[
    {name:'coder',enabled:true,runtime:'llm'},
    {name:'external',enabled:true,runtime:'acp'},
    {name:'antigravity',display_name:'Antigravity',enabled:true,runtime:'acp',availability:'ready'},
    {name:'disabled',enabled:false},
  ],
  getAcpModelCatalogue: (agent?: string) => mockGetAcpModelCatalogue(agent),
}));
vi.mock('react-i18next',()=>({useTranslation:()=>({t:(key:string)=>key})}));
it('shows enabled internal and ready ACP agents, honors explicit empty levels and resets model overrides',async()=>{
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT',true);
  vi.stubGlobal('electronAPI',{toggleVoice:vi.fn()});
  const store = new Map<string,string>();
  vi.stubGlobal('localStorage',{getItem:store.get.bind(store),setItem:store.set.bind(store),removeItem:store.delete.bind(store)});
  localStorage.setItem(preferenceKey,JSON.stringify({provider:'p',model:'fast'}));
  const host=document.createElement('div'); const root=createRoot(host);
  const provider={name:'p',display_name:'p',is_default:true,enabled:true,type:'test',base_url:'',api_key_preview:''};
  await act(async()=>root.render(<VoiceSettings loading={false} globalModel="deep" globalProvider="p" providerModels={[{provider,models:[
    {id:'fast',owned_by:'p',reasoning_efforts:[]},{id:'deep',owned_by:'p',reasoning_efforts:['high']},
  ]}]}/>));
  const [levels,agents]=host.querySelectorAll('select');
  expect(levels.disabled).toBe(true);expect([...agents.options].map(o=>o.value)).toEqual(['default','coder','antigravity']);
  await act(async()=>host.querySelector<HTMLButtonElement>('button')!.click());
  expect(voicePreferences().model).toBe('');expect(levels.disabled).toBe(false);
  expect([...levels.options].map(o=>o.value)).toEqual(['','high']);
  await act(async()=>root.unmount());localStorage.removeItem(preferenceKey);vi.unstubAllGlobals();
});

it('loads ACP model catalogue and thinking levels when selecting a ready ACP agent',async()=>{
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT',true);
  vi.stubGlobal('electronAPI',{toggleVoice:vi.fn()});
  const store = new Map<string,string>();
  vi.stubGlobal('localStorage',{getItem:store.get.bind(store),setItem:store.set.bind(store),removeItem:store.delete.bind(store)});
  localStorage.setItem(preferenceKey,JSON.stringify({agent:'antigravity',model:'gemini-helium',provider:'',effort:'low'}));
  const host=document.createElement('div'); const root=createRoot(host);
  await act(async()=>root.render(<VoiceSettings loading={false} providerModels={[]}/>));
  expect(mockGetAcpModelCatalogue).toHaveBeenCalledWith('antigravity');
  const [levels,agents]=host.querySelectorAll('select');
  expect(agents.value).toBe('antigravity');
  expect([...levels.options].map(o=>o.value)).toEqual(['','low','medium','high']);
  expect(levels.value).toBe('low');
  expect(host.textContent).toContain('Gemini Helium');
  await act(async()=>root.unmount());localStorage.removeItem(preferenceKey);vi.unstubAllGlobals();
});

vi.mock('../lib/voiceSession',()=>({startVoiceSession:vi.fn()}));
vi.mock('./ui',()=>({toast:{error:vi.fn(),info:vi.fn()}}));
import {VoiceAssistantProvider, useVoiceAssistant} from './VoiceAssistant';
import {VoiceToggleButton} from './VoiceButton';
import {StrictMode} from 'react';

it('shares one startup, menu, navigation and settings switch across the authenticated app',async()=>{
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT',true);
  const listeners=new Set<(data:{event:string})=>void>();
  const toggleVoice=vi.fn(async()=>{});
  const voiceStartup=vi.fn(async(on?:boolean)=>({enabled:on ?? true,start:on===undefined}));
  vi.stubGlobal('electronAPI',{toggleVoice,voiceStartup,onVoiceState:(fn:(data:{event:string})=>void)=>{
    listeners.add(fn);return ()=>listeners.delete(fn);
  }});
  function Controls(){
    const assistant=useVoiceAssistant()!;
    return <><VoiceToggleButton voice={assistant.voice}/><VoiceSettings providerModels={[]} loading={false}/></>;
  }
  const host=document.createElement('div'); const root=createRoot(host);
  await act(async()=>root.render(<StrictMode><VoiceAssistantProvider><Controls/></VoiceAssistantProvider></StrictMode>));
  expect(voiceStartup).toHaveBeenCalledTimes(1);
  expect(toggleVoice).toHaveBeenCalledWith(true,true);
  const [main,auto]=host.querySelectorAll<HTMLInputElement>('input[type=checkbox]');
  expect(main.checked && auto.checked).toBe(true);
  const emit=(event:string)=>act(async()=>{listeners.forEach(fn=>fn({event}));});
  await emit('ready'); await emit('tray-toggle');
  expect(main.checked).toBe(false);expect(auto.checked).toBe(true);
  await act(async()=>main.click());expect(host.querySelector('button')?.getAttribute('aria-pressed')).toBe('true');
  await emit('off');expect(main.checked).toBe(false);
  await act(async()=>auto.click());expect(auto.checked).toBe(false);
  await act(async()=>root.unmount());expect(listeners.size).toBe(0);vi.unstubAllGlobals();
});
