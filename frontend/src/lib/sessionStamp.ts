/** Use local calendar days, not elapsed 24-hour periods. */
export function sessionStamp(value: string | null, yesterday: string, now = new Date()) {
  if (!value) return "";
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return "";
  const two = (n: number) => String(n).padStart(2, "0");
  const clock = `${two(date.getHours())}:${two(date.getMinutes())}`;
  if (date.toDateString() === now.toDateString()) return clock;
  const previous = new Date(now);
  previous.setDate(previous.getDate() - 1);
  if (date.toDateString() === previous.toDateString()) return `${yesterday} ${clock}`;
  const day = `${two(date.getMonth() + 1)}/${two(date.getDate())}`;
  return date.getFullYear() === now.getFullYear() ? day : `${date.getFullYear()}/${day}`;
}
