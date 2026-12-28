import type { QuestionPoint } from "../api/sessions";

// A turn owns the distance AFTER its dot. Log scales keep outliers readable.
export function turnGap(p: Partial<QuestionPoint>, compact = false) {
  const scale = (n: number, unit: number, max: number) =>
    Math.min(1, Math.log1p(n / unit) / Math.log1p(max / unit));
  // Count each visual result once, independently of image size and encoding.
  const replyUnits = (p.reply_chars ?? 0) + 300 * (p.visual_outputs ?? 0);
  const weight =
    0.35 * scale(replyUnits, 150, 6000) +
    0.4 * scale(p.tool_calls ?? 0, 2, 40) +
    0.15 * scale(Math.max(0, (p.iterations ?? 0) - 1), 2, 20) +
    0.1 * scale(p.result_chars ?? 0, 1000, 40000);
  return compact ? Math.round(36 + 28 * weight) : Math.round(16 + 40 * weight);
}

export function questionLayout(points: QuestionPoint[], compact: boolean) {
  let y = 18;
  const centers = points.map((p) => {
    const center = y;
    y += turnGap(p, compact);
    return center;
  });
  const height = y - 6;
  const edges = centers.map((center, i) => (i === 0 ? 0 : Math.floor((centers[i - 1] + center) / 2)));
  edges.push(height);
  function at(pixel: number) {
    let low = 0,
      high = centers.length;
    while (low + 1 < high) {
      const mid = (low + high) >> 1;
      if (edges[mid] <= pixel) low = mid;
      else high = mid;
    }
    return low;
  }
  return { centers, edges, height, at };
}
