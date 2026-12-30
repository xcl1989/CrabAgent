import { api } from "./client";

export type MeetingTemplate = "general" | "weekly" | "review" | "one_on_one" | "retro";
export type MeetingStatus = "active" | "paused" | "ended";
export type MeetingChannel = "me" | "other" | "note";
export type MeetingTag = "" | "decision" | "todo" | "question" | "highlight";

export interface MeetingNote {
  id: string;
  timestamp: string;
  offset_ms?: number;
  speaker: string;
  channel: MeetingChannel;
  content: string;
  tag?: MeetingTag;
  source?: "asr" | "manual" | "import";
}

export interface MeetingActionItem {
  id: string;
  title: string;
  description?: string;
  assignee?: string;
  deadline?: string;
  priority?: "high" | "medium" | "low";
  checked?: boolean;
  task_id?: number | null;
}

export interface MeetingMinutes {
  summary?: string;
  decisions?: string[];
  action_items?: MeetingActionItem[];
  open_questions?: string[];
  highlights?: string[];
  updated_at?: string;
}

export interface MeetingSummary {
  id: string;
  session_id: string;
  workspace: string;
  title: string;
  participants: string[];
  template: MeetingTemplate;
  status: MeetingStatus;
  note_count: number;
  has_minutes: boolean;
  has_audio: boolean;
  audio_size_bytes: number;
  audio_duration_ms: number;
  asr_engine: string;
  duration_seconds: number;
  started_at: string;
  ended_at: string | null;
  created_at: string;
  updated_at: string;
}

export interface MeetingDetail extends MeetingSummary {
  notes: MeetingNote[];
  minutes: MeetingMinutes;
}

export function listMeetings(params?: { session_id?: string; workspace?: string; limit?: number }) {
  const query: Record<string, string> = {};
  if (params?.session_id) query.session_id = params.session_id;
  if (params?.workspace) query.workspace = params.workspace;
  if (params?.limit) query.limit = String(params.limit);
  return api.get<{ meetings: MeetingSummary[]; templates: MeetingTemplate[] }>("/meetings", query);
}

export function createMeeting(body: {
  title?: string;
  session_id?: string;
  workspace?: string;
  participants?: string[];
  template?: MeetingTemplate;
}) {
  return api.post<MeetingDetail>("/meetings", body);
}

export function getMeeting(meetingId: string) {
  return api.get<MeetingDetail>(`/meetings/${encodeURIComponent(meetingId)}`);
}

export function updateMeeting(
  meetingId: string,
  body: Partial<{
    title: string;
    participants: string[];
    template: MeetingTemplate;
    status: MeetingStatus;
    notes: MeetingNote[];
    minutes: MeetingMinutes;
    audio_path: string;
    audio_duration_ms: number;
    asr_engine: string;
    duration_seconds: number;
  }>,
) {
  return api.patch<MeetingDetail>(`/meetings/${encodeURIComponent(meetingId)}`, body);
}

export function deleteMeeting(meetingId: string) {
  return api.del<{ deleted: boolean; id: string }>(`/meetings/${encodeURIComponent(meetingId)}`);
}

export function importTranscript(meetingId: string, text: string) {
  return api.post<{ imported_count: number; meeting: MeetingDetail }>(
    `/meetings/${encodeURIComponent(meetingId)}/import`,
    { text },
  );
}

export function analyzeMeeting(
  meetingId: string,
  body: { mode?: "full" | "incremental"; provider?: string | null; model?: string | null },
) {
  return api.post<{ minutes: MeetingMinutes; meeting: MeetingDetail }>(
    `/meetings/${encodeURIComponent(meetingId)}/analyze`,
    body,
  );
}

export function askMeetingCopilot(
  meetingId: string,
  body: { question: string; provider?: string | null; model?: string | null },
) {
  return api.post<{ answer: string }>(
    `/meetings/${encodeURIComponent(meetingId)}/ask`,
    body,
  );
}

export function createMeetingTasks(meetingId: string, itemIds?: string[]) {
  return api.post<{ created: Array<{ id: number; title: string }>; meeting: MeetingDetail }>(
    `/meetings/${encodeURIComponent(meetingId)}/tasks`,
    { item_ids: itemIds ?? null },
  );
}

export function saveMeetingMemories(meetingId: string, decisions?: string[]) {
  return api.post<{ saved: number; key: string }>(
    `/meetings/${encodeURIComponent(meetingId)}/memories`,
    { decisions: decisions ?? null },
  );
}

export function exportMeeting(meetingId: string, format: "md" | "docx") {
  return api.post<{ format: string; path: string; content?: string }>(
    `/meetings/${encodeURIComponent(meetingId)}/export`,
    { format },
  );
}

export async function uploadMeetingAudio(meetingId: string, blob: Blob, filename: string, durationMs: number): Promise<MeetingDetail> {
  const form = new FormData();
  form.append("file", blob, filename);
  form.append("duration_ms", String(Math.max(0, Math.round(durationMs))));
  const token = api.getToken();
  const res = await fetch(`/api/meetings/${encodeURIComponent(meetingId)}/audio`, {
    method: "POST",
    headers: token ? { Authorization: `Bearer ${token}` } : undefined,
    body: form,
  });
  if (!res.ok) {
    const err = await res.json().catch(() => ({ detail: `Upload failed (${res.status})` }));
    throw new Error(err.detail || "音频上传失败");
  }
  return res.json();
}

export function getMeetingAudioUrl(meetingId: string): string {
  const token = api.getToken();
  const qs = token ? `?token=${encodeURIComponent(token)}` : "";
  return `/api/meetings/${encodeURIComponent(meetingId)}/audio${qs}`;
}
