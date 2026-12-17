import { useCallback, useLayoutEffect, useRef, useState } from "react";
import { Loader2, Mic, MicOff } from "lucide-react";
import { toast } from "./ui";

const labels = { off: "开启语音助手", starting: "准备中", installing: "下载语音", ready: "右⌥", start: "听写中" };

export interface VoiceDictationState {
  available: boolean;
  state: keyof typeof labels;
  blocked: boolean;
  toggle: (startup?: boolean) => void;
}

// Keep voice dictation alive across session/model/mode switches while still
// invalidating any in-flight clip if the destination changes mid-utterance.
export function useVoiceDictation({
  destination,
  blocked,
  send,
  readDestination,
}: {
  readDestination?: () => {destination:string; blocked:boolean} | null;
  destination: string;
  blocked: boolean;
  send: (text: string, id: string, target?: import("../api/sessions").VoiceTarget) => void;
}): VoiceDictationState {
  const api = window.electronAPI;
  const [state, setState] = useState<keyof typeof labels>("off");
  const enabled = useRef(false);
  const startedAt = useRef('');
  const current = useRef<string | undefined>(undefined);
  const lastBlocked = useRef(blocked);
  const lastDestination = useRef(destination);
  const latest = useRef({ blocked, send });
  useLayoutEffect(() => {
    latest.current = { blocked, send };
    if (lastBlocked.current !== blocked || lastDestination.current !== destination) {
      lastBlocked.current = blocked;
      current.current = undefined;
      lastDestination.current = destination;
    }
  });
  useLayoutEffect(() => {
    const off = api?.onVoiceState?.(({ event, text, id, target, interrupt }) => {
      if (!enabled.current) return;
      if (interrupt) {
        if (event === "start") setState("start");
        if (event === "cancel" || event === "final") setState("ready");
        return;
      }
      if (event === "off") {
        current.current = undefined;
        enabled.current = false;
        setState("off");
        if (text) toast.error(text);
      } else if (event === "installing" || event === "ready") {
        setState(event);
      } else if (event === "start") {
        startedAt.current = readDestination?.()?.destination ?? lastDestination.current;
        current.current = id;
        setState("start");
      } else if (event === "final" || event === "cancel") {
        const dest = readDestination?.();
        const accepted = id && id === current.current && (!readDestination || (dest && dest.destination === startedAt.current))
          && (!!target || !(dest?.blocked ?? latest.current.blocked));
        current.current = undefined;
        setState("ready");
        if (event === "final" && text?.trim()) {
          if (accepted) latest.current.send(text.trim(), id, target);
          else toast.info("当前无法投递，语音未发送");
        }
      }
    });
    return () => {
      off?.();
      if (enabled.current) void api?.toggleVoice?.(false);
      enabled.current = false;
    };
  }, [api]);

  const toggle = useCallback((startup = false) => {
    if (!api?.toggleVoice) return;
    const active = enabled.current;
    if (startup && active) return;
    current.current = undefined;
    enabled.current = !active;
    setState(active ? "off" : "starting");
    void (startup ? api.toggleVoice(true, true) : api.toggleVoice(!active)).catch(() => {
      enabled.current = false;
      setState("off");
      toast.error("无法连接语音组件");
    });
  }, [api]);

  return { available: Boolean(api?.toggleVoice), state, blocked, toggle };
}

export function VoiceToggleButton({ voice }: { voice: VoiceDictationState }) {
  if (!voice.available) return null;
  const active = voice.state !== "off";
  const recording = voice.state === "start";
  const loading = voice.state === "starting" || voice.state === "installing";
  const style = !active
    ? "w-8 px-0 bg-transparent text-[var(--text-secondary)] border-[var(--border)] hover:bg-[var(--bg-tertiary)] hover:text-[var(--text-primary)] hover:border-[var(--border-strong)]"
    : recording
      ? "px-2.5 bg-[var(--danger)]/10 text-[var(--danger)] border-[var(--danger-border)] hover:bg-[var(--danger)]/15"
      : "px-2.5 bg-[var(--brand-bg)] text-[var(--brand)] border-[var(--brand-border)] hover:bg-[var(--brand-bg-strong)]";
  return (
    <button
      type="button"
      aria-pressed={active}
      aria-label={active ? "关闭语音助手" : labels.off}
      title={active ? "长按右 Option 说话，松开发送，Esc 取消。点击关闭" : labels.off}
      className={`inline-flex items-center justify-center gap-1.5 h-8 shrink-0 whitespace-nowrap rounded-lg border text-xs font-medium transition-all duration-150 select-none disabled:opacity-50 disabled:cursor-not-allowed cursor-pointer ${style}`}
      onClick={() => voice.toggle()}
    >
      {!active ? (
        <MicOff size={15} className="shrink-0" />
      ) : (
        <>
          {loading ? (
            <Loader2 size={14} className="shrink-0 animate-spin" />
          ) : recording ? (
            <span className="relative flex h-2 w-2 shrink-0">
              <span className="animate-ping absolute inline-flex h-full w-full rounded-full bg-current opacity-60" />
              <span className="relative inline-flex rounded-full h-2 w-2 bg-current" />
            </span>
          ) : (
            <Mic size={15} className="shrink-0" />
          )}
          <span className="leading-none tracking-tight">{labels[voice.state]}</span>
        </>
      )}
    </button>
  );
}

export default function VoiceButton({
  destination = "",
  blocked,
  send,
}: {
  destination?: string;
  blocked: boolean;
  send: (text: string, id: string, target?: import("../api/sessions").VoiceTarget) => void;
}) {
  const voice = useVoiceDictation({ destination, blocked, send });
  return <VoiceToggleButton voice={voice} />;
}
