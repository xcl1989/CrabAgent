import { it, expect } from "vitest";
import { questionLayout, turnGap } from "./questionLayout";
const base = { id: 1, sequence: 1, created_at: null, preview: "ok" };
it("weights only the following span and locates variable-height nodes", () => {
  const large = { ...base, reply_chars: 6000, iterations: 30, tool_calls: 100, result_chars: 60000 };
  const medium = { ...base, reply_chars: 900, tool_calls: 4 };
  const { centers, at, edges } = questionLayout([base, large, medium, base], false);
  expect(centers).toEqual([18, 34, 90, 90 + turnGap(medium)]);
  expect(turnGap(medium)).toBeGreaterThan(16);
  expect(turnGap(medium)).toBeLessThan(56);
  centers.forEach((y, i) => {
    expect(at(y)).toBe(i);
    expect(at(edges[i])).toBe(i);
    expect(at(edges[i + 1] - 1)).toBe(i);
  });
  expect(turnGap(base, true)).toBe(36);
});

it("assigns visual output to its originating span without adding a node", () => {
  const plain = { ...base, tool_calls: 1 };
  const { centers } = questionLayout([{ ...plain, visual_outputs: 1 }, base], false);
  expect(centers).toHaveLength(2);
  expect(centers[1] - centers[0]).toBeGreaterThan(turnGap(plain));
});
