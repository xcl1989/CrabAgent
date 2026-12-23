import { describe, expect, it } from "vitest";
import { consumeDraftSnapshot, restoreFailedDraft } from "./chatDraft";

describe("chat draft snapshots", () => {
  it("clears the submitted composer value after ChatInput trims whitespace", () => {
    expect(consumeDraftSnapshot({ text: " hello  ", images: [], files: [] },
      { text: "hello", images: [], files: [] }).text).toBe("");
  });
  it("restores failed sends without overwriting later input or attachments", () => {
    const oldFile = { name: "old", path: "/old", size: 1 };
    const newFile = { name: "new", path: "/new", size: 2 };
    expect(restoreFailedDraft(
      { text: "new", images: ["new-image"], files: [newFile] },
      { text: "old", images: ["old-image"], files: [oldFile] },
    )).toEqual({ text: "old\nnew", images: ["old-image", "new-image"], files: [oldFile, newFile] });
  });
  it("consumes only the confirmed snapshot and retains later input", () => {
    const oldFile = { name: "old", path: "/old", size: 1 };
    const newFile = { name: "new", path: "/new", size: 2 };
    expect(consumeDraftSnapshot(
      { text: "later", images: ["old", "new"], files: [oldFile, newFile] },
      { text: "original", images: ["old"], files: [oldFile] },
    )).toEqual({ text: "later", images: ["new"], files: [newFile] });
  });
});
