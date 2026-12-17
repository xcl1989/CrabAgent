import { createContext, useContext, useLayoutEffect, useRef, useState, type ReactNode } from 'react';
import { useVoiceDictation, type VoiceDictationState } from './VoiceButton';
import { startVoiceSession } from '../lib/voiceSession';
import { toast } from './ui';

type Destination = {
  destination: string; blocked: boolean; send: (text: string) => void;
  options: Omit<Parameters<typeof startVoiceSession>[3], 'notify'|'refresh'|'error'>;
};
type Run = ReturnType<typeof startVoiceSession>;
type Controller = {
  voice: VoiceDictationState;
  auto: boolean;
  setAuto: (on: boolean) => void;
  destination: {current: Destination | null};
  run: {current: Run | null};
};
const Context = createContext<Controller | null>(null);
export const useVoiceAssistant = () => useContext(Context);

// Chat supplies the destination only. Changing pages must not stop the helper or the running clip.
export function useVoiceDestination(value: Destination) {
  const assistant = useVoiceAssistant();
  const ref = assistant?.destination;
  useLayoutEffect(() => {
    if (!ref) return;
    ref.current = value;
    return () => { if (ref.current === value) ref.current = null; };
  }, [ref, value]);
  return assistant?.run;
}

export function VoiceAssistantProvider({ children }: {children: ReactNode}) {
  const destination = useRef<Destination | null>(null);
  const run = useRef<Run | null>(null);
  const [auto, setAutoState] = useState(false);
  const api = window.electronAPI;
  const voice = useVoiceDictation({
    destination:'', blocked:false, readDestination: () => destination.current,
    send(text,id,target) {
      const current = destination.current;
      if (!current) return;
      if (!target) return current.send(text);
      if (!api?.voiceFeedback) return;
      run.current = startVoiceSession(id,text,target,{
        ...current.options, notify:api.voiceFeedback,
        refresh: () => window.dispatchEvent(new Event('voice-sessions-changed')),
        error: message => toast.error(message),
      });
    },
  });
  const toggle = voice.toggle;
  useLayoutEffect(() => {
    let mounted = true;
    const detach = () => { run.current?.detach(); run.current = null; };
    const off = api?.onVoiceState?.(({event,interrupt,text,id}) => {
      if (event === 'tray-toggle') toggle();
      else if (event === 'off') detach();
      else if (run.current && interrupt === run.current.id) void run.current.interrupt(event,text,id);
    });
    // Defer the startup handshake past StrictMode's first mount/cleanup pair.
    queueMicrotask(() => {
      if (!mounted) return;
      void api?.voiceStartup?.().then(({enabled,start}) => {
        if (!mounted) return;
        setAutoState(enabled);
        if (start) toggle(true);
      }).catch(() => toast.error('无法读取语音启动设置'));
    });
    return () => { mounted=false; off?.(); detach(); api?.voiceOffline?.(); };
  }, [api,toggle]);
  function setAuto(on: boolean) {
    void api?.voiceStartup?.(on).then(result => setAutoState(result.enabled))
      .catch(() => toast.error('无法保存语音启动设置'));
  }
  return <Context.Provider value={{voice,auto,setAuto,destination,run}}>{children}</Context.Provider>;
}
