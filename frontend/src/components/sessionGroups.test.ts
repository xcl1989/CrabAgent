import { describe, expect, it } from 'vitest';
import type { Session } from '../api/sessions';
import { groupSessions } from './sessionGroups';
const row = (id: string, date: string | null, pinned = false) => ({ session_id: id, updated_at: date, created_at: null, pinned } as Session);
const local = (year: number, month: number, day: number, hour = 12) => new Date(year, month - 1, day, hour).toISOString();
describe('session calendar groups', () => {
  it('uses exclusive local calendar boundaries and preserves input order', () => {
    const groups = groupSessions([
      row('old', local(2024, 12, 22)), row('today', local(2025, 1, 8)), row('pinned', local(2020, 1, 1), true),
      row('yesterday', local(2025, 1, 7)), row('week', local(2025, 1, 6)), row('last', local(2025, 1, 5)),
      row('invalid', 'bad'), row('today2', local(2025, 1, 8, 1)),
    ], new Date(2025, 0, 8, 23));
    expect(Object.fromEntries(Object.entries(groups).map(([k, v]) => [k, v.map(s => s.session_id)]))).toEqual({
      pinned: ['pinned'], today: ['today', 'today2'], yesterday: ['yesterday'], thisWeek: ['week'], lastWeek: ['last'], earlier: ['old', 'invalid'],
    });
  });
  it('gives yesterday priority across Monday and year boundaries', () => {
    const groups = groupSessions([row('sunday', local(2023, 12, 31)), row('sat', local(2023, 12, 30)), row('none', null)], new Date(2024, 0, 1));
    expect(groups.yesterday.map(s => s.session_id)).toEqual(['sunday']);
    expect(groups.lastWeek.map(s => s.session_id)).toEqual(['sat']);
    expect(groups.earlier.map(s => s.session_id)).toEqual(['none']);
  });
});
