import type { CalendarEvent as Event } from "../../api/calendar";
export const colors: Record<string, string> = {
  manual: "#5284e8",
  agent: "#9078dc",
  task: "#e56868",
  external: "#36a58c",
};
export const pad = (n: number) => String(n).padStart(2, "0");
export const key = (d: Date) =>
  `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
export const clock = (n: number) => `${pad(Math.floor(n / 60))}:${pad(n % 60)}`;
export const minutes = (s: string) =>
  Number(s.slice(11, 13)) * 60 + Number(s.slice(14, 16));
export const movable = (e: Event) =>
  typeof e.id === "number" && ["manual", "agent"].includes(e.type);
export function next(day: string) {
  const d = new Date(day + "T00:00:00");
  d.setDate(d.getDate() + 1);
  return key(d);
}
export function span(e: Event) {
  const start = minutes(e.start_time);
  const end = e.end_time
    ? e.end_time.slice(0, 10) > e.start_time.slice(0, 10)
      ? 1440
      : minutes(e.end_time)
    : start + (e.type === "task" ? 1 : 30);
  return { start, end: Math.min(1440, Math.max(start + 1, end)) };
}
// Keep local wall-clock times when moving across a DST boundary.
export function move(e: Event, date: string, minute?: number) {
  const start_time =
    date + (minute == null ? e.start_time.slice(10) : `T${clock(minute)}:00`);
  if (!e.end_time) return { start_time };
  const delta = Date.parse(start_time + "Z") - Date.parse(e.start_time + "Z");
  return {
    start_time,
    end_time: new Date(Date.parse(e.end_time + "Z") + delta)
      .toISOString()
      .slice(0, 19),
  };
}
export function schedule(events: Event[]) {
  const timed = events
    .filter((e) => !e.all_day)
    .map((e) => ({ e, ...span(e), lane: 0, count: 1 }))
    .sort((a, b) => a.start - b.start || b.end - a.end);
  const conflicts = new Set<Event>();
  let group: typeof timed = [],
    lanes: number[] = [],
    until = 0;
  function finish() {
    for (const item of group) item.count = lanes.length;
    group = [];
    lanes = [];
  }
  for (const item of timed) {
    if (item.start >= until) finish();
    for (const other of group)
      if (other.end > item.start) {
        conflicts.add(other.e);
        conflicts.add(item.e);
      }
    const free = lanes.findIndex((end) => end <= item.start);
    item.lane = free < 0 ? lanes.length : free;
    // Reserve space for a readable label even on short reminders.
    lanes[item.lane] = Math.max(item.end, item.start + 22);
    until = Math.max(until, lanes[item.lane]);
    group.push(item);
  }
  finish();
  return { timed, conflicts };
}
export function gaps(events: Event[], from = 540) {
  const slots: { start: number; end: number }[] = [];
  let cursor = Math.max(540, from);
  for (const { start, end } of schedule(events).timed) {
    if (start >= 1080) break;
    if (start - cursor >= 30) slots.push({ start: cursor, end: start });
    cursor = Math.max(cursor, end);
  }
  if (1080 - cursor >= 30) slots.push({ start: cursor, end: 1080 });
  return slots;
}
