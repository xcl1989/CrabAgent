import { expect, it } from "vitest";
import { schedule, gaps, next, move, movable } from "./schedule";
const event = (a: string, b: string) => ({
  title: "会",
  id: 1,
  type: "manual",
  all_day: false,
  start_time: "2026-12-31T" + a + ":00",
  end_time: "2026-12-31T" + b + ":00",
});
it("keeps calendar boundaries exclusive", () => {
  expect(next("2026-12-31")).toBe("2027-01-01");
  expect(next("2024-02-28")).toBe("2024-02-29");
});
it("shares lanes only for concurrent events and merges busy intervals", () => {
  const events = [
    event("09:00", "10:00"),
    event("09:30", "11:00"),
    event("11:00", "12:00"),
  ];
  const result = schedule(events);
  expect(result.timed.map((t) => t.count)).toEqual([2, 2, 1]);
  expect(result.conflicts.size).toBe(2);
  expect(gaps(events)).toEqual([{ start: 720, end: 1080 }]);
});
it("keeps duration across midnight and prevents dragging linked events", () => {
  const e = event("10:00", "11:00");
  expect(move(e, "2026-12-31", 1410).end_time).toBe("2027-01-01T00:30:00");
  expect(movable({ ...e, type: "external" })).toBe(false);
  expect(movable({ ...e, type: "task" })).toBe(false);
});
