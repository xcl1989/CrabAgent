import type { Session } from '../api/sessions';

export const sessionGroupKeys = ['pinned', 'today', 'yesterday', 'thisWeek', 'lastWeek', 'earlier'] as const;
export type SessionGroupKey = typeof sessionGroupKeys[number];

/** Calendar weeks start on Monday; invalid dates are placed in Earlier. */
export function groupSessions(sessions: Session[], now = new Date()): Record<SessionGroupKey, Session[]> {
  const result = Object.fromEntries(sessionGroupKeys.map(key => [key, []])) as unknown as Record<SessionGroupKey, Session[]>;
  const today = new Date(now.getFullYear(), now.getMonth(), now.getDate());
  const yesterday = new Date(today); yesterday.setDate(today.getDate() - 1);
  const week = new Date(today); week.setDate(today.getDate() - (today.getDay() + 6) % 7);
  const lastWeek = new Date(week); lastWeek.setDate(week.getDate() - 7);
  for (const session of sessions) {
    const date = new Date(session.updated_at || session.created_at || '');
    const time = date.getTime();
    const key: SessionGroupKey = session.pinned ? 'pinned'
      : !Number.isFinite(time) ? 'earlier'
      : time >= today.getTime() ? 'today'
      : time >= yesterday.getTime() ? 'yesterday'
      : time >= week.getTime() ? 'thisWeek'
      : time >= lastWeek.getTime() ? 'lastWeek' : 'earlier';
    result[key].push(session);
  }
  return result;
}
