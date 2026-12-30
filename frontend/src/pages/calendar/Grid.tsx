import { useEffect, useRef, useState } from "react";
import { Plus, Flag } from "lucide-react";
import type { CalendarEvent as Event } from "../../api/calendar";
import {
  key,
  colors,
  clock,
  minutes,
  movable,
  move,
  schedule,
} from "./schedule";
import "./calendar.css";
const week = "一二三四五六日";
interface Props {
  days: Date[];
  month: boolean;
  cursor: Date;
  now: Date;
  byDay: Record<string, Event[]>;
  select: (d: Date) => void;
  open: (d: Date) => void;
  create: (d: Date, m?: number) => void;
  detail: (e: Event) => void;
  save: (e: Event, patch: Partial<Event>) => void;
}
export function Grid({
  days,
  month,
  cursor,
  now,
  byDay,
  select,
  open,
  create,
  detail,
  save,
}: Props) {
  const scroll = useRef<HTMLDivElement>(null),
    drag = useRef<{ event: Event; resize: boolean; offset: number } | null>(
      null,
    );
  const [target, setTarget] = useState<{ date: string; m?: number }>();
  const [hint, setHint] = useState<{ event: Event; x: number; y: number }>();
  const single = days.length === 1;
  const today = key(now),
    current = now.getHours() * 60 + now.getMinutes();
  useEffect(() => {
    if (!month && scroll.current) scroll.current.scrollTop = 7 * 60;
  }, [month, single]);
  function clear() {
    drag.current = null;
    setTarget(undefined);
    setHint(undefined);
  }
  function source(event: Event, resize = false, block = false) {
    return {
      draggable: movable(event),
      onDragStart: (ev: React.DragEvent) => {
        ev.stopPropagation();
        setHint(undefined);
        drag.current = {
          event,
          resize,
          offset: block
            ? ev.clientY - ev.currentTarget.getBoundingClientRect().top
            : 0,
        };
        ev.dataTransfer.setData("text/plain", String(event.id));
        ev.dataTransfer.effectAllowed = "move";
      },
      onDragEnd: clear,
    };
  }
  function drop(date: string, grid = false) {
    function point(ev: React.DragEvent) {
      const d = drag.current;
      if (
        !d ||
        (grid && d.event.all_day) ||
        (d.resize && (!grid || !d.event.start_time.startsWith(date)))
      )
        return;
      const y =
        ev.clientY - ev.currentTarget.getBoundingClientRect().top - d.offset;
      const m = grid
        ? Math.min(1425, Math.max(0, Math.round(y / 15) * 15))
        : undefined;
      if (d.resize && m !== undefined && m <= minutes(d.event.start_time))
        return;
      ev.preventDefault();
      return { date, m };
    }
    return {
      onDragOver: (ev: React.DragEvent) => setTarget(point(ev)),
      onDrop: (ev: React.DragEvent) => {
        const p = point(ev),
          d = drag.current;
        clear();
        if (p && d)
          save(
            d.event,
            d.resize
              ? { end_time: `${date}T${clock(p.m!)}:00` }
              : move(d.event, date, p.m),
          );
      },
    };
  }
  function label(event: Event) {
    return {
      ...source(event),
      onClick: () => detail(event),
      onMouseEnter: (ev: React.MouseEvent) => {
        if (!drag.current)
          setHint({
            event,
            x: Math.max(4, Math.min(innerWidth - 250, ev.clientX + 10)),
            y: Math.max(4, Math.min(innerHeight - 125, ev.clientY + 18)),
          });
      },
      onMouseLeave: () => setHint(undefined),
    };
  }
  function chip(e: Event) {
    return (
      <button
        key={e.id}
        {...label(e)}
        className={"ca-chip " + (e.all_day ? "full" : "")}
        style={
          { "--tone": colors[e.type] || colors.manual } as React.CSSProperties
        }
      >
        {e.type === "task" ? <Flag size={11} /> : !e.all_day && <i />}
        {!e.all_day && <small>{e.start_time.slice(11, 16)}</small>}
        <span>{e.title}</span>
      </button>
    );
  }
  return (
    <div
      ref={scroll}
      className={"ca-scroll " + (month ? "month" : "hours")}
      onScroll={() => setHint(undefined)}
    >
      {month ? (
        <div className="ca-month">
          {[...week].map((w) => (
            <strong key={w}>周{w}</strong>
          ))}
          {days.map((day) => {
            const date = key(day),
              events = byDay[date] || [];
            return (
              <div
                key={date}
                {...drop(date)}
                className={
                  "ca-cell " +
                  (date === key(cursor) || target?.date === date
                    ? "chosen "
                    : "") +
                  (day.getMonth() !== cursor.getMonth() ? "outside" : "")
                }
              >
                <button
                  className="ca-hit"
                  aria-label={`查看 ${date} 的日程`}
                  onClick={() => select(day)}
                  onDoubleClick={() => open(day)}
                />
                <b className={date === today ? "today" : ""}>{day.getDate()}</b>
                <button
                  className="ca-add"
                  aria-label={`新建 ${date} 事件`}
                  onClick={() => create(day)}
                >
                  <Plus size={15} />
                </button>
                {events.slice(0, events.length > 3 ? 2 : 3).map(chip)}
                {events.length > 3 && (
                  <button className="ca-more" onClick={() => open(day)}>
                    另有 {events.length - 2} 项
                  </button>
                )}
              </div>
            );
          })}
        </div>
      ) : (
        <div
          className="ca-week"
          style={{
            gridTemplateColumns: `52px repeat(${days.length}, minmax(96px,1fr))`,
          }}
        >
          <div className="ca-head">
            <small>全天</small>
            {days.map((d) => (
              <div key={key(d)}>
                <button
                  onClick={() => select(d)}
                  onDoubleClick={() => open(d)}
                  aria-pressed={key(d) === key(cursor)}
                >
                  周{week[(d.getDay() + 6) % 7]}{" "}
                  <b className={key(d) === today ? "today" : ""}>
                    {d.getDate()}
                  </b>
                </button>
                {byDay[key(d)]?.filter((e) => e.all_day).map(chip)}
              </div>
            ))}
          </div>
          <div className="ca-axis">
            {Array.from({ length: 23 }, (_, i) => (
              <small key={i}>{clock((i + 1) * 60)}</small>
            ))}
          </div>
          {days.map((day) => {
            const date = key(day);
            const { timed, conflicts } = schedule(byDay[date] || []);
            return (
              <div className="ca-track" key={date} {...drop(date, true)}>
                <button
                  className="ca-hit"
                  aria-label={`${date} 点击空白时间新建`}
                  onClick={(ev) =>
                    create(
                      day,
                      ev.detail
                        ? Math.min(
                            1425,
                            Math.floor(
                              (ev.clientY -
                                ev.currentTarget.getBoundingClientRect().top) /
                                15,
                            ) * 15,
                          )
                        : 540,
                    )
                  }
                />
                {timed.map(({ e, start, end, lane, count }) => (
                  <div
                    key={e.id}
                    className={
                      conflicts.has(e) ? "ca-block collision" : "ca-block"
                    }
                    style={
                      {
                        top: start,
                        height: Math.max(21, end - start - 1),
                        left: `${(lane * 100) / count}%`,
                        width: `${100 / count}%`,
                        "--tone": colors[e.type] || colors.manual,
                      } as React.CSSProperties
                    }
                  >
                    <button {...label(e)} {...source(e, false, true)}>
                      <span>{e.title}</span>
                      {end - start >= 42 && (
                        <small>
                          {clock(start)}
                          {count === 1 && e.end_time && " – " + clock(end)}
                        </small>
                      )}
                    </button>
                    {movable(e) && end < 1440 && (
                      <div
                        className="ca-handle"
                        title="拖动调整结束时间"
                        {...source(e, true)}
                      />
                    )}
                  </div>
                ))}
                {date === today && (
                  <div className="ca-now" style={{ top: current }} />
                )}
                {target?.date === date && target.m != null && (
                  <div className="ca-drop" style={{ top: target.m }}>
                    {clock(target.m)}
                  </div>
                )}
              </div>
            );
          })}
        </div>
      )}
      {hint && (
        <div className="ca-tip" style={{ left: hint.x, top: hint.y }}>
          <strong>{hint.event.title}</strong>
          <div>
            {hint.event.all_day ? "全天" : hint.event.start_time.slice(11, 16)}
            {!hint.event.all_day &&
              hint.event.end_time &&
              " – " + hint.event.end_time.slice(11, 16)}
          </div>
          {hint.event.location}
        </div>
      )}
    </div>
  );
}
