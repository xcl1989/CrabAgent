import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  AlertCircle,
  Bookmark,
  Brain,
  Calendar,
  Check,
  CheckCircle2,
  ChevronDown,
  Clock,
  Download,
  FileText,
  HelpCircle,
  History,
  Lightbulb,
  Loader2,
  MessageSquare,
  Mic,
  MicOff,
  Pause,
  Pencil,
  Play,
  Plus,
  Search,
  Send,
  Settings,
  Sparkles,
  Square,
  Tag,
  Trash2,
  Upload,
  User,
  Users,
  Volume2,
  VolumeX,
  X,
} from "lucide-react";
import { cn } from "../lib/cn";
import { toast } from "./ui";
import * as meetingsApi from "../api/meetings";
import type {
  MeetingDetail,
  MeetingMinutes,
  MeetingNote,
  MeetingSummary,
  MeetingTag,
  MeetingTemplate,
} from "../api/meetings";

interface Props {
  sessionId: string;
  workspace?: string;
  model?: string;
  provider?: string | null;
  className?: string;
  onPrompt?: (text: string) => void;
}

const TEMPLATE_OPTIONS: { id: MeetingTemplate; label: string }[] = [
  { id: "general", label: "通用纪要" },
  { id: "weekly", label: "周会同步" },
  { id: "review", label: "方案评审" },
  { id: "one_on_one", label: "1v1 沟通" },
  { id: "retro", label: "复盘会议" },
];

const TAG_META: Record<Exclude<MeetingTag, "">, { label: string; tone: string }> = {
  decision: { label: "决策", tone: "bg-[var(--brand-bg,var(--bg-tertiary))] text-[var(--brand)] border-[var(--brand)]/30" },
  todo: { label: "待办", tone: "bg-[var(--success-bg)] text-[var(--success)] border-[var(--success)]/30" },
  question: { label: "疑问", tone: "bg-[var(--warning-bg,var(--bg-tertiary))] text-[var(--warning,#e5a93c)] border-[var(--border)]" },
  highlight: { label: "重点", tone: "bg-purple-500/10 text-purple-400 border-purple-500/25" },
};

const PRIORITY_META: Record<string, { label: string; tone: string }> = {
  high: {
    label: "高优先级",
    tone: "bg-[var(--danger-bg)] text-[var(--danger)] border-[var(--danger)]/25",
  },
  medium: {
    label: "中优先级",
    tone: "bg-[var(--warning-bg,var(--bg-tertiary))] text-[var(--warning,#c98a1c)] border-[var(--border)]",
  },
  low: {
    label: "低优先级",
    tone: "bg-[var(--bg-tertiary)] text-[var(--text-tertiary)] border-[var(--border-subtle)]",
  },
};

function repairJsonText(text: string): string {
  const n = text.length;
  const out: string[] = [];
  const stack: string[] = [];
  let inStr = false;
  let i = 0;

  const nextNonWs = (pos: number): [number, string] => {
    while (pos < n && " \t\r\n".includes(text[pos])) pos++;
    return pos < n ? [pos, text[pos]] : [n, ""];
  };

  while (i < n) {
    const ch = text[i];
    if (!inStr) {
      if (ch === '"') {
        inStr = true;
        out.push(ch);
      } else if (ch === "{" || ch === "[") {
        stack.push(ch);
        out.push(ch);
      } else if (ch === "}" || ch === "]") {
        if (stack.length && ((ch === "}" && stack[stack.length - 1] === "{") || (ch === "]" && stack[stack.length - 1] === "["))) {
          stack.pop();
        }
        out.push(ch);
      } else {
        out.push(ch);
      }
      i++;
      continue;
    }

    if (ch === "\\") {
      if (i + 1 < n && '"\\/bfnrtu'.includes(text[i + 1])) {
        out.push(ch, text[i + 1]);
        i += 2;
      } else {
        out.push("\\\\");
        i++;
      }
      continue;
    }
    if (ch === "\n") { out.push("\\n"); i++; continue; }
    if (ch === "\r") { out.push("\\r"); i++; continue; }
    if (ch === "\t") { out.push("\\t"); i++; continue; }

    if (ch === '"') {
      const [j, nxt] = nextNonWs(i + 1);
      let isClosing = false;
      if (nxt === "" || nxt === "}" || nxt === "]") {
        isClosing = true;
      } else if (nxt === ":") {
        isClosing = stack.length > 0 && stack[stack.length - 1] === "{";
      } else if (nxt === ",") {
        const [, afterComma] = nextNonWs(j + 1);
        const top = stack[stack.length - 1];
        if (top === "{") {
          isClosing = afterComma === '"' || afterComma === "}" || afterComma === "";
        } else if (top === "[") {
          isClosing = '"[{]-tfn0123456789'.includes(afterComma) || afterComma === "";
        } else {
          isClosing = true;
        }
      }
      if (isClosing) {
        inStr = false;
        out.push('"');
      } else {
        out.push('\\"');
      }
      i++;
      continue;
    }
    out.push(ch);
    i++;
  }

  if (inStr) out.push('"');
  let repaired = out.join("").replace(/,\s*([}\]])/g, "$1").replace(/,\s*$/, "");
  while (stack.length) {
    const top = stack.pop();
    repaired += top === "{" ? "}" : "]";
  }
  return repaired.replace(/,\s*([}\]])/g, "$1");
}

function repairMinutesIfNeeded(raw?: MeetingMinutes | null): MeetingMinutes {
  if (!raw || typeof raw !== "object") return {};
  const summary = typeof raw.summary === "string" ? raw.summary.trim() : "";
  if (
    summary &&
    !(raw.decisions && raw.decisions.length) &&
    !(raw.action_items && raw.action_items.length) &&
    (summary.startsWith("{") || summary.startsWith("```")) &&
    summary.includes('"summary"')
  ) {
    let body = summary.replace(/^```[a-zA-Z0-9_-]*\s*/, "").replace(/\s*```$/, "").trim();
    const start = body.indexOf("{");
    if (start >= 0) body = body.slice(start);
    try {
      const parsed = JSON.parse(repairJsonText(body)) as Record<string, unknown>;
      if (parsed && typeof parsed === "object" && typeof parsed.summary === "string") {
        const toStrings = (v: unknown) =>
          Array.isArray(v) ? v.map((x) => String(x ?? "").trim()).filter(Boolean) : [];
        const rawItems = Array.isArray(parsed.action_items) ? parsed.action_items : [];
        const items = rawItems
          .filter((x): x is Record<string, unknown> => Boolean(x && typeof x === "object"))
          .map((item, idx) => ({
            id: String(item.id || `repaired-${idx}`),
            title: String(item.title ?? "").trim(),
            description: String(item.description ?? "").trim(),
            assignee: String(item.assignee ?? "").trim(),
            deadline: String(item.deadline ?? "").trim().slice(0, 10),
            priority: (["high", "medium", "low"].includes(String(item.priority || "").toLowerCase())
              ? String(item.priority).toLowerCase()
              : "medium") as "high" | "medium" | "low",
            checked: true,
          }))
          .filter((it) => it.title);
        return {
          ...raw,
          summary: parsed.summary.trim(),
          decisions: toStrings(parsed.decisions),
          action_items: items,
          open_questions: toStrings(parsed.open_questions),
          highlights: toStrings(parsed.highlights),
        };
      }
    } catch {
      // keep raw
    }
  }
  return raw;
}

const QUICK_COPILOT_PROMPTS = [
  { label: "总结近 5 分钟", prompt: "请用 3-5 条要点简要总结最近 5 分钟的核心讨论内容和进展。" },
  { label: "提炼当前分歧", prompt: "请指出目前讨论中尚未达成一致的分歧点或潜在风险。" },
  { label: "帮我想追问", prompt: "基于目前讨论，帮我提 3 个最有价值的追问或确认问题。" },
];

function formatDuration(sec: number): string {
  const s = Math.max(0, Math.floor(sec));
  const h = Math.floor(s / 3600);
  const m = Math.floor((s % 3600) / 60);
  const r = s % 60;
  if (h > 0) return `${h}:${String(m).padStart(2, "0")}:${String(r).padStart(2, "0")}`;
  return `${String(m).padStart(2, "0")}:${String(r).padStart(2, "0")}`;
}

function formatOffset(ms?: number): string {
  if (!ms || ms <= 0) return "";
  return formatDuration(Math.floor(ms / 1000));
}

function formatBytes(bytes: number): string {
  if (!bytes) return "";
  if (bytes >= 1024 * 1024) return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
  return `${Math.max(1, Math.round(bytes / 1024))} KB`;
}

function LevelMeter({ level, muted }: { level: number; muted: boolean }) {
  const bars = [0.15, 0.35, 0.58, 0.8];
  const active = muted ? 0 : level;
  return (
    <span className="inline-flex items-end gap-[2px] h-3 w-4" aria-hidden="true">
      {bars.map((threshold, idx) => (
        <span
          key={idx}
          className={cn(
            "w-[3px] rounded-full transition-all duration-100",
            active >= threshold ? "bg-[var(--brand)]" : "bg-[var(--border-strong)]/50",
          )}
          style={{ height: `${35 + idx * 20}%` }}
        />
      ))}
    </span>
  );
}

export function MeetingPanel({ sessionId, workspace = "", model, provider, className, onPrompt }: Props) {
  const [meeting, setMeeting] = useState<MeetingDetail | null>(null);
  const [history, setHistory] = useState<MeetingSummary[]>([]);
  const [historyOpen, setHistoryOpen] = useState(false);
  const [loading, setLoading] = useState(true);
  const [savingState, setSavingState] = useState<"idle" | "saving" | "saved">("idle");

  // Local editable fields synced with meeting
  const [title, setTitle] = useState("");
  const [participantsText, setParticipantsText] = useState("");
  const [template, setTemplate] = useState<MeetingTemplate>("general");
  const [notes, setNotes] = useState<MeetingNote[]>([]);
  const [minutes, setMinutes] = useState<MeetingMinutes>({});
  const [durationSec, setDurationSec] = useState(0);

  // Recording & dual-channel audio state
  const [desktopStatus, setDesktopStatus] = useState<{
    supported: boolean;
    helperAvailable: boolean;
    micPermission: string;
    screenPermission: boolean;
    asrMode: string;
    asrReady: boolean;
  } | null>(null);
  const [recording, setRecording] = useState(false);
  const [paused, setPaused] = useState(false);
  const [micMuted, setMicMuted] = useState(false);
  const [sysMuted, setSysMuted] = useState(false);
  const [micLevel, setMicLevel] = useState(0);
  const [sysLevel, setSysLevel] = useState(0);
  const [audioWarning, setAudioWarning] = useState("");
  const [audioVersion, setAudioVersion] = useState(0);
  const [autoDigest, setAutoDigest] = useState(true);

  // Transcript UI state
  const [inputText, setInputText] = useState("");
  const [inputSpeaker, setInputSpeaker] = useState("我");
  const [searchQuery, setSearchQuery] = useState("");
  const [tagFilter, setTagFilter] = useState<"all" | "note" | Exclude<MeetingTag, "">>("all");
  const [importOpen, setImportOpen] = useState(false);
  const [importText, setImportText] = useState("");
  const [editingSpeakerId, setEditingSpeakerId] = useState<string | null>(null);
  const [editingSpeakerValue, setEditingSpeakerValue] = useState("");

  // Right pane: minutes + copilot + follow-ups
  const [mobileTab, setMobileTab] = useState<"transcript" | "minutes">("transcript");
  const [editingSummary, setEditingSummary] = useState(false);
  const [analyzing, setAnalyzing] = useState(false);
  const [copilotQuestion, setCopilotQuestion] = useState("");
  const [copilotAnswer, setCopilotAnswer] = useState("");
  const [copilotLoading, setCopilotLoading] = useState(false);
  const [creatingTasks, setCreatingTasks] = useState(false);
  const [savingMemories, setSavingMemories] = useState(false);
  const [exporting, setExporting] = useState<"" | "md" | "docx">("");

  const notesEndRef = useRef<HTMLDivElement>(null);
  const audioRef = useRef<HTMLAudioElement>(null);
  const saveTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  const lastAnalyzedNoteCountRef = useRef(0);
  const meetingIdRef = useRef<string>("");
  const mediaRecorderRef = useRef<MediaRecorder | null>(null);
  const mediaChunksRef = useRef<Blob[]>([]);
  const mediaStartedAtRef = useRef<number>(0);

  const isElectronMeeting = Boolean(window.electronAPI?.meetingStart);

  const hydrateMeeting = useCallback((m: MeetingDetail) => {
    meetingIdRef.current = m.id;
    setMeeting(m);
    setTitle(m.title || "");
    setParticipantsText((m.participants || []).join("、"));
    setTemplate((m.template as MeetingTemplate) || "general");
    setNotes(m.notes || []);
    setMinutes(repairMinutesIfNeeded(m.minutes));
    setEditingSummary(false);
    setDurationSec(m.duration_seconds || 0);
    lastAnalyzedNoteCountRef.current = (m.notes || []).length;
    setAudioVersion((v) => v + 1);
  }, []);

  const refreshHistory = useCallback(async () => {
    try {
      const res = await meetingsApi.listMeetings({ limit: 30 });
      setHistory(res.meetings || []);
      return res.meetings || [];
    } catch {
      return [];
    }
  }, []);

  // Initialize: load latest active meeting for this session or create a fresh one
  useEffect(() => {
    let alive = true;
    setLoading(true);
    (async () => {
      try {
        const list = await refreshHistory();
        if (!alive) return;
        const existing = list.find((m) => m.session_id === sessionId && m.status !== "ended") || list[0];
        if (existing) {
          const full = await meetingsApi.getMeeting(existing.id);
          if (alive) hydrateMeeting(full);
        } else {
          const created = await meetingsApi.createMeeting({
            title: "",
            session_id: sessionId,
            workspace,
            template: "general",
          });
          if (alive) {
            hydrateMeeting(created);
            void refreshHistory();
          }
        }
      } catch (e) {
        if (alive) toast.error(e instanceof Error ? e.message : "加载会议失败");
      } finally {
        if (alive) setLoading(false);
      }
    })();
    return () => {
      alive = false;
    };
  }, [sessionId, workspace, hydrateMeeting, refreshHistory]);

  // Query desktop audio permissions & local Qwen ASR availability
  const refreshDesktopStatus = useCallback(async () => {
    if (!window.electronAPI?.meetingStatus) return;
    try {
      const st = await window.electronAPI.meetingStatus();
      setDesktopStatus(st);
    } catch {
      // ignore
    }
  }, []);

  useEffect(() => {
    void refreshDesktopStatus();
  }, [refreshDesktopStatus]);

  // Debounced auto-save to SQLite
  const scheduleSave = useCallback(
    (patch: Partial<Parameters<typeof meetingsApi.updateMeeting>[1]>) => {
      const id = meetingIdRef.current;
      if (!id) return;
      if (saveTimerRef.current) clearTimeout(saveTimerRef.current);
      setSavingState("saving");
      saveTimerRef.current = setTimeout(async () => {
        try {
          const updated = await meetingsApi.updateMeeting(id, patch);
          if (meetingIdRef.current === id) {
            setMeeting(updated);
            setSavingState("saved");
          }
        } catch {
          if (meetingIdRef.current === id) setSavingState("idle");
        }
      }, 600);
    },
    [],
  );

  // Subscribe to Electron live dual-channel meeting events
  useEffect(() => {
    const off = window.electronAPI?.onMeetingState?.((ev) => {
      if (!ev) return;
      if (ev.meetingId && ev.meetingId !== meetingIdRef.current) return;
      if (ev.event === "level") {
        setMicLevel(typeof ev.mic === "number" ? ev.mic : 0);
        setSysLevel(typeof ev.sys === "number" ? ev.sys : 0);
        return;
      }
      if (ev.event === "channel_error" || ev.event === "warning") {
        if (ev.text) setAudioWarning(ev.text);
        return;
      }
      if (ev.event === "error") {
        setRecording(false);
        setPaused(false);
        if (ev.text) {
          setAudioWarning(ev.text);
          toast.error(ev.text);
        }
        return;
      }
      if (ev.event === "transcript" && ev.text) {
        const now = new Date();
        const ts = `${String(now.getHours()).padStart(2, "0")}:${String(now.getMinutes()).padStart(2, "0")}`;
        const ch = ev.channel === "other" ? "other" : "me";
        const entry: MeetingNote = {
          id: ev.id || `asr-${Date.now()}`,
          timestamp: ts,
          offset_ms: ev.offsetMs || 0,
          speaker: ch === "me" ? "我" : "对方",
          channel: ch,
          content: ev.text,
          tag: "",
          source: "asr",
        };
        setNotes((prev) => {
          const next = [...prev, entry];
          scheduleSave({ notes: next, asr_engine: ev.engine || "" });
          return next;
        });
        return;
      }
      if (ev.event === "stopped") {
        setRecording(false);
        setPaused(false);
        setMicLevel(0);
        setSysLevel(0);
        const id = meetingIdRef.current;
        if (id && ev.audioPath) {
          void meetingsApi
            .updateMeeting(id, {
              audio_path: ev.audioPath,
              audio_duration_ms: ev.durationMs || 0,
            })
            .then((updated) => {
              if (meetingIdRef.current === id) {
                setMeeting(updated);
                setAudioVersion((v) => v + 1);
                void refreshHistory();
              }
            })
            .catch(() => {});
        }
      }
    });
    return () => {
      off?.();
    };
  }, [scheduleSave, refreshHistory]);

  // Recording elapsed timer
  useEffect(() => {
    if (!recording || paused) return;
    const t = window.setInterval(() => {
      setDurationSec((prev) => prev + 1);
    }, 1000);
    return () => window.clearInterval(t);
  }, [recording, paused]);

  // Auto scroll when new notes arrive while recording
  useEffect(() => {
    if (recording) {
      notesEndRef.current?.scrollIntoView?.({ behavior: "smooth" });
    }
  }, [notes.length, recording]);

  // Periodic background incremental digest every 2 minutes during live recording
  useEffect(() => {
    if (!recording || paused || !autoDigest) return;
    const timer = window.setInterval(() => {
      const id = meetingIdRef.current;
      if (!id || analyzing) return;
      if (notes.length < 3 || notes.length <= lastAnalyzedNoteCountRef.current) return;
      lastAnalyzedNoteCountRef.current = notes.length;
      setAnalyzing(true);
      void meetingsApi
        .analyzeMeeting(id, { mode: "incremental", provider, model })
        .then((res) => {
          if (meetingIdRef.current === id) {
            setMinutes(repairMinutesIfNeeded(res.minutes));
            setMeeting(res.meeting);
          }
        })
        .catch(() => {})
        .finally(() => setAnalyzing(false));
    }, 120_000);
    return () => window.clearInterval(timer);
  }, [recording, paused, autoDigest, notes.length, analyzing, provider, model]);

  const handleCreateNewMeeting = async () => {
    if (recording) {
      toast.error("请先停止当前会议录音");
      return;
    }
    try {
      const created = await meetingsApi.createMeeting({
        title: "",
        session_id: sessionId,
        workspace,
        template: "general",
      });
      hydrateMeeting(created);
      setCopilotAnswer("");
      setAudioWarning("");
      setHistoryOpen(false);
      await refreshHistory();
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "新建会议失败");
    }
  };

  const handleSelectHistory = async (id: string) => {
    if (recording) {
      toast.error("请先停止当前会议录音再切换");
      return;
    }
    try {
      const full = await meetingsApi.getMeeting(id);
      hydrateMeeting(full);
      setCopilotAnswer("");
      setAudioWarning("");
      setHistoryOpen(false);
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "加载历史会议失败");
    }
  };

  const handleDeleteHistory = async (id: string) => {
    try {
      await meetingsApi.deleteMeeting(id);
      const list = await refreshHistory();
      if (meeting?.id === id) {
        if (list.length > 0) {
          const full = await meetingsApi.getMeeting(list[0].id);
          hydrateMeeting(full);
        } else {
          await handleCreateNewMeeting();
        }
      }
      toast.success("已删除会议及关联录音");
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "删除失败");
    }
  };

  const startBrowserFallbackRecording = async (id: string) => {
    if (!navigator.mediaDevices?.getUserMedia || typeof MediaRecorder === "undefined") {
      toast.error("当前浏览器不支持录音，可使用桌面端或手动记录/导入逐字稿");
      return;
    }
    try {
      const stream = await navigator.mediaDevices.getUserMedia({ audio: true });
      const mimeType = MediaRecorder.isTypeSupported("audio/webm;codecs=opus")
        ? "audio/webm;codecs=opus"
        : "audio/webm";
      const rec = new MediaRecorder(stream, { mimeType });
      mediaChunksRef.current = [];
      mediaStartedAtRef.current = Date.now();
      rec.ondataavailable = (ev) => {
        if (ev.data.size > 0) mediaChunksRef.current.push(ev.data);
      };
      rec.onstop = async () => {
        stream.getTracks().forEach((tr) => tr.stop());
        const blob = new Blob(mediaChunksRef.current, { type: mimeType });
        const durMs = Math.max(0, Date.now() - mediaStartedAtRef.current);
        if (blob.size > 0) {
          try {
            const updated = await meetingsApi.uploadMeetingAudio(id, blob, "recording.webm", durMs);
            if (meetingIdRef.current === id) {
              setMeeting(updated);
              setAudioVersion((v) => v + 1);
              void refreshHistory();
            }
            toast.success("原始录音已保存");
          } catch (err) {
            toast.error(err instanceof Error ? err.message : "保存原始录音失败");
          }
        }
      };
      mediaRecorderRef.current = rec;
      rec.start(1000);
      setRecording(true);
      setPaused(false);
      setAudioWarning("浏览器模式仅保留麦克风原始录音；在 macOS 桌面端可开启麦克风 + 系统音频本地实时转写。");
    } catch {
      toast.error("无法访问麦克风，请检查浏览器权限");
    }
  };

  const handleStartRecording = async () => {
    if (!meeting) return;
    setAudioWarning("");
    if (isElectronMeeting && window.electronAPI?.meetingStart) {
      try {
        const res = await window.electronAPI.meetingStart({
          meetingId: meeting.id,
          mic: !micMuted,
          sys: !sysMuted,
          saveAudio: true,
        });
        setRecording(true);
        setPaused(false);
        void meetingsApi.updateMeeting(meeting.id, { status: "active", asr_engine: res.asrEngine || "" });
        void refreshDesktopStatus();
      } catch (e) {
        toast.error(e instanceof Error ? e.message : "启动实时录音失败");
      }
      return;
    }
    await startBrowserFallbackRecording(meeting.id);
  };

  const handleTogglePause = async () => {
    if (!recording) return;
    const nextPaused = !paused;
    setPaused(nextPaused);
    if (isElectronMeeting && window.electronAPI?.meetingControl) {
      await window.electronAPI.meetingControl({ cmd: "pause", paused: nextPaused });
    } else if (mediaRecorderRef.current) {
      if (nextPaused && mediaRecorderRef.current.state === "recording") mediaRecorderRef.current.pause();
      else if (!nextPaused && mediaRecorderRef.current.state === "paused") mediaRecorderRef.current.resume();
    }
  };

  const handleToggleMute = async (channel: "mic" | "sys") => {
    const next = channel === "mic" ? !micMuted : !sysMuted;
    if (channel === "mic") setMicMuted(next);
    else setSysMuted(next);
    if (recording && isElectronMeeting && window.electronAPI?.meetingControl) {
      await window.electronAPI.meetingControl({ cmd: "mute", channel, muted: next });
    }
  };

  const handleStopMeeting = async (generateMinutesAfter = false) => {
    if (!meeting) return;
    let savedAudioPath = "";
    let savedDurationMs = 0;
    if (recording) {
      if (isElectronMeeting && window.electronAPI?.meetingStop) {
        try {
          const res = await window.electronAPI.meetingStop();
          savedAudioPath = res.audioPath || "";
          savedDurationMs = res.durationMs || 0;
        } catch {
          // ignore
        }
      } else if (mediaRecorderRef.current && mediaRecorderRef.current.state !== "inactive") {
        mediaRecorderRef.current.stop();
      }
      setRecording(false);
      setPaused(false);
      setMicLevel(0);
      setSysLevel(0);
    }

    try {
      const updated = await meetingsApi.updateMeeting(meeting.id, {
        title,
        participants: participantsText
          .split(/[、,，\n]/)
          .map((s) => s.trim())
          .filter(Boolean),
        template,
        status: "ended",
        notes,
        minutes,
        duration_seconds: durationSec,
        ...(savedAudioPath ? { audio_path: savedAudioPath, audio_duration_ms: savedDurationMs } : {}),
      });
      setMeeting(updated);
      setAudioVersion((v) => v + 1);
      void refreshHistory();
      if (generateMinutesAfter && notes.length > 0) {
        await handleAnalyze("full");
      } else if (generateMinutesAfter && notes.length === 0) {
        toast.info("当前会议暂无记录，已保存会议状态");
      }
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "结束会议失败");
    }
  };

  const handleAddNote = () => {
    const content = inputText.trim();
    if (!content || !meeting) return;
    const now = new Date();
    const ts = `${String(now.getHours()).padStart(2, "0")}:${String(now.getMinutes()).padStart(2, "0")}`;
    const entry: MeetingNote = {
      id: `note-${Date.now()}`,
      timestamp: ts,
      offset_ms: recording ? durationSec * 1000 : 0,
      speaker: inputSpeaker.trim() || "我",
      channel: "note",
      content,
      tag: "",
      source: "manual",
    };
    const next = [...notes, entry];
    setNotes(next);
    setInputText("");
    scheduleSave({ notes: next });
  };

  const handleSetNoteTag = (id: string, tag: MeetingTag) => {
    const next = notes.map((n) => (n.id === id ? { ...n, tag: n.tag === tag ? "" : tag } : n));
    setNotes(next);
    scheduleSave({ notes: next });
  };

  const handleDeleteNote = (id: string) => {
    const next = notes.filter((n) => n.id !== id);
    setNotes(next);
    scheduleSave({ notes: next });
  };

  const handleRenameSpeaker = (noteId: string, renameAllSameChannel = false) => {
    const val = editingSpeakerValue.trim();
    setEditingSpeakerId(null);
    if (!val) return;
    const target = notes.find((n) => n.id === noteId);
    if (!target) return;
    const next = notes.map((n) => {
      if (n.id === noteId) return { ...n, speaker: val };
      if (renameAllSameChannel && n.speaker === target.speaker && n.channel === target.channel) {
        return { ...n, speaker: val };
      }
      return n;
    });
    setNotes(next);
    scheduleSave({ notes: next });
  };

  const handleImportSubmit = async () => {
    if (!meeting || !importText.trim()) return;
    try {
      const res = await meetingsApi.importTranscript(meeting.id, importText);
      hydrateMeeting(res.meeting);
      setImportText("");
      setImportOpen(false);
      toast.success(`已导入 ${res.imported_count} 条记录`);
      void refreshHistory();
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "导入失败");
    }
  };

  const handleAnalyze = async (mode: "full" | "incremental") => {
    if (!meeting) return;
    if (notes.length === 0) {
      toast.error("会议记录为空，请先录音、手动记要点或导入逐字稿");
      return;
    }
    setAnalyzing(true);
    try {
      // Flush latest local edits before analyzing
      await meetingsApi.updateMeeting(meeting.id, {
        title,
        participants: participantsText
          .split(/[、,，\n]/)
          .map((s) => s.trim())
          .filter(Boolean),
        template,
        notes,
        duration_seconds: durationSec,
      });
      const res = await meetingsApi.analyzeMeeting(meeting.id, { mode, provider, model });
      setMinutes(repairMinutesIfNeeded(res.minutes));
      setMeeting(res.meeting);
      setEditingSummary(false);
      lastAnalyzedNoteCountRef.current = notes.length;
      void refreshHistory();
      toast.success(mode === "incremental" ? "已增量更新会议纪要" : "结构化会议纪要已生成");
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "生成纪要失败");
    } finally {
      setAnalyzing(false);
    }
  };

  const handleAskCopilot = async (customQuestion?: string) => {
    if (!meeting) return;
    const q = (customQuestion ?? copilotQuestion).trim();
    if (!q) return;
    if (notes.length === 0) {
      toast.error("暂无会议记录，请先录音或记下要点");
      return;
    }
    setCopilotLoading(true);
    try {
      await meetingsApi.updateMeeting(meeting.id, { notes });
      const res = await meetingsApi.askMeetingCopilot(meeting.id, { question: q, provider, model });
      setCopilotAnswer(res.answer);
      if (!customQuestion) setCopilotQuestion("");
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "会中提问失败");
    } finally {
      setCopilotLoading(false);
    }
  };

  const handleToggleActionItem = (id: string) => {
    const items = (minutes.action_items || []).map((it) =>
      it.id === id ? { ...it, checked: !(it.checked ?? true) } : it,
    );
    const next = { ...minutes, action_items: items };
    setMinutes(next);
    scheduleSave({ minutes: next });
  };

  const handleCreateTasks = async () => {
    if (!meeting) return;
    const pendingIds = (minutes.action_items || [])
      .filter((it) => (it.checked ?? true) && !it.task_id)
      .map((it) => it.id);
    if (pendingIds.length === 0) {
      toast.info("没有需要新建任务的已勾选行动项");
      return;
    }
    setCreatingTasks(true);
    try {
      await meetingsApi.updateMeeting(meeting.id, { minutes });
      const res = await meetingsApi.createMeetingTasks(meeting.id, pendingIds);
      hydrateMeeting(res.meeting);
      toast.success(`已创建 ${res.created.length} 条持久化任务`);
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "创建任务失败");
    } finally {
      setCreatingTasks(false);
    }
  };

  const handleSaveMemories = async () => {
    if (!meeting) return;
    const decisions = minutes.decisions || [];
    if (decisions.length === 0) {
      toast.info("暂无关键决策可写入记忆");
      return;
    }
    setSavingMemories(true);
    try {
      const res = await meetingsApi.saveMeetingMemories(meeting.id, decisions);
      toast.success(`已将 ${res.saved} 条关键决策写入记忆`);
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "写入记忆失败");
    } finally {
      setSavingMemories(false);
    }
  };

  const handleExport = async (format: "md" | "docx") => {
    if (!meeting) return;
    setExporting(format);
    try {
      await meetingsApi.updateMeeting(meeting.id, { title, notes, minutes, duration_seconds: durationSec });
      const res = await meetingsApi.exportMeeting(meeting.id, format);
      toast.success(`已导出到：${res.path}`);
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "导出失败");
    } finally {
      setExporting("");
    }
  };

  const seekAudio = (offsetMs?: number) => {
    if (!audioRef.current || offsetMs == null) return;
    audioRef.current.currentTime = Math.max(0, offsetMs / 1000);
    void audioRef.current.play().catch(() => {});
  };

  const filteredNotes = useMemo(() => {
    const q = searchQuery.trim().toLowerCase();
    return notes.filter((n) => {
      if (tagFilter === "note" && n.channel !== "note") return false;
      if (tagFilter !== "all" && tagFilter !== "note" && n.tag !== tagFilter) return false;
      if (q && !n.content.toLowerCase().includes(q) && !n.speaker.toLowerCase().includes(q)) return false;
      return true;
    });
  }, [notes, searchQuery, tagFilter]);

  const uncheckedPendingTasksCount = useMemo(
    () => (minutes.action_items || []).filter((it) => (it.checked ?? true) && !it.task_id).length,
    [minutes.action_items],
  );

  const asrBadge = desktopStatus
    ? desktopStatus.asrMode === "precise"
      ? "Qwen 1.7B 本机"
      : desktopStatus.asrMode === "light"
        ? "Qwen 0.6B 本机"
        : "未装 Qwen 模型"
    : "浏览器录音";

  if (loading) {
    return (
      <div className={cn("flex items-center justify-center h-full text-xs text-[var(--text-tertiary)] gap-2", className)}>
        <Loader2 size={15} className="motion-safe:animate-spin text-[var(--brand)]" />
        <span>加载会议工作台…</span>
      </div>
    );
  }

  return (
    <div className={cn("flex flex-col h-full bg-[var(--bg-primary)] text-[var(--text-primary)] overflow-hidden", className)}>
      {/* ── Top Control Bar ── */}
      <div className="px-3 py-2 border-b border-[var(--border)] bg-[var(--bg-secondary)]/85 shrink-0 space-y-2">
        <div className="flex flex-wrap items-center gap-2">
          {/* Live recording controls */}
          {!recording ? (
            <button
              type="button"
              onClick={() => void handleStartRecording()}
              className="inline-flex items-center gap-1.5 px-2.5 py-1.5 rounded-lg text-xs font-medium bg-[var(--brand)] text-white hover:brightness-110 transition-all shrink-0 cursor-pointer"
            >
              <Mic size={13} />
              <span>开始实时转写</span>
            </button>
          ) : (
            <div className="inline-flex items-center gap-1 shrink-0">
              <button
                type="button"
                onClick={() => void handleTogglePause()}
                className="inline-flex items-center gap-1 px-2 py-1.5 rounded-lg text-xs font-medium bg-[var(--bg-tertiary)] border border-[var(--border)] hover:bg-[var(--bg-primary)] transition-colors cursor-pointer"
              >
                {paused ? <Play size={12} /> : <Pause size={12} />}
                <span>{paused ? "继续" : "暂停"}</span>
              </button>
              <button
                type="button"
                onClick={() => void handleStopMeeting(true)}
                className="inline-flex items-center gap-1 px-2.5 py-1.5 rounded-lg text-xs font-medium bg-[var(--danger-bg)] border border-[var(--danger-border)] text-[var(--danger)] hover:brightness-110 transition-colors cursor-pointer"
              >
                <Square size={11} />
                <span>结束并出纪要</span>
              </button>
            </div>
          )}

          {/* Live timer + dual-channel meters & mute toggles */}
          <div className="inline-flex items-center gap-2 px-2 py-1 rounded-lg bg-[var(--bg-primary)] border border-[var(--border-subtle)] text-[11px] tabular-nums shrink-0">
            <span className={cn("size-2 rounded-full", recording && !paused ? "bg-[var(--danger)] motion-safe:animate-pulse" : "bg-[var(--text-tertiary)]/50")} />
            <span className="font-mono text-[var(--text-primary)]">{formatDuration(durationSec)}</span>
            <span className="h-3 w-px bg-[var(--border)]" />
            <button
              type="button"
              onClick={() => void handleToggleMute("mic")}
              title={micMuted ? "开启麦克风（我）" : "静音麦克风（我）"}
              className={cn(
                "inline-flex items-center gap-1 rounded px-1 py-0.5 transition-colors cursor-pointer",
                micMuted ? "text-[var(--danger)] bg-[var(--danger-bg)]" : "text-[var(--text-secondary)] hover:text-[var(--text-primary)]",
              )}
            >
              {micMuted ? <MicOff size={11} /> : <Mic size={11} />}
              <span>我</span>
              <LevelMeter level={micLevel} muted={micMuted || !recording || paused} />
            </button>
            {isElectronMeeting && (
              <button
                type="button"
                onClick={() => void handleToggleMute("sys")}
                title={sysMuted ? "开启系统音频（对方）" : "静音系统音频（对方）"}
                className={cn(
                  "inline-flex items-center gap-1 rounded px-1 py-0.5 transition-colors cursor-pointer",
                  sysMuted ? "text-[var(--danger)] bg-[var(--danger-bg)]" : "text-[var(--text-secondary)] hover:text-[var(--text-primary)]",
                )}
              >
                {sysMuted ? <VolumeX size={11} /> : <Volume2 size={11} />}
                <span>对方</span>
                <LevelMeter level={sysLevel} muted={sysMuted || !recording || paused} />
              </button>
            )}
          </div>

          {/* Title input */}
          <input
            value={title}
            onChange={(e) => {
              setTitle(e.target.value);
              scheduleSave({ title: e.target.value });
            }}
            placeholder="输入会议主题…"
            className="flex-1 min-w-[140px] bg-transparent text-sm font-medium text-[var(--text-primary)] border-0 outline-none placeholder:text-[var(--text-tertiary)]"
          />

          {/* Right tools: template + history + new */}
          <div className="flex items-center gap-1.5 ml-auto shrink-0">
            <span className="hidden lg:inline-flex items-center px-1.5 py-0.5 rounded-full text-[10px] font-medium bg-[var(--bg-tertiary)] text-[var(--text-secondary)] border border-[var(--border-subtle)]">
              {asrBadge}
            </span>
            <select
              aria-label="会议模板"
              value={template}
              onChange={(e) => {
                const next = e.target.value as MeetingTemplate;
                setTemplate(next);
                scheduleSave({ template: next });
              }}
              className="h-7 px-2 rounded-md text-[11px] bg-[var(--bg-primary)] border border-[var(--border)] text-[var(--text-secondary)] outline-none"
            >
              {TEMPLATE_OPTIONS.map((opt) => (
                <option key={opt.id} value={opt.id}>
                  {opt.label}
                </option>
              ))}
            </select>
            <div className="relative">
              <button
                type="button"
                onClick={() => {
                  setHistoryOpen((v) => !v);
                  if (!historyOpen) void refreshHistory();
                }}
                className="inline-flex items-center gap-1 h-7 px-2 rounded-md text-[11px] bg-[var(--bg-primary)] border border-[var(--border)] text-[var(--text-secondary)] hover:text-[var(--text-primary)] cursor-pointer"
              >
                <History size={12} />
                <span>历史 ({history.length})</span>
                <ChevronDown size={11} />
              </button>
              {historyOpen && (
                <div className="absolute right-0 mt-1 w-72 max-h-80 overflow-y-auto rounded-xl border border-[var(--border)] bg-[var(--bg-elevated)] shadow-lg z-30 p-1.5 space-y-1">
                  <button
                    type="button"
                    onClick={() => void handleCreateNewMeeting()}
                    className="w-full flex items-center gap-1.5 px-2.5 py-1.5 rounded-lg text-xs font-medium text-[var(--brand)] hover:bg-[var(--bg-secondary)] cursor-pointer"
                  >
                    <Plus size={13} />
                    <span>新建空白会议</span>
                  </button>
                  <div className="h-px bg-[var(--border-subtle)] my-1" />
                  {history.map((item) => (
                    <div
                      key={item.id}
                      className={cn(
                        "flex items-center gap-1.5 px-2 py-1.5 rounded-lg text-xs transition-colors",
                        item.id === meeting?.id ? "bg-[var(--bg-secondary)] font-medium" : "hover:bg-[var(--bg-secondary)]/70",
                      )}
                    >
                      <button
                        type="button"
                        onClick={() => void handleSelectHistory(item.id)}
                        className="flex-1 min-w-0 text-left cursor-pointer"
                      >
                        <div className="truncate text-[var(--text-primary)]">{item.title || "未命名会议"}</div>
                        <div className="text-[10px] text-[var(--text-tertiary)] flex items-center gap-1.5 mt-0.5 tabular-nums">
                          <span>{item.note_count} 条记录</span>
                          {item.has_audio && <span>· 含原音</span>}
                          {item.has_minutes && <span>· 有纪要</span>}
                        </div>
                      </button>
                      <button
                        type="button"
                        aria-label="删除会议"
                        onClick={() => void handleDeleteHistory(item.id)}
                        className="p-1 rounded text-[var(--text-tertiary)] hover:text-[var(--danger)] hover:bg-[var(--danger-bg)] cursor-pointer"
                      >
                        <Trash2 size={12} />
                      </button>
                    </div>
                  ))}
                </div>
              )}
            </div>
          </div>
        </div>

        {/* Meta row: participants + save status + permission/ASR warnings */}
        <div className="flex flex-wrap items-center gap-2 text-[11px] text-[var(--text-tertiary)]">
          <Users size={12} className="shrink-0" />
          <input
            value={participantsText}
            onChange={(e) => {
              setParticipantsText(e.target.value);
              scheduleSave({
                participants: e.target.value
                  .split(/[、,，\n]/)
                  .map((s) => s.trim())
                  .filter(Boolean),
              });
            }}
            placeholder="参会人（顿号或逗号分隔，如：我、张三、李四）"
            className="flex-1 min-w-[160px] bg-transparent border-0 outline-none text-[var(--text-secondary)] placeholder:text-[var(--text-tertiary)]/60"
          />
          <span className="shrink-0 text-[10.5px]">
            {savingState === "saving" ? "保存中…" : savingState === "saved" ? "已自动保存" : ""}
          </span>
        </div>

        {/* Permission / ASR / Fallback warnings */}
        {(audioWarning ||
          (desktopStatus && (!desktopStatus.screenPermission || desktopStatus.micPermission === "denied" || !desktopStatus.asrReady))) && (
          <div className="flex flex-wrap items-center gap-2 rounded-lg border border-[var(--border)] bg-[var(--bg-primary)] px-2.5 py-1.5 text-[11px] text-[var(--text-secondary)]">
            <AlertCircle size={13} className="text-[var(--warning,#e5a93c)] shrink-0" />
            <span className="flex-1 min-w-[180px]">
              {audioWarning ||
                (desktopStatus?.micPermission === "denied"
                  ? "未授予麦克风权限，无法采集你的发言。"
                  : !desktopStatus?.screenPermission
                    ? "未授予「屏幕与系统录音」权限，系统音频（对方声音）将不可用。"
                    : "尚未安装本地 Qwen 语音模型，安装后即可开启离线高精度双通道转写。")}
            </span>
            {desktopStatus && desktopStatus.micPermission === "denied" && (
              <button
                type="button"
                onClick={() => void window.electronAPI?.meetingOpenSettings?.("microphone")}
                className="inline-flex items-center gap-1 px-2 py-0.5 rounded bg-[var(--bg-tertiary)] border border-[var(--border)] hover:text-[var(--text-primary)] cursor-pointer"
              >
                <Settings size={11} />
                麦克风权限
              </button>
            )}
            {desktopStatus && !desktopStatus.screenPermission && (
              <button
                type="button"
                onClick={() => void window.electronAPI?.meetingOpenSettings?.("screenRecording")}
                className="inline-flex items-center gap-1 px-2 py-0.5 rounded bg-[var(--bg-tertiary)] border border-[var(--border)] hover:text-[var(--text-primary)] cursor-pointer"
              >
                <Settings size={11} />
                系统录音权限
              </button>
            )}
            {desktopStatus && !desktopStatus.asrReady && (
              <button
                type="button"
                onClick={() => {
                  window.location.hash = "#/settings/voice";
                }}
                className="inline-flex items-center gap-1 px-2 py-0.5 rounded bg-[var(--brand-bg,var(--bg-tertiary))] text-[var(--brand)] border border-[var(--brand)]/30 cursor-pointer"
              >
                下载本地 Qwen 模型
              </button>
            )}
          </div>
        )}

        {/* Retained Raw Audio Playback Bar */}
        {meeting?.has_audio && (
          <div className="flex flex-wrap items-center gap-2 rounded-lg border border-[var(--border-subtle)] bg-[var(--bg-primary)] px-2.5 py-1.5">
            <Volume2 size={13} className="text-[var(--brand)] shrink-0" />
            <span className="text-[11px] font-medium text-[var(--text-secondary)] shrink-0">
              原始录音
              {meeting.audio_size_bytes > 0 && ` (${formatBytes(meeting.audio_size_bytes)})`}
            </span>
            <audio
              key={`${meeting.id}-${audioVersion}`}
              ref={audioRef}
              controls
              preload="metadata"
              src={meetingsApi.getMeetingAudioUrl(meeting.id)}
              className="h-7 flex-1 min-w-[180px]"
            />
            <a
              href={meetingsApi.getMeetingAudioUrl(meeting.id)}
              download={`${meeting.title || "meeting"}.wav`}
              className="inline-flex items-center gap-1 px-2 py-1 rounded text-[11px] text-[var(--text-secondary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-secondary)]"
            >
              <Download size={12} />
              下载
            </a>
          </div>
        )}
      </div>

      {/* Narrow-screen tab switcher */}
      <div className="flex lg:hidden border-b border-[var(--border)] bg-[var(--bg-secondary)]/50 px-3 pt-1 gap-2 shrink-0">
        {(
          [
            ["transcript", `逐字稿与速记 (${notes.length})`],
            ["minutes", "结构化纪要 & 陪跑"],
          ] as const
        ).map(([id, label]) => (
          <button
            key={id}
            type="button"
            onClick={() => setMobileTab(id)}
            className={cn(
              "px-2.5 py-1.5 text-xs font-medium border-b-2 transition-colors cursor-pointer",
              mobileTab === id
                ? "border-[var(--brand)] text-[var(--text-primary)]"
                : "border-transparent text-[var(--text-tertiary)] hover:text-[var(--text-secondary)]",
            )}
          >
            {label}
          </button>
        ))}
      </div>

      {/* ── Main Two-Column Workspace ── */}
      <div className="flex-1 min-h-0 flex overflow-hidden">
        {/* LEFT PANE: Live Dual-Channel Transcript + Manual Notes */}
        <div
          className={cn(
            "flex-1 min-w-0 flex flex-col border-r border-[var(--border)]",
            mobileTab !== "transcript" && "hidden lg:flex",
          )}
        >
          {/* Filter + Import bar */}
          <div className="px-3 py-2 border-b border-[var(--border-subtle)] flex flex-wrap items-center gap-1.5 bg-[var(--bg-secondary)]/30 shrink-0">
            <div className="relative flex-1 min-w-[120px]">
              <Search size={12} className="absolute left-2 top-1/2 -translate-y-1/2 text-[var(--text-tertiary)]" />
              <input
                value={searchQuery}
                onChange={(e) => setSearchQuery(e.target.value)}
                placeholder="搜索发言或关键词…"
                className="w-full h-7 pl-7 pr-2 rounded-md bg-[var(--bg-primary)] border border-[var(--border)] text-[11.5px] outline-none"
              />
            </div>
            {(["all", "decision", "todo", "question", "note"] as const).map((f) => (
              <button
                key={f}
                type="button"
                onClick={() => setTagFilter(f)}
                className={cn(
                  "px-2 py-1 rounded-md text-[10.5px] transition-colors cursor-pointer",
                  tagFilter === f
                    ? "bg-[var(--bg-tertiary)] text-[var(--text-primary)] font-medium"
                    : "text-[var(--text-tertiary)] hover:text-[var(--text-secondary)]",
                )}
              >
                {f === "all" ? "全部" : f === "note" ? "手记" : TAG_META[f].label}
              </button>
            ))}
            <button
              type="button"
              onClick={() => setImportOpen((v) => !v)}
              className="inline-flex items-center gap-1 px-2 py-1 rounded-md text-[11px] bg-[var(--bg-primary)] border border-[var(--border)] text-[var(--text-secondary)] hover:text-[var(--text-primary)] cursor-pointer"
            >
              <Upload size={11} />
              <span>导入逐字稿</span>
            </button>
          </div>

          {importOpen && (
            <div className="px-3 py-2.5 border-b border-[var(--border)] bg-[var(--bg-secondary)]/70 space-y-2 shrink-0">
              <div className="flex items-center justify-between text-[11.5px] font-medium">
                <span>批量粘贴会议记录 / 逐字稿（自动识别时间与发言人）</span>
                <button type="button" onClick={() => setImportOpen(false)} className="text-[var(--text-tertiary)] hover:text-[var(--text-primary)]">
                  <X size={13} />
                </button>
              </div>
              <textarea
                value={importText}
                onChange={(e) => setImportText(e.target.value)}
                rows={4}
                placeholder={"例如：\n[14:02] 张三: 下周五前完成压测\n[14:03] 我: 收到，我来跟进"}
                className="w-full rounded-lg bg-[var(--bg-primary)] border border-[var(--border)] p-2 text-xs outline-none resize-y"
              />
              <div className="flex justify-end gap-1.5">
                <button
                  type="button"
                  onClick={() => setImportOpen(false)}
                  className="px-2.5 py-1 rounded-md text-xs border border-[var(--border)] text-[var(--text-secondary)]"
                >
                  取消
                </button>
                <button
                  type="button"
                  disabled={!importText.trim()}
                  onClick={() => void handleImportSubmit()}
                  className="px-2.5 py-1 rounded-md text-xs bg-[var(--brand)] text-white disabled:opacity-40 cursor-pointer"
                >
                  解析并导入
                </button>
              </div>
            </div>
          )}

          {/* Timeline */}
          <div className="flex-1 overflow-y-auto px-3 py-2.5 space-y-2">
            {filteredNotes.length === 0 && (
              <div className="h-full flex flex-col items-center justify-center text-center px-6 py-10 text-[var(--text-tertiary)] space-y-2">
                <Mic size={22} className="opacity-45" />
                <p className="text-xs font-medium text-[var(--text-secondary)]">
                  {notes.length === 0 ? "点击左上角「开始实时转写」，或在下方随手记录要点" : "没有匹配的记录"}
                </p>
                {notes.length === 0 && (
                  <p className="text-[11px] max-w-xs leading-relaxed">
                    开会时同步采集麦克风（我）与系统音频（对方），所有原始录音与文字自动留存在本机；你手记的要点会在生成纪要时获得更高权重。
                  </p>
                )}
              </div>
            )}

            {filteredNotes.map((note) => {
              const isMe = note.channel === "me";
              const isManual = note.channel === "note";
              const offsetLabel = formatOffset(note.offset_ms);
              return (
                <div
                  key={note.id}
                  className={cn(
                    "group rounded-lg px-2.5 py-2 text-[12.5px] border transition-colors",
                    isManual
                      ? "bg-[var(--warning-bg,var(--bg-secondary))]/45 border-[var(--border)] border-l-2 border-l-[var(--warning,#e5a93c)]"
                      : isMe
                        ? "bg-[var(--brand-bg,var(--bg-secondary))]/35 border-[var(--border-subtle)]"
                        : "bg-[var(--bg-secondary)]/45 border-[var(--border-subtle)]",
                  )}
                >
                  <div className="flex items-center gap-1.5 flex-wrap mb-1">
                    {meeting?.has_audio && offsetLabel ? (
                      <button
                        type="button"
                        onClick={() => seekAudio(note.offset_ms)}
                        title="点击跳转到此处回听原音"
                        className="inline-flex items-center gap-0.5 text-[10.5px] font-mono text-[var(--brand)] hover:underline cursor-pointer"
                      >
                        <Clock size={10} />
                        {offsetLabel}
                      </button>
                    ) : (
                      <span className="text-[10.5px] font-mono text-[var(--text-tertiary)]">{note.timestamp}</span>
                    )}

                    {editingSpeakerId === note.id ? (
                      <span className="inline-flex items-center gap-1">
                        <input
                          autoFocus
                          value={editingSpeakerValue}
                          onChange={(e) => setEditingSpeakerValue(e.target.value)}
                          onKeyDown={(e) => {
                            if (e.key === "Enter") handleRenameSpeaker(note.id, e.shiftKey);
                            if (e.key === "Escape") setEditingSpeakerId(null);
                          }}
                          className="h-5 w-24 px-1.5 rounded bg-[var(--bg-primary)] border border-[var(--brand)] text-[11px] outline-none"
                        />
                        <button
                          type="button"
                          onClick={() => handleRenameSpeaker(note.id, true)}
                          className="text-[10px] text-[var(--brand)] hover:underline"
                          title="重命名同通道所有发言"
                        >
                          全部替换
                        </button>
                      </span>
                    ) : (
                      <button
                        type="button"
                        onClick={() => {
                          setEditingSpeakerId(note.id);
                          setEditingSpeakerValue(note.speaker);
                        }}
                        title="点击修改发言人"
                        className={cn(
                          "px-1.5 py-px rounded text-[10.5px] font-medium cursor-pointer",
                          isManual
                            ? "bg-[var(--warning-bg,var(--bg-tertiary))] text-[var(--warning,#e5a93c)]"
                            : isMe
                              ? "bg-[var(--brand-bg,var(--bg-tertiary))] text-[var(--brand)]"
                              : "bg-[var(--bg-tertiary)] text-[var(--text-secondary)]",
                        )}
                      >
                        {isManual ? `笔记 · ${note.speaker}` : note.speaker}
                      </button>
                    )}

                    {note.tag && TAG_META[note.tag] && (
                      <span className={cn("px-1.5 py-px rounded-full text-[10px] border", TAG_META[note.tag].tone)}>
                        #{TAG_META[note.tag].label}
                      </span>
                    )}

                    {/* Hover quick tag & delete actions */}
                    <div className="ml-auto flex items-center gap-0.5 opacity-0 group-hover:opacity-100 focus-within:opacity-100 transition-opacity">
                      {(["decision", "todo", "question", "highlight"] as const).map((tg) => (
                        <button
                          key={tg}
                          type="button"
                          onClick={() => handleSetNoteTag(note.id, tg)}
                          className={cn(
                            "px-1 py-0.5 rounded text-[10px] hover:bg-[var(--bg-tertiary)] cursor-pointer",
                            note.tag === tg ? "text-[var(--brand)] font-medium" : "text-[var(--text-tertiary)]",
                          )}
                          title={`标记为${TAG_META[tg].label}`}
                        >
                          {TAG_META[tg].label}
                        </button>
                      ))}
                      <button
                        type="button"
                        aria-label="删除记录"
                        onClick={() => handleDeleteNote(note.id)}
                        className="p-0.5 rounded text-[var(--text-tertiary)] hover:text-[var(--danger)] cursor-pointer"
                      >
                        <Trash2 size={11} />
                      </button>
                    </div>
                  </div>
                  <p className="text-[var(--text-primary)] leading-relaxed whitespace-pre-wrap break-words select-text">
                    {note.content}
                  </p>
                </div>
              );
            })}
            <div ref={notesEndRef} />
          </div>

          {/* Quick manual note composer */}
          <div className="px-3 py-2 border-t border-[var(--border)] bg-[var(--bg-secondary)]/70 shrink-0">
            <div className="flex items-center gap-2 mb-1 text-[11px] text-[var(--text-tertiary)]">
              <Bookmark size={11} className="text-[var(--warning,#e5a93c)]" />
              <span>快捷速记（生成纪要时高权重保留）</span>
              <input
                value={inputSpeaker}
                onChange={(e) => setInputSpeaker(e.target.value)}
                placeholder="发言人"
                className="ml-auto w-20 text-right bg-transparent border-0 outline-none text-[var(--text-secondary)]"
              />
            </div>
            <div className="flex gap-2">
              <textarea
                value={inputText}
                onChange={(e) => setInputText(e.target.value)}
                onKeyDown={(e) => {
                  if (e.key === "Enter" && !e.shiftKey) {
                    e.preventDefault();
                    handleAddNote();
                  }
                }}
                placeholder="记下你的关键想法、拍板结论或待办…（Enter 添加）"
                rows={2}
                className="flex-1 bg-[var(--bg-primary)] text-xs text-[var(--text-primary)] px-2.5 py-1.5 rounded-lg border border-[var(--border)] resize-none outline-none focus:border-[var(--brand)]"
              />
              <button
                type="button"
                onClick={handleAddNote}
                disabled={!inputText.trim()}
                aria-label="添加速记"
                className="self-end px-2.5 py-2 rounded-lg bg-[var(--brand)] text-white hover:brightness-110 disabled:opacity-40 transition-all cursor-pointer"
              >
                <Send size={13} />
              </button>
            </div>
          </div>
        </div>

        {/* RIGHT PANE: Structured Minutes + Live Copilot + Follow-ups */}
        <div
          className={cn(
            "w-full lg:w-[44%] lg:min-w-[320px] lg:max-w-[500px] flex flex-col bg-[var(--bg-secondary)]/20 overflow-hidden",
            mobileTab !== "minutes" && "hidden lg:flex",
          )}
        >
          {/* Minutes header */}
          <div className="px-3 py-2 border-b border-[var(--border-subtle)] flex flex-wrap items-center justify-between gap-1.5 bg-[var(--bg-secondary)]/45 shrink-0">
            <div className="flex items-center gap-1.5 text-xs font-semibold">
              <Sparkles size={13} className="text-[var(--brand)]" />
              <span>结构化纪要</span>
            </div>
            <div className="flex items-center gap-1.5">
              <label className="inline-flex items-center gap-1 text-[10.5px] text-[var(--text-tertiary)] cursor-pointer select-none">
                <input
                  type="checkbox"
                  checked={autoDigest}
                  onChange={(e) => setAutoDigest(e.target.checked)}
                />
                自动刷新
              </label>
              <button
                type="button"
                disabled={analyzing || notes.length === 0}
                onClick={() => void handleAnalyze(minutes.summary ? "incremental" : "full")}
                className="inline-flex items-center gap-1 px-2 py-1 rounded-md text-[11px] font-medium bg-[var(--brand-bg,var(--bg-tertiary))] text-[var(--brand)] border border-[var(--brand)]/35 hover:border-[var(--brand)] disabled:opacity-45 cursor-pointer"
              >
                {analyzing ? <Loader2 size={11} className="motion-safe:animate-spin" /> : <Sparkles size={11} />}
                <span>{minutes.summary ? "更新纪要" : "生成纪要"}</span>
              </button>
            </div>
          </div>

          {/* Scrollable structured minutes + copilot */}
          <div className="flex-1 overflow-y-auto px-3 py-3 space-y-3 text-xs">
            {!minutes.summary && !(minutes.action_items?.length) && !(minutes.decisions?.length) && !(minutes.highlights?.length) ? (
              <div className="rounded-xl border border-dashed border-[var(--border)] bg-[var(--bg-primary)]/50 p-5 text-center text-[var(--text-tertiary)] space-y-1.5">
                <FileText size={20} className="mx-auto opacity-45" />
                <p className="text-[12.5px] font-medium text-[var(--text-secondary)]">暂无结构化纪要</p>
                <p className="text-[11px] leading-relaxed">录音或记下要点后，点击「生成纪要」即可自动提炼摘要、决策、行动项与待确认问题（不会污染主对话）。</p>
              </div>
            ) : (
              <>
                {/* Compact overview strip */}
                <div className="flex flex-wrap items-center gap-1.5 px-0.5 text-[10.5px] text-[var(--text-tertiary)] tabular-nums">
                  <span className="inline-flex items-center gap-1 px-2 py-0.5 rounded-full bg-[var(--bg-primary)] border border-[var(--border-subtle)]">
                    <span className="size-1.5 rounded-full bg-[var(--brand)]" />
                    决策 <strong className="text-[var(--text-primary)] font-medium">{minutes.decisions?.length || 0}</strong>
                  </span>
                  <span className="inline-flex items-center gap-1 px-2 py-0.5 rounded-full bg-[var(--bg-primary)] border border-[var(--border-subtle)]">
                    <span className="size-1.5 rounded-full bg-[var(--success)]" />
                    行动项 <strong className="text-[var(--text-primary)] font-medium">{minutes.action_items?.length || 0}</strong>
                  </span>
                  {(minutes.highlights?.length || 0) > 0 && (
                    <span className="inline-flex items-center gap-1 px-2 py-0.5 rounded-full bg-[var(--bg-primary)] border border-[var(--border-subtle)]">
                      <span className="size-1.5 rounded-full bg-purple-400" />
                      要点 <strong className="text-[var(--text-primary)] font-medium">{minutes.highlights?.length || 0}</strong>
                    </span>
                  )}
                  {(minutes.open_questions?.length || 0) > 0 && (
                    <span className="inline-flex items-center gap-1 px-2 py-0.5 rounded-full bg-[var(--bg-primary)] border border-[var(--border-subtle)]">
                      <span className="size-1.5 rounded-full bg-[var(--warning,#e5a93c)]" />
                      待确认 <strong className="text-[var(--text-primary)] font-medium">{minutes.open_questions?.length || 0}</strong>
                    </span>
                  )}
                </div>

                {/* Summary */}
                <section className="rounded-xl border border-[var(--border)] border-l-[3px] border-l-[var(--brand)] bg-[var(--bg-primary)] p-3 space-y-2 shadow-[0_1px_2px_rgba(0,0,0,0.02)]">
                  <div className="flex items-center justify-between gap-2">
                    <span className="text-[11.5px] font-semibold text-[var(--text-primary)] flex items-center gap-1.5">
                      <FileText size={12} className="text-[var(--brand)]" />
                      核心摘要
                    </span>
                    <button
                      type="button"
                      onClick={() => setEditingSummary((v) => !v)}
                      className="inline-flex items-center gap-1 px-1.5 py-0.5 rounded text-[10.5px] text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-secondary)] transition-colors cursor-pointer"
                    >
                      <Pencil size={10} />
                      <span>{editingSummary ? "完成" : "编辑"}</span>
                    </button>
                  </div>
                  {editingSummary ? (
                    <textarea
                      autoFocus
                      value={minutes.summary || ""}
                      onChange={(e) => {
                        const next = { ...minutes, summary: e.target.value };
                        setMinutes(next);
                        scheduleSave({ minutes: next });
                      }}
                      rows={5}
                      className="w-full rounded-lg bg-[var(--bg-secondary)]/55 border border-[var(--brand)]/50 px-2.5 py-2 text-[12.5px] leading-[1.7] text-[var(--text-primary)] outline-none resize-y"
                    />
                  ) : (
                    <p
                      onDoubleClick={() => setEditingSummary(true)}
                      title="双击可编辑摘要"
                      className="text-[12.5px] leading-[1.75] text-[var(--text-primary)] whitespace-pre-wrap break-words select-text"
                    >
                      {minutes.summary || "暂无摘要"}
                    </p>
                  )}
                </section>

                {/* Decisions */}
                <section className="rounded-xl border border-[var(--border)] bg-[var(--bg-primary)] p-3 space-y-2 shadow-[0_1px_2px_rgba(0,0,0,0.02)]">
                  <div className="flex items-center justify-between gap-2">
                    <span className="text-[11.5px] font-semibold text-[var(--text-primary)] flex items-center gap-1.5">
                      <Tag size={12} className="text-[var(--brand)]" />
                      关键决策
                      <span className="text-[10.5px] font-normal text-[var(--text-tertiary)] tabular-nums">
                        ({minutes.decisions?.length || 0})
                      </span>
                    </span>
                    {(minutes.decisions?.length || 0) > 0 && (
                      <button
                        type="button"
                        disabled={savingMemories}
                        onClick={() => void handleSaveMemories()}
                        className="inline-flex items-center gap-1 px-2 py-0.5 rounded-md text-[10.5px] bg-[var(--bg-secondary)] border border-[var(--border)] text-[var(--text-secondary)] hover:text-[var(--text-primary)] hover:border-[var(--border-strong)] transition-colors cursor-pointer"
                      >
                        <Brain size={11} />
                        <span>{savingMemories ? "写入中…" : "存入记忆"}</span>
                      </button>
                    )}
                  </div>
                  {(minutes.decisions || []).length === 0 ? (
                    <p className="text-[11px] text-[var(--text-tertiary)] py-0.5">暂无明确拍板决策</p>
                  ) : (
                    <ol className="divide-y divide-[var(--border-subtle)]/70">
                      {(minutes.decisions || []).map((d, idx) => (
                        <li key={idx} className="flex items-start gap-2 py-1.5 first:pt-0.5 last:pb-0.5 text-[12px] leading-[1.65]">
                          <span className="mt-0.5 size-4 rounded-full bg-[var(--brand-bg,var(--bg-tertiary))] text-[var(--brand)] text-[10px] font-semibold inline-flex items-center justify-center shrink-0 tabular-nums">
                            {idx + 1}
                          </span>
                          <span className="flex-1 text-[var(--text-primary)] select-text">{d}</span>
                        </li>
                      ))}
                    </ol>
                  )}
                </section>

                {/* Action Items */}
                <section className="rounded-xl border border-[var(--border)] bg-[var(--bg-primary)] p-3 space-y-2 shadow-[0_1px_2px_rgba(0,0,0,0.02)]">
                  <div className="flex items-center justify-between gap-2">
                    <span className="text-[11.5px] font-semibold text-[var(--text-primary)] flex items-center gap-1.5">
                      <CheckCircle2 size={12} className="text-[var(--success)]" />
                      行动项
                      <span className="text-[10.5px] font-normal text-[var(--text-tertiary)] tabular-nums">
                        ({minutes.action_items?.length || 0})
                      </span>
                    </span>
                    {uncheckedPendingTasksCount > 0 && (
                      <button
                        type="button"
                        disabled={creatingTasks}
                        onClick={() => void handleCreateTasks()}
                        className="inline-flex items-center gap-1 px-2 py-0.5 rounded-md text-[10.5px] font-medium bg-[var(--success-bg)] text-[var(--success)] border border-[var(--success)]/30 hover:brightness-105 transition-all cursor-pointer"
                      >
                        <CheckCircle2 size={11} />
                        <span>{creatingTasks ? "创建中…" : `创建任务 (${uncheckedPendingTasksCount})`}</span>
                      </button>
                    )}
                  </div>
                  {(minutes.action_items || []).length === 0 ? (
                    <p className="text-[11px] text-[var(--text-tertiary)] py-0.5">暂无待办行动项</p>
                  ) : (
                    <div className="space-y-2">
                      {(minutes.action_items || []).map((item) => {
                        const isChecked = Boolean(item.task_id) || (item.checked ?? true);
                        const prio = PRIORITY_META[item.priority || "medium"] || PRIORITY_META.medium;
                        return (
                          <label
                            key={item.id}
                            className={cn(
                              "flex items-start gap-2.5 rounded-lg border p-2.5 transition-colors cursor-pointer",
                              item.task_id
                                ? "border-[var(--success)]/25 bg-[var(--success-bg)]/20"
                                : "border-[var(--border-subtle)] bg-[var(--bg-secondary)]/35 hover:bg-[var(--bg-secondary)]/65",
                            )}
                          >
                            <input
                              type="checkbox"
                              disabled={Boolean(item.task_id)}
                              checked={isChecked}
                              onChange={() => handleToggleActionItem(item.id)}
                              className="sr-only"
                            />
                            <span
                              aria-hidden="true"
                              className={cn(
                                "mt-0.5 size-4 rounded-[5px] border inline-flex items-center justify-center shrink-0 transition-colors",
                                item.task_id
                                  ? "bg-[var(--success)] border-[var(--success)] text-white"
                                  : isChecked
                                    ? "bg-[var(--brand)] border-[var(--brand)] text-white"
                                    : "bg-[var(--bg-primary)] border-[var(--border-strong)]",
                              )}
                            >
                              {isChecked && <Check size={10} strokeWidth={2.75} />}
                            </span>
                            <div className="flex-1 min-w-0 space-y-1">
                              <div className="flex items-start justify-between gap-2">
                                <span className="font-medium text-[12px] leading-snug text-[var(--text-primary)] select-text">
                                  {item.title}
                                </span>
                                <span className={cn("px-1.5 py-px rounded-full text-[9.5px] font-medium border shrink-0", prio.tone)}>
                                  {prio.label}
                                </span>
                              </div>
                              {item.description && (
                                <p className="text-[11px] leading-relaxed text-[var(--text-secondary)] select-text">
                                  {item.description}
                                </p>
                              )}
                              {(item.assignee || item.deadline || item.task_id) && (
                                <div className="flex items-center gap-1.5 pt-0.5 text-[10px] text-[var(--text-tertiary)] flex-wrap">
                                  {item.assignee && (
                                    <span className="inline-flex items-center gap-1 px-1.5 py-0.5 rounded bg-[var(--bg-primary)] border border-[var(--border-subtle)] text-[var(--text-secondary)]">
                                      <User size={9.5} />
                                      {item.assignee}
                                    </span>
                                  )}
                                  {item.deadline && (
                                    <span className="inline-flex items-center gap-1 px-1.5 py-0.5 rounded bg-[var(--bg-primary)] border border-[var(--border-subtle)] text-[var(--text-secondary)] tabular-nums">
                                      <Calendar size={9.5} />
                                      {item.deadline}
                                    </span>
                                  )}
                                  {item.task_id && (
                                    <span className="inline-flex items-center gap-0.5 px-1.5 py-0.5 rounded bg-[var(--success-bg)] text-[var(--success)] font-mono font-medium">
                                      已建 #{item.task_id}
                                    </span>
                                  )}
                                </div>
                              )}
                            </div>
                          </label>
                        );
                      })}
                    </div>
                  )}
                </section>

                {/* Key Highlights */}
                {(minutes.highlights?.length || 0) > 0 && (
                  <section className="rounded-xl border border-[var(--border)] bg-[var(--bg-primary)] p-3 space-y-2 shadow-[0_1px_2px_rgba(0,0,0,0.02)]">
                    <div className="text-[11.5px] font-semibold text-[var(--text-primary)] flex items-center gap-1.5">
                      <Lightbulb size={12} className="text-purple-500" />
                      关键讨论要点
                      <span className="text-[10.5px] font-normal text-[var(--text-tertiary)] tabular-nums">
                        ({minutes.highlights?.length || 0})
                      </span>
                    </div>
                    <ul className="space-y-1.5">
                      {(minutes.highlights || []).map((h, idx) => (
                        <li key={idx} className="flex items-start gap-2 text-[12px] text-[var(--text-secondary)] leading-[1.65]">
                          <span className="mt-2 size-1.5 rounded-full bg-purple-400/80 shrink-0" />
                          <span className="flex-1 select-text">{h}</span>
                        </li>
                      ))}
                    </ul>
                  </section>
                )}

                {/* Open Questions */}
                {(minutes.open_questions?.length || 0) > 0 && (
                  <section className="rounded-xl border border-[var(--border)] bg-[var(--warning-bg,var(--bg-primary))]/35 p-3 space-y-2">
                    <div className="text-[11.5px] font-semibold text-[var(--text-primary)] flex items-center gap-1.5">
                      <HelpCircle size={12} className="text-[var(--warning,#c98a1c)]" />
                      待确认问题
                      <span className="text-[10.5px] font-normal text-[var(--text-tertiary)] tabular-nums">
                        ({minutes.open_questions?.length || 0})
                      </span>
                    </div>
                    <ul className="space-y-1.5">
                      {(minutes.open_questions || []).map((q, idx) => (
                        <li key={idx} className="flex items-start gap-2 text-[12px] text-[var(--text-secondary)] leading-[1.65]">
                          <span className="mt-0.5 size-4 rounded-full bg-[var(--warning-bg,var(--bg-tertiary))] text-[var(--warning,#c98a1c)] text-[10px] font-semibold inline-flex items-center justify-center shrink-0">
                            ?
                          </span>
                          <span className="flex-1 select-text">{q}</span>
                        </li>
                      ))}
                    </ul>
                  </section>
                )}
              </>
            )}

            {/* In-meeting AI Copilot */}
            <section className="rounded-xl border border-[var(--border)] bg-[var(--bg-primary)] p-2.5 space-y-2">
              <div className="text-[11px] font-semibold text-[var(--text-secondary)] flex items-center gap-1">
                <MessageSquare size={11} className="text-[var(--brand)]" />
                <span>会中 AI 陪跑（不污染主对话）</span>
              </div>
              <div className="flex flex-wrap gap-1">
                {QUICK_COPILOT_PROMPTS.map((qp) => (
                  <button
                    key={qp.label}
                    type="button"
                    disabled={copilotLoading || notes.length === 0}
                    onClick={() => void handleAskCopilot(qp.prompt)}
                    className="px-2 py-0.5 rounded-full text-[10.5px] bg-[var(--bg-secondary)] border border-[var(--border)] text-[var(--text-secondary)] hover:text-[var(--text-primary)] disabled:opacity-40 cursor-pointer"
                  >
                    {qp.label}
                  </button>
                ))}
              </div>
              <div className="flex gap-1.5">
                <input
                  value={copilotQuestion}
                  onChange={(e) => setCopilotQuestion(e.target.value)}
                  onKeyDown={(e) => {
                    if (e.key === "Enter") void handleAskCopilot();
                  }}
                  placeholder="针对当前会议向 AI 提问…"
                  className="flex-1 h-7 px-2 rounded-md bg-[var(--bg-secondary)] border border-[var(--border)] text-[11.5px] outline-none"
                />
                <button
                  type="button"
                  disabled={copilotLoading || !copilotQuestion.trim() || notes.length === 0}
                  onClick={() => void handleAskCopilot()}
                  className="px-2.5 h-7 rounded-md text-[11px] bg-[var(--brand)] text-white disabled:opacity-40 cursor-pointer"
                >
                  {copilotLoading ? <Loader2 size={11} className="motion-safe:animate-spin" /> : "提问"}
                </button>
              </div>
              {copilotAnswer && (
                <div className="rounded-lg bg-[var(--bg-secondary)]/70 border border-[var(--border-subtle)] p-2 space-y-1.5">
                  <pre className="whitespace-pre-wrap break-words font-sans text-[11.5px] leading-relaxed text-[var(--text-primary)] select-text max-h-48 overflow-auto">
                    {copilotAnswer}
                  </pre>
                  {onPrompt && (
                    <div className="flex justify-end">
                      <button
                        type="button"
                        onClick={() =>
                          onPrompt(`基于会议《${title || "当前会议"}》的讨论，请帮我进一步处理：\n\n${copilotAnswer}`)
                        }
                        className="text-[10.5px] text-[var(--brand)] hover:underline cursor-pointer"
                      >
                        发送到主对话继续推进 →
                      </button>
                    </div>
                  )}
                </div>
              )}
            </section>
          </div>

          {/* Footer export bar */}
          <div className="px-3 py-2 border-t border-[var(--border)] bg-[var(--bg-secondary)]/70 flex flex-wrap items-center gap-1.5 shrink-0">
            <button
              type="button"
              disabled={Boolean(exporting) || (notes.length === 0 && !minutes.summary)}
              onClick={() => void handleExport("md")}
              className="inline-flex items-center gap-1 px-2 py-1 rounded-md text-[11px] bg-[var(--bg-primary)] border border-[var(--border)] text-[var(--text-secondary)] hover:text-[var(--text-primary)] disabled:opacity-40 cursor-pointer"
            >
              <Download size={11} />
              <span>{exporting === "md" ? "导出中…" : "导出 Markdown"}</span>
            </button>
            <button
              type="button"
              disabled={Boolean(exporting) || (notes.length === 0 && !minutes.summary)}
              onClick={() => void handleExport("docx")}
              className="inline-flex items-center gap-1 px-2 py-1 rounded-md text-[11px] bg-[var(--bg-primary)] border border-[var(--border)] text-[var(--text-secondary)] hover:text-[var(--text-primary)] disabled:opacity-40 cursor-pointer"
            >
              <FileText size={11} />
              <span>{exporting === "docx" ? "导出中…" : "导出 Word"}</span>
            </button>
            {onPrompt && minutes.summary && (
              <button
                type="button"
                onClick={() =>
                  onPrompt(
                    `请基于以下会议《${title || "会议纪要"}》的结论，帮我跟进后续事项：\n\n摘要：${minutes.summary}\n决策：${(minutes.decisions || []).join("；") || "无"}`,
                  )
                }
                className="ml-auto inline-flex items-center gap-1 px-2 py-1 rounded-md text-[11px] text-[var(--brand)] hover:bg-[var(--brand-bg,var(--bg-tertiary))] cursor-pointer"
              >
                <span>发到主对话</span>
              </button>
            )}
          </div>
        </div>
      </div>
    </div>
  );
}
