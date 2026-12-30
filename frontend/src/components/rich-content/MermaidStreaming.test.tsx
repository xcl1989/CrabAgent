// @vitest-environment jsdom
import { act } from "react";
import { createRoot } from "react-dom/client";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { RichMarkdown } from "./RichMarkdown";
import { isCodeBlockStreaming } from "./streamingCodeBlock";

const mermaidMock = vi.hoisted(() => ({
  initialize: vi.fn(),
  parse: vi.fn(async () => true),
  render: vi.fn(async (id: string, source: string) => ({
    svg: `<svg data-render-id="${id}" data-source="${source.replace(/"/g, "&quot;")}"><g /></svg>`,
  })),
}));

vi.mock("mermaid", () => ({ default: mermaidMock }));

async function flushMicrotasks() {
  for (let i = 0; i < 6; i += 1) {
    await Promise.resolve();
  }
}

describe("isCodeBlockStreaming", () => {
  it("returns false when the enclosing message is no longer streaming", () => {
    const md = "```mermaid\ngraph TD\n  A --> B\n";
    expect(isCodeBlockStreaming(md, { start: { offset: 0 }, end: { offset: md.length } }, false)).toBe(false);
  });

  it("keeps an unclosed fenced block streaming across partial lines and partial closing fences", () => {
    for (const md of [
      "```mermaid",
      "```mermaid\ngraph TD\n  A --> B\n",
      "```mermaid\ngraph TD\n  A --> B\n``",
      "````mermaid\ngraph TD\n  A --> B\n```",
      "~~~mermaid\ngraph TD\n  A --> B\n~~",
    ]) {
      expect(isCodeBlockStreaming(md, { start: { offset: 0 }, end: { offset: md.length } }, true)).toBe(true);
    }
  });

  it("marks a fenced block complete as soon as its closing fence arrives", () => {
    const closedAtEof = "```mermaid\ngraph TD\n  A --> B\n```";
    expect(isCodeBlockStreaming(closedAtEof, { start: { offset: 0 }, end: { offset: closedAtEof.length } }, true)).toBe(false);

    const withCrlf = "```mermaid\r\ngraph TD\r\n  A --> B\r\n```  \r\n";
    expect(isCodeBlockStreaming(withCrlf, { start: { offset: 0 }, end: { offset: withCrlf.length - 2 } }, true)).toBe(false);

    const fourTicks = "````mermaid\ngraph TD\n  A --> B\n```\n````";
    expect(isCodeBlockStreaming(fourTicks, { start: { offset: 0 }, end: { offset: fourTicks.length } }, true)).toBe(false);

    const tildeFence = "~~~mermaid\ngraph TD\n  A --> B\n~~~";
    expect(isCodeBlockStreaming(tildeFence, { start: { offset: 0 }, end: { offset: tildeFence.length } }, true)).toBe(false);

    const withTrailingProse = "```mermaid\ngraph TD\n  A --> B\n```\n\n核心是五个概念：";
    expect(isCodeBlockStreaming(withTrailingProse, { start: { offset: 0 }, end: { offset: 33 } }, true)).toBe(false);
  });

  it("handles fenced blocks inside blockquotes and lists", () => {
    const openQuote = "> ```mermaid\n> A --> B\n";
    expect(isCodeBlockStreaming(openQuote, { start: { offset: 2 }, end: { offset: 22 } }, true)).toBe(true);

    const closedQuote = "> ```mermaid\n> A --> B\n> ```";
    expect(isCodeBlockStreaming(closedQuote, { start: { offset: 2 }, end: { offset: closedQuote.length } }, true)).toBe(false);

    const exitedQuote = "> ```mermaid\n> A --> B\n\noutside";
    expect(isCodeBlockStreaming(exitedQuote, { start: { offset: 2 }, end: { offset: 22 } }, true)).toBe(false);

    const closedList = "- item\n\n  ```mermaid\n  A --> B\n  ```\n";
    expect(isCodeBlockStreaming(closedList, { start: { offset: 10 }, end: { offset: closedList.length - 1 } }, true)).toBe(false);
  });
});

describe("RichMarkdown streaming Mermaid rendering", () => {
  beforeEach(() => {
    vi.stubGlobal("IS_REACT_ACT_ENVIRONMENT", true);
    mermaidMock.initialize.mockClear();
    mermaidMock.parse.mockClear();
    mermaidMock.render.mockClear();
  });

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it("preloads Mermaid while open, renders immediately on closing fence, and does not remount on prose deltas or stream end", async () => {
    const host = document.createElement("div");
    const root = createRoot(host);

    const openChunk = "## 二、整体架构\n\n```mermaid\ngraph TD\n  A --> B\n";
    const closedChunk = "## 二、整体架构\n\n```mermaid\ngraph TD\n  A --> B\n```\n\n核心是五个概念：";
    const moreProseChunk = `${closedChunk}\n\n| 对象 | 职责 |\n| --- | --- |\n| Watch | 持续关注 |`;

    try {
      await act(async () => {
        root.render(<RichMarkdown isStreaming>{openChunk}</RichMarkdown>);
        await flushMicrotasks();
      });

      expect(host.textContent).toContain("等待图表内容完成");
      expect(host.querySelector(".mermaid-diagram svg")).toBeNull();
      expect(mermaidMock.initialize).toHaveBeenCalledTimes(1);
      expect(mermaidMock.render).not.toHaveBeenCalled();
      expect(mermaidMock.parse).not.toHaveBeenCalled();

      await act(async () => {
        root.render(<RichMarkdown isStreaming>{closedChunk}</RichMarkdown>);
        await flushMicrotasks();
      });

      const svgWhileStreaming = host.querySelector(".mermaid-diagram svg");
      expect(svgWhileStreaming).not.toBeNull();
      expect(mermaidMock.parse).toHaveBeenCalledTimes(1);
      expect(mermaidMock.render).toHaveBeenCalledTimes(1);

      await act(async () => {
        root.render(<RichMarkdown isStreaming>{moreProseChunk}</RichMarkdown>);
        await flushMicrotasks();
      });

      expect(host.querySelector(".mermaid-diagram svg")).toBe(svgWhileStreaming);
      expect(mermaidMock.render).toHaveBeenCalledTimes(1);

      await act(async () => {
        root.render(<RichMarkdown isStreaming={false}>{moreProseChunk}</RichMarkdown>);
        await flushMicrotasks();
      });

      expect(host.querySelector(".mermaid-diagram svg")).toBe(svgWhileStreaming);
      expect(mermaidMock.render).toHaveBeenCalledTimes(1);
    } finally {
      act(() => root.unmount());
    }
  });

  it("renders an earlier closed Mermaid block while a later Mermaid block is still streaming", async () => {
    const host = document.createElement("div");
    const root = createRoot(host);

    const md = [
      "```mermaid",
      "graph TD",
      "  A --> B",
      "```",
      "",
      "中间说明",
      "",
      "```mermaid",
      "sequenceDiagram",
      "  Alice->>Bob: Hi",
      "",
    ].join("\n");

    try {
      await act(async () => {
        root.render(<RichMarkdown isStreaming>{md}</RichMarkdown>);
        await flushMicrotasks();
      });

      expect(host.querySelectorAll(".mermaid-diagram svg")).toHaveLength(1);
      expect(host.textContent).toContain("等待图表内容完成");
      expect(mermaidMock.render).toHaveBeenCalledTimes(1);
    } finally {
      act(() => root.unmount());
    }
  });
});
