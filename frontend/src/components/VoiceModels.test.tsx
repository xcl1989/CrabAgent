// @vitest-environment jsdom
import {act} from 'react';
import {createRoot} from 'react-dom/client';
import {it,expect,vi} from 'vitest';
import VoiceModels from './VoiceModels';

it('shows source, speed and ETA, routes cancellation to desktop',async()=>{
  const voiceModels=vi.fn(async()=>({supported:true,mode:'apple',busy:true,
    items:[{key:'light',ready:false,used:10000000,total:100000000}],
    transfer:{key:'light',status:'下载模型 10%',source:'ModelScope',completed:10000000,total:100000000,speed:2000000,eta:45}}));
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT',true);
  vi.stubGlobal('electronAPI',{voiceModels});
  const el=document.createElement('div');
  const root=createRoot(el);
  try {
    await act(async()=>root.render(<VoiceModels section="voice-section"/>));
    expect(el.textContent).toContain('ModelScope');
    expect(el.textContent).toContain('2.0 MB/s');
    expect(el.textContent).toContain('45 秒');
    await act(async()=>el.querySelector('button')!.click());
    expect(voiceModels).toHaveBeenCalledWith('cancel',undefined);
  } finally {await act(async()=>root.unmount());vi.unstubAllGlobals();}
});
