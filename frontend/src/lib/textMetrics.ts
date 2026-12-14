const CJK_RE = /[\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff\u3040-\u30ff\uac00-\ud7af]/g;
const WORD_RE = /[A-Za-z0-9\u00c0-\u024f]+(?:['’-][A-Za-z0-9\u00c0-\u024f]+)*/g;

export interface TextUnitCount {
  count: number;
  kind: "chars" | "words";
}

/**
 * Count human-readable length for mixed CJK / Latin text:
 * - Each CJK character (Hanzi / Kana / Hangul) counts as 1.
 * - Each contiguous Latin/numeric word counts as 1.
 * Reports `"chars"` when CJK makes up at least half of the counted units,
 * and `"words"` when Latin/numeric words dominate.
 */
export function countTextUnits(text: string): TextUnitCount {
  if (!text) return { count: 0, kind: "words" };
  const cjkCount = text.match(CJK_RE)?.length ?? 0;
  const wordCount = text.match(WORD_RE)?.length ?? 0;
  const count = cjkCount + wordCount;
  if (count === 0) return { count: 0, kind: "words" };
  return {
    count,
    kind: cjkCount > 0 && cjkCount >= wordCount ? "chars" : "words",
  };
}

export function formatCompactCount(count: number): string {
  if (count >= 1000) {
    return `${(Math.round(count / 100) / 10).toFixed(1)}k`;
  }
  return String(count);
}
