import { Grid } from "./calendar/Grid";
import {
  schedule,
  gaps,
  minutes,
  clock,
  span,
  colors as tones,
  next,
  movable,
} from "./calendar/schedule";
import { PanelRight, Sparkles } from "lucide-react";
import { useRef, useState, useEffect, useMemo, useCallback } from "react";
import {
  Calendar as CalendarIcon,
  ChevronLeft,
  ChevronRight,
  Plus,
  Clock,
  MapPin,
  Trash2,
  RefreshCw,
  Bell,
  Sun,
  Settings as SettingsIcon,
  X,
  Link2,
} from "lucide-react";
import {
  calendarApi,
  type CalendarEvent,
  type IcalSource,
  type CalendarSettings,
} from "../api/calendar";
import {
  Modal,
  Button,
  Input,
  PasswordInput,
  Textarea,
} from "../components/ui";
import { toast } from "../components/ui/Toast";
import { cn } from "../lib/cn";

// ---------------------------------------------------------------------------
// Constants
// ---------------------------------------------------------------------------

const TYPE_LABELS: Record<string, string> = {
  task: "任务截止",
  manual: "手动事件",
  agent: "Agent创建",
  external: "外部同步",
};

const WEEKDAYS = ["日", "一", "二", "三", "四", "五", "六"];
type ViewMode = "month" | "week" | "day";

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

function toDateStr(d: Date): string {
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
}

function parseDate(s: string): Date {
  return new Date(s.includes("T") ? s : s + "T00:00:00");
}

function isSameDay(a: Date, b: Date): boolean {
  return (
    a.getFullYear() === b.getFullYear() &&
    a.getMonth() === b.getMonth() &&
    a.getDate() === b.getDate()
  );
}

export function shiftDate(current: Date, view: ViewMode, dir: -1 | 1) {
  const date = new Date(current);
  if (view === "month") {
    date.setMonth(date.getMonth() + dir, 1);
    const last = new Date(date.getFullYear(), date.getMonth() + 1, 0).getDate();
    date.setDate(Math.min(current.getDate(), last));
  } else date.setDate(date.getDate() + dir * (view === "week" ? 7 : 1));
  return date;
}

function getMonthMatrix(year: number, month: number): Date[][] {
  const first = new Date(year, month, 1);
  const startDay = (first.getDay() + 6) % 7;
  const weeks: Date[][] = [];
  let cursor = new Date(year, month, 1 - startDay);
  for (let w = 0; w < 6; w++) {
    const row: Date[] = [];
    for (let d = 0; d < 7; d++) {
      row.push(new Date(cursor));
      cursor.setDate(cursor.getDate() + 1);
    }
    weeks.push(row);
  }
  return weeks;
}

function getWeekDays(center: Date): Date[] {
  const monday = new Date(center);
  const day = monday.getDay();
  monday.setDate(monday.getDate() - (day === 0 ? 6 : day - 1));
  const days: Date[] = [];
  for (let i = 0; i < 7; i++) {
    days.push(new Date(monday));
    monday.setDate(monday.getDate() + 1);
  }
  return days;
}

function formatTime(s: string): string {
  const d = parseDate(s);
  return `${String(d.getHours()).padStart(2, "0")}:${String(d.getMinutes()).padStart(2, "0")}`;
}

// Main Component
// ---------------------------------------------------------------------------

export default function CalendarPage({
  onAsk,
}: {
  onAsk?: (text: string) => void;
}) {
  const [view, setView] = useState<ViewMode>("month");
  const [cursor, setCursor] = useState(new Date());
  const [events, setEvents] = useState<CalendarEvent[]>([]);
  const [selectedEvent, setSelectedEvent] = useState<CalendarEvent | null>(
    null,
  );
  const [showCreate, setShowCreate] = useState(false);
  const [showSettings, setShowSettings] = useState(false);
  const [showMobileOverview, setShowMobileOverview] = useState(false);
  const requestId = useRef(0);
  const [loadError, setLoadError] = useState(false);
  const [loading, setLoading] = useState(false);

  // Calculate date range based on view
  const { rangeStart, rangeEnd } = useMemo(() => {
    if (view === "month") {
      const m = getMonthMatrix(cursor.getFullYear(), cursor.getMonth());
      return { rangeStart: toDateStr(m[0][0]), rangeEnd: toDateStr(m[5][6]) };
    } else if (view === "week") {
      const days = getWeekDays(cursor);
      return { rangeStart: toDateStr(days[0]), rangeEnd: toDateStr(days[6]) };
    } else {
      return { rangeStart: toDateStr(cursor), rangeEnd: toDateStr(cursor) };
    }
  }, [view, cursor]);

  const fetchEvents = useCallback(async () => {
    const request = ++requestId.current;
    setLoadError(false);
    setLoading(true);
    try {
      const evts = await calendarApi.listEvents(rangeStart, next(rangeEnd));
      if (request !== requestId.current) return;
      setEvents(evts);
    } catch (_e: unknown) {
      if (request === requestId.current) setLoadError(true);
    } finally {
      if (request === requestId.current) setLoading(false);
    }
  }, [rangeStart, rangeEnd]);

  useEffect(() => {
    setEvents([]);
    void fetchEvents();
    return () => {
      ++requestId.current;
    };
  }, [fetchEvents]);

  const eventsByDay = useMemo(() => {
    const map: Record<string, CalendarEvent[]> = {};
    for (const e of events) {
      if (!e.start_time) continue;
      const day = e.start_time.slice(0, 10);
      if (!map[day]) map[day] = [];
      map[day].push(e);
    }
    for (const day of Object.values(map))
      day.sort(
        (a, b) =>
          Number(b.all_day) - Number(a.all_day) ||
          a.start_time.localeCompare(b.start_time),
      );
    return map;
  }, [events]);

  const navigate = (dir: -1 | 1) =>
    setCursor((current) => shiftDate(current, view, dir));
  const openDay = (day: Date) => {
    setCursor(day);
    setView("day");
  };

  const goToday = () => setCursor(new Date());

  const titleStr = useMemo(() => {
    if (view === "month")
      return `${cursor.getFullYear()}年 ${cursor.getMonth() + 1}月`;
    if (view === "week") {
      const days = getWeekDays(cursor);
      return `${toDateStr(days[0]).slice(5)} ~ ${toDateStr(days[6]).slice(5)}`;
    }
    return toDateStr(cursor);
  }, [view, cursor]);

  const [collapsed, setCollapsed] = useState(
    () => typeof window !== "undefined" && window.innerWidth < 1050,
  );
  const [now, setNow] = useState(() => new Date());
  const [draft, setDraft] = useState("");
  const [start, setStart] = useState(540);
  const swipe = useRef<[number, number] | null>(null);
  const saving = useRef(false);
  const activeRange = useRef(fetchEvents);
  activeRange.current = fetchEvents;
  useEffect(() => {
    const id = setInterval(() => setNow(new Date()), 30000);
    return () => clearInterval(id);
  }, []);
  useEffect(() => {
    function shortcut(e: KeyboardEvent) {
      if (
        showCreate ||
        selectedEvent ||
        showSettings ||
        e.metaKey ||
        e.ctrlKey ||
        e.altKey ||
        e.repeat ||
        e.defaultPrevented ||
        (e.target instanceof HTMLElement &&
          e.target.closest("input,textarea,select,[contenteditable=true]"))
      )
        return;
      const k = e.key.toLowerCase();
      if (k === "t") goToday();
      else if (k === "m" || k === "w" || k === "d")
        setView(k === "m" ? "month" : k === "w" ? "week" : "day");
    }
    window.addEventListener("keydown", shortcut);
    return () => window.removeEventListener("keydown", shortcut);
  }, [showCreate, selectedEvent, showSettings]);
  async function save(e: CalendarEvent, patch: Partial<CalendarEvent>) {
    if (saving.current || typeof e.id !== "number" || !movable(e)) return;
    saving.current = true;
    try {
      await calendarApi.updateEvent(e.id, patch);
      await activeRange.current();
      toast.success("日程已调整");
    } catch {
      toast.error("调整失败，请重试");
    } finally {
      saving.current = false;
    }
  }
  function create(d: Date, m = 540) {
    setCursor(d);
    setStart(m);
    setShowCreate(true);
  }
  const date = toDateStr(cursor),
    isToday = date === toDateStr(now),
    minute = now.getHours() * 60 + now.getMinutes();
  const agenda = eventsByDay[date] || [],
    { conflicts } = schedule(agenda);
  const free =
    date < toDateStr(now)
      ? []
      : gaps(agenda, isToday ? Math.ceil((minute + 1) / 15) * 15 : 540);
  const rows = [
    ...agenda.map((e) => ({
      at: e.all_day ? -1 : minutes(e.start_time),
      event: e,
      end: span(e).end,
    })),
    ...free.map((slot) => ({ at: slot.start, end: slot.end, event: null })),
    ...(isToday ? [{ at: minute, end: -1, event: null }] : []),
  ].sort((a, b) => a.at - b.at);
  function ask() {
    onAsk?.(
      `请帮我安排日程。日历选中日期为 ${date}，今天是 ${toDateStr(now)}。${draft.trim() || "请梳理选中日期的日程和截止任务，指出时间冲突，推荐合适的专注时段。"} 请先查询相关日期的日历，避开已有安排，给出具体起止时间，等我确认后再写入日历。`,
    );
  }
  return (
    <div className="ca-root flex h-full overflow-hidden">
      <div
        className={cn(
          "min-w-0 flex-1 flex-col overflow-hidden",
          showMobileOverview ? "hidden md:flex" : "flex",
        )}
      >
        <header className="ca-bar">
          <label title="跳转日期" className="relative flex items-center gap-2">
            <h2 aria-live="polite">{titleStr}</h2>
            <CalendarIcon size={15} />
            <input
              type="date"
              aria-label="跳转日期"
              className="absolute inset-0 w-full opacity-0 cursor-pointer"
              value={date}
              onClick={(e) => e.currentTarget.showPicker?.()}
              onChange={(e) => {
                if (e.target.value) setCursor(parseDate(e.target.value));
              }}
            />
          </label>
          <div className="flex items-center">
            <button aria-label="上一时段" onClick={() => navigate(-1)}>
              <ChevronLeft size={17} />
            </button>
            <button title="今天 T" onClick={goToday}>
              今天
            </button>
            <button aria-label="下一时段" onClick={() => navigate(1)}>
              <ChevronRight size={17} />
            </button>
          </div>
          <div className="flex items-center gap-2 sm:ml-auto">
            <div className="ca-tabs">
              {(["month", "week", "day"] as const).map((v, i) => (
                <button
                  key={v}
                  title={["月 M", "周 W", "日 D"][i]}
                  aria-pressed={view === v}
                  onClick={() => setView(v)}
                >
                  {"月周日"[i]}
                </button>
              ))}
            </div>
            <Button size="sm" onClick={() => create(cursor)}>
              <Plus size={15} />
              新建事件
            </Button>
            <button aria-label="日历设置" onClick={() => setShowSettings(true)}>
              <SettingsIcon size={16} />
            </button>
            <button
              className="md:hidden"
              onClick={() => setShowMobileOverview(true)}
            >
              {isToday ? "今日概览" : "当日概览"}
            </button>
            <button
              className="hidden md:block"
              aria-label="切换日程面板"
              aria-expanded={!collapsed}
              onClick={() => setCollapsed(!collapsed)}
            >
              <PanelRight size={17} />
            </button>
          </div>
        </header>
        {loadError && (
          <div role="alert" className="p-2 text-sm">
            日历未能更新 <button onClick={fetchEvents}>重试</button>
          </div>
        )}
        {loading && (
          <div
            role="status"
            aria-label="正在加载日历"
            className="h-0.5 shrink-0 animate-pulse bg-[var(--brand)]"
          />
        )}
        <div
          className="flex-1 overflow-auto md:hidden p-3"
          onTouchStart={(e) => {
            const t = e.touches[0];
            swipe.current =
              e.touches.length === 1 ? [t.clientX, t.clientY] : null;
          }}
          onTouchEnd={(e) => {
            if (!swipe.current) return;
            const t = e.changedTouches[0],
              dx = t.clientX - swipe.current[0];
            if (
              Math.abs(dx) > 65 &&
              Math.abs(dx) > 2 * Math.abs(t.clientY - swipe.current[1])
            )
              navigate(dx < 0 ? 1 : -1);
            swipe.current = null;
          }}
        >
          <MobileAgenda
            events={events}
            rangeStart={
              view === "month" ? date.slice(0, 7) + "-01" : rangeStart
            }
            rangeEnd={
              view === "month"
                ? toDateStr(
                    new Date(cursor.getFullYear(), cursor.getMonth() + 1, 0),
                  )
                : rangeEnd
            }
            loading={loading}
            onEventClick={setSelectedEvent}
          />
        </div>
        <div
          key={view + rangeStart}
          className="ca-frame hidden md:block min-h-0 flex-1"
        >
          <Grid
            month={view === "month"}
            days={
              view === "month"
                ? getMonthMatrix(cursor.getFullYear(), cursor.getMonth()).flat()
                : view === "week"
                  ? getWeekDays(cursor)
                  : [cursor]
            }
            byDay={eventsByDay}
            cursor={cursor}
            now={now}
            select={(d) => {
              setCursor(d);
              setCollapsed(false);
            }}
            open={openDay}
            create={create}
            detail={setSelectedEvent}
            save={save}
          />
        </div>
      </div>
      <aside
        className={cn(
          "ca-side",
          showMobileOverview ? "flex" : "hidden",
          collapsed && !showMobileOverview ? "md:hidden" : "md:flex",
        )}
      >
        <button
          className="md:hidden text-left mb-4"
          onClick={() => setShowMobileOverview(false)}
        >
          ← 返回日历
        </button>
        <div className="flex items-center gap-3">
          <strong>{cursor.getDate()}</strong>
          <div>
            <b>
              {cursor.getMonth() + 1}月 · 星期{WEEKDAYS[cursor.getDay()]}
            </b>
            <p>
              {isToday ? "今天 · " : ""}
              {agenda.length} 项安排
              {conflicts.size > 0 && (
                <span className="text-[var(--danger)]">
                  {" "}
                  · {conflicts.size} 项冲突
                </span>
              )}
            </p>
          </div>
          <button
            className="ml-auto"
            aria-label="添加日程"
            onClick={() => create(cursor)}
          >
            <Plus size={18} />
          </button>
        </div>
        <div className="overflow-auto flex-1 mt-4">
          {loading ? (
            "加载中…"
          ) : loadError ? (
            "暂无可用数据"
          ) : (
            <>
              {!agenda.length && <p className="py-3">当天暂无安排</p>}
              {rows.map(({ at, end, event: e }) =>
                e ? (
                  <button
                    key={e.id}
                    className="ca-row"
                    style={{
                      opacity:
                        date < toDateStr(now) ||
                        (isToday && !e.all_day && end <= minute) ||
                        e.status === "done"
                          ? 0.55
                          : 1,
                    }}
                    onClick={() => setSelectedEvent(e)}
                  >
                    <small>{e.all_day ? "全天" : clock(at)}</small>
                    <div style={{ borderColor: tones[e.type] }}>
                      {e.title}
                      <p>
                        {conflicts.has(e) && "时间冲突 · "}
                        {TYPE_LABELS[e.type]}
                        {!e.all_day && e.end_time && " · 至 " + clock(end)}
                      </p>
                      {e.location && <p>{e.location}</p>}
                    </div>
                  </button>
                ) : end < 0 ? (
                  <div key="now" className="ca-line">
                    现在 {clock(at)}
                  </div>
                ) : (
                  <button
                    key={"free" + at}
                    className="ca-free"
                    title="按工作时间 09:00–18:00 估算，无结束时间的日程按 30 分钟计"
                    onClick={() => create(cursor, at)}
                  >
                    <Plus size={13} />
                    {clock(at)} – {clock(end)} 空闲
                  </button>
                ),
              )}
            </>
          )}
        </div>
        {onAsk && (
          <form
            className="ca-ai"
            onSubmit={(e) => {
              e.preventDefault();
              ask();
            }}
          >
            <textarea
              rows={2}
              aria-label="描述日程"
              value={draft}
              onChange={(e) => setDraft(e.target.value)}
              placeholder="明天下午三点和张总开会…"
            />
            <button>
              <Sparkles size={15} />让 AI 排期 <small>转到聊天确认 →</small>
            </button>
          </form>
        )}
      </aside>
      {/* Modals */}
      {showCreate && (
        <CreateEventModal
          defaultDate={date}
          initialTime={clock(start)}
          onClose={() => setShowCreate(false)}
          onCreated={() => {
            setShowCreate(false);
            fetchEvents();
          }}
        />
      )}
      {selectedEvent && (
        <EventDetailModal
          event={selectedEvent}
          onClose={() => setSelectedEvent(null)}
          onChanged={() => {
            setSelectedEvent(null);
            fetchEvents();
          }}
        />
      )}
      {showSettings && (
        <CalendarSettingsModal
          onClose={() => setShowSettings(false)}
          onChanged={fetchEvents}
        />
      )}
    </div>
  );
}

export function MobileAgenda({
  events,
  rangeStart,
  rangeEnd,
  loading,
  onEventClick,
}: {
  events: CalendarEvent[];
  rangeStart: string;
  rangeEnd: string;
  loading: boolean;
  onEventClick: (event: CalendarEvent) => void;
}) {
  const visibleEvents = events
    .filter((event) => {
      const date = event.start_time?.slice(0, 10);
      return date && date >= rangeStart && date <= rangeEnd;
    })
    .slice()
    .sort((a, b) => (a.start_time || "").localeCompare(b.start_time || ""));
  return (
    <section aria-label="日程列表" className="space-y-2">
      {loading && (
        <p className="py-4 text-sm text-[var(--text-tertiary)]">加载中...</p>
      )}
      {!loading && visibleEvents.length === 0 && (
        <p className="py-8 text-center text-sm text-[var(--text-tertiary)]">
          此时段没有事件
        </p>
      )}
      {visibleEvents.map((event) => {
        return (
          <button
            key={event.id}
            type="button"
            onClick={() => onEventClick(event)}
            className="w-full border-b border-[var(--border)] py-3 pl-3 text-left"
            style={{ borderLeft: `3px solid ${tones[event.type]}` }}
          >
            <span className="block text-xs text-[var(--text-tertiary)]">
              {event.start_time?.slice(0, 10)}{" "}
              {event.all_day
                ? "全天"
                : event.start_time
                  ? formatTime(event.start_time)
                  : ""}
            </span>
            <span className="mt-1 block break-words text-sm font-medium text-[var(--text-primary)]">
              {event.title}
            </span>
          </button>
        );
      })}
    </section>
  );
}

// ---------------------------------------------------------------------------
// Create event
// ---------------------------------------------------------------------------

function CreateEventModal({
  defaultDate,
  initialTime,
  onClose,
  onCreated,
}: {
  defaultDate: string;
  initialTime: string;
  onClose: () => void;
  onCreated: () => void;
}) {
  const [title, setTitle] = useState("");
  const [date, setDate] = useState(defaultDate);
  const [startTime, setStartTime] = useState(initialTime);
  const [endTime, setEndTime] = useState("");
  const [allDay, setAllDay] = useState(false);
  const [location, setLocation] = useState("");
  const [description, setDescription] = useState("");
  const [reminder, setReminder] = useState("15");
  const [saving, setSaving] = useState(false);

  const handleSave = async () => {
    if (!title.trim()) {
      toast.error("请输入事件标题");
      return;
    }
    if (!date || (!allDay && (!startTime || (endTime && endTime <= startTime))))
      return toast.error("请检查日期和起止时间");
    setSaving(true);
    try {
      await calendarApi.createEvent({
        title: title.trim(),
        start_time: allDay ? date : `${date}T${startTime}:00`,
        end_time: endTime && !allDay ? `${date}T${endTime}:00` : undefined,
        all_day: allDay,
        location: location.trim(),
        description: description.trim(),
        reminder_minutes: parseInt(reminder) || 0,
      });
      toast.success("事件已创建");
      onCreated();
    } catch (_e: unknown) {
      toast.error("创建失败");
    } finally {
      setSaving(false);
    }
  };

  return (
    <Modal open onOpenChange={() => onClose()} title="新建事件" size="md">
      <div className="space-y-4">
        <Input
          placeholder="事件标题"
          value={title}
          onChange={(e: React.ChangeEvent<HTMLInputElement>) =>
            setTitle(e.target.value)
          }
          autoFocus
        />
        <div className="flex items-center gap-2">
          <input
            type="checkbox"
            id="all-day"
            checked={allDay}
            onChange={(e) => setAllDay(e.target.checked)}
            className="rounded"
          />
          <label
            htmlFor="all-day"
            className="text-sm text-[var(--text-secondary)] cursor-pointer"
          >
            全天事件
          </label>
        </div>
        <div className="flex flex-wrap items-center gap-2">
          <Input
            type="date"
            value={date}
            onChange={(e) => setDate(e.target.value)}
            className="flex-1"
          />
          {!allDay && (
            <>
              <Input
                type="time"
                value={startTime}
                onChange={(e) => setStartTime(e.target.value)}
                className="w-28"
              />
              <span className="text-[var(--text-tertiary)]">-</span>
              <Input
                type="time"
                value={endTime}
                onChange={(e) => setEndTime(e.target.value)}
                className="w-28"
                placeholder="结束"
              />
            </>
          )}
        </div>
        <Input
          placeholder="地点（可选）"
          value={location}
          onChange={(e) => setLocation(e.target.value)}
        />
        <Textarea
          placeholder="描述（可选）"
          value={description}
          onChange={(e) => setDescription(e.target.value)}
          rows={2}
        />
        <div className="flex items-center gap-2">
          <Bell size={14} className="text-[var(--text-tertiary)]" />
          <select
            value={reminder}
            onChange={(e: React.ChangeEvent<HTMLSelectElement>) =>
              setReminder(e.target.value)
            }
            className="w-32 px-3 py-1.5 rounded-lg border border-[var(--border)] bg-[var(--bg-primary)] text-sm text-[var(--text-primary)]"
          >
            <option value="0">不提醒</option>
            <option value="5">提前5分钟</option>
            <option value="15">提前15分钟</option>
            <option value="30">提前30分钟</option>
            <option value="60">提前1小时</option>
            <option value="1440">提前1天</option>
          </select>
        </div>
      </div>
      <div className="flex justify-end gap-2 mt-6">
        <Button variant="ghost" onClick={onClose}>
          取消
        </Button>
        <Button onClick={handleSave} disabled={saving}>
          {saving ? "保存中..." : "创建"}
        </Button>
      </div>
    </Modal>
  );
}

// ---------------------------------------------------------------------------
// Event Detail Modal
// ---------------------------------------------------------------------------

function EventDetailModal({
  event,
  onClose,
  onChanged,
}: {
  event: CalendarEvent;
  onClose: () => void;
  onChanged: () => void;
}) {
  const isTask = event.type === "task";

  const handleDelete = async () => {
    if (isTask || typeof event.id === "string") {
      toast.info("任务截止事件由任务系统管理，无法在日历中删除");
      return;
    }
    try {
      await calendarApi.deleteEvent(event.id as number);
      toast.success("事件已删除");
      onChanged();
    } catch {
      toast.error("删除失败");
    }
  };

  return (
    <Modal open onOpenChange={() => onClose()} title="事件详情" size="md">
      <div className="space-y-3">
        <div
          className="border-l-2 pl-3"
          style={{ borderColor: tones[event.type] }}
        >
          <div className="flex items-center gap-2 mb-1">
            <div
              className="w-2 h-2 rounded-full"
              style={{ background: tones[event.type] }}
            />
            <span className="text-xs text-[var(--text-secondary)]">
              {TYPE_LABELS[event.type] || event.type}
            </span>
          </div>
          <h3 className="text-base font-semibold text-[var(--text-primary)]">
            {event.title}
          </h3>
        </div>
        {event.start_time && (
          <div className="flex items-center gap-2 text-sm text-[var(--text-secondary)]">
            <Clock size={14} className="text-[var(--text-tertiary)]" />
            {event.start_time.slice(0, 10)} ·{" "}
            {event.all_day ? "全天" : formatTime(event.start_time)}
            {event.end_time &&
              !event.all_day &&
              ` - ${formatTime(event.end_time)}`}
          </div>
        )}
        {event.location && (
          <div className="flex items-center gap-2 text-sm text-[var(--text-secondary)]">
            <MapPin size={14} className="text-[var(--text-tertiary)]" />
            {event.location}
          </div>
        )}
        {event.description && (
          <p className="text-sm text-[var(--text-secondary)] bg-[var(--bg-tertiary)] rounded-lg p-3">
            {event.description}
          </p>
        )}
        {event.project && (
          <div className="text-xs text-[var(--text-tertiary)]">
            项目 · {event.project}
          </div>
        )}
      </div>
      <div className="flex justify-between mt-6">
        {!isTask && typeof event.id === "number" ? (
          <Button variant="danger" size="sm" onClick={handleDelete}>
            <Trash2 size={13} className="mr-1" /> 删除
          </Button>
        ) : (
          <div />
        )}
        <Button variant="ghost" onClick={onClose}>
          关闭
        </Button>
      </div>
    </Modal>
  );
}

// ---------------------------------------------------------------------------
// Settings Modal
// ---------------------------------------------------------------------------

function CalendarSettingsModal({
  onClose,
  onChanged,
}: {
  onClose: () => void;
  onChanged: () => void;
}) {
  const [settings, setSettings] = useState<CalendarSettings | null>(null);
  const [sources, setSources] = useState<IcalSource[]>([]);
  const [newName, setNewName] = useState("");
  const [newUrl, setNewUrl] = useState("");
  const [newSourceType, setNewSourceType] = useState<"ical" | "caldav">("ical");
  const [newCalUser, setNewCalUser] = useState("");
  const [newCalPass, setNewCalPass] = useState("");
  const [syncing, setSyncing] = useState<number | null>(null);

  useEffect(() => {
    Promise.all([
      calendarApi.getSettings(),
      calendarApi.listIcalSources(),
    ]).then(([s, src]) => {
      setSettings(s);
      setSources(src);
    });
  }, []);

  const updateSetting = (
    key: keyof CalendarSettings,
    value: string | boolean,
  ) => {
    if (!settings) return;
    const updated = { ...settings, [key]: value };
    setSettings(updated);
    calendarApi.updateSettings({ [key]: value }).catch(() => {});
  };

  const addSource = async () => {
    if (!newName.trim()) {
      toast.error("请填写名称");
      return;
    }
    if (newSourceType === "ical" && !newUrl.trim()) {
      toast.error("请填写 iCal 订阅链接");
      return;
    }
    if (
      newSourceType === "caldav" &&
      (!newUrl.trim() || !newCalUser.trim() || !newCalPass.trim())
    ) {
      toast.error("请填写 CalDAV 服务器、用户名和密码");
      return;
    }
    try {
      await calendarApi.createIcalSource({
        name: newName.trim(),
        url:
          newSourceType === "ical"
            ? newUrl.trim()
            : newUrl.trim() || "https://caldav.wecom.work",
        source_type: newSourceType,
        caldav_username:
          newSourceType === "caldav" ? newCalUser.trim() : undefined,
        caldav_password:
          newSourceType === "caldav" ? newCalPass.trim() : undefined,
      });
      setNewName("");
      setNewUrl("");
      setNewCalUser("");
      setNewCalPass("");
      const updated = await calendarApi.listIcalSources();
      setSources(updated);
      toast.success("订阅源已添加");
    } catch {
      toast.error("添加失败");
    }
  };

  const deleteSource = async (id: number) => {
    try {
      await calendarApi.deleteIcalSource(id);
      setSources(sources.filter((s) => s.id !== id));
      toast.success("已删除");
      onChanged();
    } catch {
      toast.error("删除失败");
    }
  };

  const syncSource = async (id: number) => {
    setSyncing(id);
    try {
      const result = await calendarApi.syncIcalSource(id);
      toast.success(`同步了 ${result.synced} 个事件`);
      const updated = await calendarApi.listIcalSources();
      setSources(updated);
      onChanged();
    } catch (_e: unknown) {
      toast.error("同步失败");
    } finally {
      setSyncing(null);
    }
  };

  return (
    <Modal open onOpenChange={() => onClose()} title="日历设置" size="md">
      <div className="space-y-5">
        {/* Notification settings */}
        <div className="space-y-3">
          <h4 className="text-sm font-semibold text-[var(--text-primary)]">
            通知设置
          </h4>
          <div className="flex items-center justify-between">
            <label className="text-sm text-[var(--text-secondary)] flex items-center gap-1.5">
              <Sun size={13} /> 晨报推送
            </label>
            <input
              type="checkbox"
              checked={settings?.morning_brief_enabled || false}
              onChange={(e) =>
                updateSetting("morning_brief_enabled", e.target.checked)
              }
              className="rounded"
            />
          </div>
          {settings?.morning_brief_enabled && (
            <div className="flex items-center justify-between pl-5">
              <label className="text-xs text-[var(--text-tertiary)]">
                推送时间
              </label>
              <Input
                type="time"
                value={settings?.morning_brief_time || "08:00"}
                onChange={(e) =>
                  updateSetting("morning_brief_time", e.target.value)
                }
                className="w-28"
              />
            </div>
          )}
          <div className="flex items-center justify-between">
            <label className="text-sm text-[var(--text-secondary)] flex items-center gap-1.5">
              <Bell size={13} /> 事件提醒
            </label>
            <input
              type="checkbox"
              checked={settings?.event_reminder_enabled ?? true}
              onChange={(e) =>
                updateSetting("event_reminder_enabled", e.target.checked)
              }
              className="rounded"
            />
          </div>
        </div>

        {/* iCal sources */}
        <div className="space-y-3 pt-3 border-t border-[var(--border)]">
          <h4 className="text-sm font-semibold text-[var(--text-primary)] flex items-center gap-1.5">
            <Link2 size={14} /> 外部日历订阅
          </h4>
          {sources.length === 0 && (
            <p className="text-xs text-[var(--text-tertiary)] py-2">
              添加钉钉/飞书/企业微信的 iCal 订阅链接，自动同步外部日程
            </p>
          )}
          {sources.map((s) => (
            <div
              key={s.id}
              className="flex items-center gap-2 bg-[var(--bg-tertiary)] rounded-lg p-2.5"
            >
              <div className="flex-1 min-w-0">
                <div className="flex items-center gap-1.5">
                  <p className="text-sm text-[var(--text-primary)] truncate">
                    {s.name}
                  </p>
                  {s.source_type === "caldav" && (
                    <span className="text-[9px] px-1 py-0.5 rounded bg-[var(--accent-bg)] text-[var(--accent)] shrink-0">
                      CalDAV
                    </span>
                  )}
                </div>
                <p className="text-xs text-[var(--text-tertiary)] truncate">
                  {(s.sync_event_count ?? 0) > 0
                    ? `${s.sync_event_count} 个事件`
                    : "未同步"}
                  {s.last_sync_status === "error" && " · ❌ 错误"}
                </p>
              </div>
              <button
                onClick={() => syncSource(s.id)}
                disabled={syncing === s.id}
                title="同步日历"
                aria-label="同步日历"
                className="p-1.5 rounded hover:bg-[var(--bg-secondary)] text-[var(--text-secondary)] disabled:opacity-50"
              >
                <RefreshCw
                  size={14}
                  className={syncing === s.id ? "animate-spin" : ""}
                />
              </button>
              <button
                onClick={() => deleteSource(s.id)}
                title="删除日历源"
                aria-label="删除日历源"
                className="p-1.5 rounded hover:bg-[var(--bg-secondary)] text-[var(--text-secondary)] hover:text-[var(--danger)]"
              >
                <X size={14} />
              </button>
            </div>
          ))}
          {/* Add new source */}
          <div className="space-y-2">
            {/* Type switcher */}
            <div className="flex items-center gap-2">
              <button
                onClick={() => setNewSourceType("ical")}
                className={cn(
                  "px-3 py-1 text-xs rounded-md font-medium transition-colors",
                  newSourceType === "ical"
                    ? "bg-[var(--accent)] text-white"
                    : "bg-[var(--bg-tertiary)] text-[var(--text-secondary)] border border-[var(--border)]",
                )}
              >
                📋 iCal 链接
              </button>
              <button
                onClick={() => setNewSourceType("caldav")}
                className={cn(
                  "px-3 py-1 text-xs rounded-md font-medium transition-colors",
                  newSourceType === "caldav"
                    ? "bg-[var(--accent)] text-white"
                    : "bg-[var(--bg-tertiary)] text-[var(--text-secondary)] border border-[var(--border)]",
                )}
              >
                💼 企业微信 CalDAV
              </button>
            </div>
            {/* Common field */}
            <Input
              placeholder="名称（如：企业微信日历）"
              value={newName}
              onChange={(e: React.ChangeEvent<HTMLInputElement>) =>
                setNewName(e.target.value)
              }
            />
            {newSourceType === "ical" ? (
              <Input
                placeholder="iCal 订阅链接（如：webcal://... 改为 https://...）"
                value={newUrl}
                onChange={(e: React.ChangeEvent<HTMLInputElement>) =>
                  setNewUrl(e.target.value)
                }
              />
            ) : (
              <>
                <Input
                  placeholder="服务器地址（默认 https://caldav.wecom.work）"
                  value={newUrl}
                  onChange={(e: React.ChangeEvent<HTMLInputElement>) =>
                    setNewUrl(e.target.value)
                  }
                />
                <Input
                  placeholder="CalDAV 用户名"
                  value={newCalUser}
                  onChange={(e: React.ChangeEvent<HTMLInputElement>) =>
                    setNewCalUser(e.target.value)
                  }
                />
                <PasswordInput
                  placeholder="CalDAV 密码"
                  value={newCalPass}
                  onChange={(e: React.ChangeEvent<HTMLInputElement>) =>
                    setNewCalPass(e.target.value)
                  }
                />
                <p className="text-[11px] text-[var(--text-tertiary)] leading-relaxed">
                  💡 获取方式：企业微信 PC 端 → 头像 → 设置 → 日程 →
                  同步至其他日历 → 复制用户名和密码
                </p>
              </>
            )}
            <Button size="sm" onClick={addSource}>
              添加
            </Button>
          </div>
        </div>
      </div>
      <div className="flex justify-end mt-6">
        <Button onClick={onClose}>完成</Button>
      </div>
    </Modal>
  );
}
