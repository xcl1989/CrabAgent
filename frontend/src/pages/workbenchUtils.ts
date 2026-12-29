export type TileWidth = "quarter" | "third" | "half" | "two_thirds" | "full";

export const WIDTH_OPTIONS: {
  value: TileWidth;
  short: string;
  label: string;
}[] = [
  { value: "quarter", short: "1/4", label: "1/4 宽" },
  { value: "third", short: "1/3", label: "1/3 宽" },
  { value: "half", short: "1/2", label: "1/2 宽" },
  { value: "two_thirds", short: "2/3", label: "2/3 宽" },
  { value: "full", short: "全宽", label: "全宽" },
];

export const REFRESH_INTERVALS: { value: number; label: string }[] = [
  { value: 300, label: "5 分钟" },
  { value: 900, label: "15 分钟" },
  { value: 3600, label: "1 小时" },
  { value: 86400, label: "24 小时" },
];

export function resolveWidth(
  width: TileWidth | null | undefined,
  kind: string,
): TileWidth {
  if (width) return width;
  if (["projects", "rank", "trend", "table"].includes(kind)) return "full";
  return "half";
}

export function widthClass(
  width: TileWidth | null | undefined,
  kind: string,
): string {
  return "w-" + resolveWidth(width, kind);
}

export function formatRefreshInterval(seconds: number): string {
  if (seconds >= 3600 && seconds % 3600 === 0) {
    return `${seconds / 3600} 小时`;
  }
  return `${Math.max(1, Math.round(seconds / 60))} 分钟`;
}

export function formatNextRefresh(
  updatedAt: string | undefined,
  refreshSeconds: number,
): string {
  if (!updatedAt) return "";
  const base = Date.parse(updatedAt);
  if (!Number.isFinite(base)) return "";
  const target = new Date(base + refreshSeconds * 1000);
  if (target.getTime() <= Date.now()) return "";
  const now = new Date();
  const sameDay =
    target.getFullYear() === now.getFullYear() &&
    target.getMonth() === now.getMonth() &&
    target.getDate() === now.getDate();
  const tomorrow = new Date(now);
  tomorrow.setDate(now.getDate() + 1);
  const isTomorrow =
    target.getFullYear() === tomorrow.getFullYear() &&
    target.getMonth() === tomorrow.getMonth() &&
    target.getDate() === tomorrow.getDate();
  const hhmm = target.toLocaleTimeString([], {
    hour: "2-digit",
    minute: "2-digit",
  });
  if (sameDay) return hhmm;
  if (isTomorrow) return `明天 ${hhmm}`;
  return `${target.getMonth() + 1}/${target.getDate()} ${hhmm}`;
}
