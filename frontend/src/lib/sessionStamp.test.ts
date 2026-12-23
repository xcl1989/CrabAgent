import { expect, it } from "vitest";
import { sessionStamp } from "./sessionStamp";

it("formats local session times across midnight and year boundaries", () => {
  const fmt = (s: string) => sessionStamp(s, "昨天", new Date(2026, 0, 1, 1));
  expect(fmt("2026-01-01T00:09:00")).toBe("00:09");
  expect(fmt("2025-12-31T23:50:00")).toBe("昨天 23:50");
  expect(fmt("2025-12-30T23:50:00")).toBe("2025/12/30");
  expect(fmt("bad")).toBe("");
});
