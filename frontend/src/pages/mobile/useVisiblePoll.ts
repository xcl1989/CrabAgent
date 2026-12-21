import { useCallback, useEffect, useRef } from 'react';

// Only schedule after completion. Manual refresh supersedes an older snapshot.
export function useVisiblePoll(enabled: boolean, poll: (signal: AbortSignal) => Promise<number>) {
  const refresh = useRef<(() => void) | undefined>(undefined);
  useEffect(() => {
    if (!enabled) return;
    let timer: ReturnType<typeof setTimeout> | undefined;
    let controller: AbortController | undefined;
    let failures = 0;
    const stop = () => {
      clearTimeout(timer);
      controller?.abort();
      controller = undefined;
    };
    const run = async () => {
      stop();
      if (document.hidden) return;
      controller = new AbortController();
      const { signal } = controller;
      let delay: number;
      try {
        delay = await poll(signal);
        if (signal.aborted) return;
        failures = 0;
      } catch {
        if (signal.aborted) return;
        delay = Math.min(60000, 5000 * 2 ** failures++);
      }
      timer = setTimeout(run, delay);
    };
    refresh.current = run;
    void run();
    document.addEventListener('visibilitychange', run);
    return () => {
      refresh.current = undefined;
      document.removeEventListener('visibilitychange', run);
      stop();
    };
  }, [enabled, poll]);
  return useCallback(() => refresh.current?.(), []);
}

export function dashboardDelay(active: boolean, idleRounds: number) {
  return active ? 10000 : idleRounds >= 5 ? 60000 : 30000;
}
