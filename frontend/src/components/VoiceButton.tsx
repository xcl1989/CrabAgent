import { useLayoutEffect, useRef, useState } from "react";
import { Mic, MicOff } from "lucide-react";
import { toast } from "./ui";

const labels = { off: "开启本地听写", starting: "正在准备", installing: "下载中文资源", ready: "右 ⌥", start: "听写中" };

// The parent keys this component by the full destination, not just session id.
export default function VoiceButton({ blocked, send }: { blocked: boolean; send: (text: string, id: string, target?: import("../api/sessions").VoiceTarget) => void }) {
  const api = window.electronAPI;
  const [state, setState] = useState<keyof typeof labels>("off");
  const enabled = useRef(false);
  const current = useRef<string | undefined>(undefined);
  const latest = useRef({ blocked, send });
  useLayoutEffect(() => {
    latest.current = { blocked, send };
    if (blocked) current.current = undefined;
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
        current.current = latest.current.blocked ? undefined : id;
        setState("start");
      } else if (event === "final" || event === "cancel") {
        const accepted = id && id === current.current && !latest.current.blocked;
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
  if (!api?.toggleVoice) return null;
  const active = state !== "off";
  return (
    <button type="button" disabled={!active && blocked} aria-pressed={active}
      aria-label={active ? "关闭按键听写" : labels.off}
      title={active ? "长按右 Option 说话，松开发送，Esc 取消。点击关闭" : labels.off}
      className="flex items-center gap-1 h-9 px-2 rounded-xl hover:bg-black/5 disabled:opacity-40 text-xs aria-pressed:text-[var(--accent)]"
      onClick={() => {
        current.current = undefined;
        enabled.current = !active;
        setState(active ? "off" : "starting");
        void api.toggleVoice!(!active).catch(() => {
          enabled.current = false;
          setState("off");
          toast.error("无法连接语音组件");
        });
      }}>
      {active ? <><Mic size={16} />{labels[state]}</> : <MicOff size={16} />}
    </button>
  );
}
