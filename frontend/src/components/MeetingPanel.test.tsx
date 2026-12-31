// @vitest-environment jsdom
import { act } from "react";
import { createRoot } from "react-dom/client";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { MeetingPanel } from "./MeetingPanel";
import * as meetingsApi from "../api/meetings";

vi.mock("../api/meetings", () => ({
  listMeetings: vi.fn(),
  createMeeting: vi.fn(),
  getMeeting: vi.fn(),
  updateMeeting: vi.fn(),
  deleteMeeting: vi.fn(),
  importTranscript: vi.fn(),
  analyzeMeeting: vi.fn(),
  askMeetingCopilot: vi.fn(),
  createMeetingTasks: vi.fn(),
  saveMeetingMemories: vi.fn(),
  exportMeeting: vi.fn(),
  uploadMeetingAudio: vi.fn(),
  getMeetingAudioUrl: vi.fn((id: string) => `/api/meetings/${id}/audio?token=t`),
}));

(globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;

const baseMeeting: meetingsApi.MeetingDetail = {
  id: "a".repeat(32),
  session_id: "sess-1",
  workspace: "/tmp/ws",
  title: "架构评审会",
  participants: ["我", "张三"],
  template: "review",
  status: "active",
  note_count: 1,
  has_minutes: false,
  has_audio: true,
  audio_size_bytes: 204800,
  audio_duration_ms: 12000,
  asr_engine: "precise",
  duration_seconds: 12,
  started_at: "2026-12-29T17:40:00",
  ended_at: null,
  created_at: "2026-12-29T17:40:00",
  updated_at: "2026-12-29T17:40:00",
  notes: [
    {
      id: "n1",
      timestamp: "17:40",
      offset_ms: 3000,
      speaker: "对方",
      channel: "other",
      content: "我们需要保留会议原始音频文件",
      tag: "",
      source: "asr",
    },
  ],
  minutes: {},
};

beforeEach(() => {
  vi.mocked(meetingsApi.listMeetings).mockResolvedValue({ meetings: [baseMeeting], templates: ["general", "review"] });
  vi.mocked(meetingsApi.getMeeting).mockResolvedValue(baseMeeting);
  vi.mocked(meetingsApi.updateMeeting).mockImplementation(async (_id, patch) => ({
    ...baseMeeting,
    ...patch,
    notes: (patch.notes as meetingsApi.MeetingNote[]) ?? baseMeeting.notes,
    minutes: (patch.minutes as meetingsApi.MeetingMinutes) ?? baseMeeting.minutes,
  }));
});

afterEach(() => {
  document.body.innerHTML = "";
  delete (window as any).electronAPI;
  vi.resetAllMocks();
});

describe("MeetingPanel", () => {
  it("loads persisted meeting, renders retained audio player, receives live dual-channel transcripts, and generates structured minutes without polluting chat", async () => {
    let onMeetingCb: ((ev: any) => void) | null = null;
    const meetingStart = vi.fn().mockResolvedValue({
      started: true,
      meetingId: baseMeeting.id,
      audioPath: `/tmp/${baseMeeting.id}/recording.wav`,
      asrEngine: "precise",
    });
    (window as any).electronAPI = {
      meetingStatus: vi.fn().mockResolvedValue({
        supported: true,
        helperAvailable: true,
        micPermission: "granted",
        screenPermission: true,
        asrMode: "precise",
        asrReady: true,
        activeMeetingId: null,
      }),
      meetingStart,
      meetingControl: vi.fn().mockResolvedValue({ ok: true }),
      meetingStop: vi.fn().mockResolvedValue({ stopped: true, audioPath: `/tmp/${baseMeeting.id}/recording.wav`, durationMs: 15000 }),
      onMeetingState: (cb: (ev: any) => void) => {
        onMeetingCb = cb;
        return () => { onMeetingCb = null; };
      },
    };

    const analyzedMinutes: meetingsApi.MeetingMinutes = {
      summary: "确定保留本地原始音频并支持双通道实时转写。",
      decisions: ["本地留存原始 WAV 音频"],
      action_items: [
        { id: "ai-1", title: "完成双通道测试", assignee: "我", deadline: "2026-12-31", priority: "high", checked: true },
      ],
      open_questions: [],
      highlights: [],
    };
    vi.mocked(meetingsApi.analyzeMeeting).mockResolvedValue({
      minutes: analyzedMinutes,
      meeting: { ...baseMeeting, minutes: analyzedMinutes, has_minutes: true },
    });
    vi.mocked(meetingsApi.createMeetingTasks).mockResolvedValue({
      created: [{ id: 42, title: "完成双通道测试" }],
      meeting: {
        ...baseMeeting,
        minutes: {
          ...analyzedMinutes,
          action_items: [{ ...analyzedMinutes.action_items![0], task_id: 42 }],
        },
      },
    });

    const onPrompt = vi.fn();
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);

    await act(async () => {
      root.render(<MeetingPanel sessionId="sess-1" workspace="/tmp/ws" onPrompt={onPrompt} />);
    });

    expect(container.textContent).toContain("我们需要保留会议原始音频文件");
    expect(container.querySelector("audio")?.getAttribute("src")).toContain(`/api/meetings/${baseMeeting.id}/audio`);

    // Start live dual-channel recording
    const startBtn = [...container.querySelectorAll("button")].find((b) => b.textContent?.includes("开始实时转写"))!;
    await act(async () => { startBtn.click(); });
    expect(meetingStart).toHaveBeenCalledWith({
      meetingId: baseMeeting.id,
      mic: true,
      sys: true,
      saveAudio: true,
    });

    // Receive live transcript event from Electron bridge
    await act(async () => {
      onMeetingCb?.({
        event: "transcript",
        meetingId: baseMeeting.id,
        id: "seg-2",
        channel: "me",
        offsetMs: 6500,
        durationMs: 1800,
        text: "没问题，我来负责验证双通道效果",
        engine: "precise",
      });
    });
    expect(container.textContent).toContain("没问题，我来负责验证双通道效果");

    // Generate structured minutes (must NOT call onPrompt to pollute main chat)
    const genBtn = [...container.querySelectorAll("button")].find((b) => b.textContent?.includes("生成纪要"))!;
    await act(async () => { genBtn.click(); });
    expect(meetingsApi.analyzeMeeting).toHaveBeenCalled();
    expect(onPrompt).not.toHaveBeenCalled();
    expect(container.textContent).toContain("本地留存原始 WAV 音频");

    // Convert checked action item into persistent Task
    const taskBtn = [...container.querySelectorAll("button")].find((b) => b.textContent?.includes("创建任务"))!;
    await act(async () => { taskBtn.click(); });
    expect(meetingsApi.createMeetingTasks).toHaveBeenCalledWith(baseMeeting.id, ["ai-1"]);
    expect(container.textContent).toContain("已建 #42");
    expect(container.textContent).toContain("高优先级");

    await act(async () => root.unmount());
  });

  it("recovers broken JSON dumped in summary and renders highlights cleanly", async () => {
    const corruptedSummary =
      '{\n' +
      '  "summary": "明确调整方向，完整交代"四六合一"及退税动因。",\n' +
      '  "decisions": ["以调整现有内容为主"],\n' +
      '  "action_items": [{"title": "补充"四六合一"背景", "description": "讲全场景", "priority": "high"}],\n' +
      '  "open_questions": ["确认截止时间"],\n' +
      '  "highlights": ["强调"四六合一"价值"]\n' +
      '}';
    const corruptedMeeting: meetingsApi.MeetingDetail = {
      ...baseMeeting,
      has_minutes: true,
      minutes: { summary: corruptedSummary, decisions: [], action_items: [], open_questions: [], highlights: [] },
    };
    vi.mocked(meetingsApi.listMeetings).mockResolvedValue({ meetings: [corruptedMeeting], templates: ["general"] });
    vi.mocked(meetingsApi.getMeeting).mockResolvedValue(corruptedMeeting);

    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    await act(async () => {
      root.render(<MeetingPanel sessionId="sess-1" workspace="/tmp/ws" />);
    });

    expect(container.textContent).toContain('明确调整方向，完整交代"四六合一"及退税动因。');
    expect(container.textContent).not.toContain('"decisions":');
    expect(container.textContent).toContain("以调整现有内容为主");
    expect(container.textContent).toContain('补充"四六合一"背景');
    expect(container.textContent).toContain("关键讨论要点");
    expect(container.textContent).toContain('强调"四六合一"价值');
    expect(container.textContent).toContain("确认截止时间");
    expect(container.textContent).toContain("高优先级");

    await act(async () => root.unmount());
  });
});
