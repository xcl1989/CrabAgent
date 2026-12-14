import { describe, expect, it } from "vitest";
import { countTextUnits, formatCompactCount } from "./textMetrics";

describe("countTextUnits", () => {
  it("counts English prose by words rather than letters", () => {
    const text =
      "Previous categorizations focused excessively on superficial cosmetic adjustments and micro-interactions rather than architectural depth.";
    expect(countTextUnits(text)).toEqual({ count: 14, kind: "words" });
  });

  it("counts Chinese text by characters", () => {
    const text = "先检查思考过程的长度统计逻辑，再更新前端展示。";
    expect(countTextUnits(text)).toEqual({ count: 21, kind: "chars" });
  });

  it("counts mixed Chinese-dominant text as chars (1 per Hanzi + 1 per Latin word)", () => {
    const text = "检查 MessageItem 里的 ThinkingItem 组件逻辑";
    // 8 CJK chars + 2 English words = 10
    expect(countTextUnits(text)).toEqual({ count: 10, kind: "chars" });
  });

  it("counts mixed English-dominant text as words", () => {
    const text = "Update the 思考过程 header label and word counter in MessageItem";
    // 4 CJK chars + 9 English words = 13, English dominates
    expect(countTextUnits(text)).toEqual({ count: 13, kind: "words" });
  });

  it("handles empty or punctuation-only strings", () => {
    expect(countTextUnits("")).toEqual({ count: 0, kind: "words" });
    expect(countTextUnits("... --- !!!")).toEqual({ count: 0, kind: "words" });
  });
});

describe("formatCompactCount", () => {
  it("formats counts below 1000 verbatim and >= 1000 with k suffix", () => {
    expect(formatCompactCount(42)).toBe("42");
    expect(formatCompactCount(999)).toBe("999");
    expect(formatCompactCount(1000)).toBe("1.0k");
    expect(formatCompactCount(1450)).toBe("1.5k");
  });
});
