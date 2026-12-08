import { describe, expect, it, vi } from "vitest";
import { renderToStaticMarkup } from "react-dom/server";
import { RichMarkdown } from "./RichMarkdown";
import { citationsByMessage, citationsSignature, citationUrl } from "./webCitations";
import { dbMessagesToChat, sseEventToMessages } from "../../lib/messageTransforms";

vi.mock("../../api/client", () => ({ api: {} }));

const url = "https://example.com/article(a)?x=1&y=2";
const search = `## Search results for "test"\n\n1. **Article title**\n   ${url}\n   A short preview.\n\n2. **Unsafe**\n   javascript:alert(1)\n`;
const answer = `A sourced claim. [source](<${url}>)`;
const reply = { id: "reply", role: "assistant", content: answer };

function render(markdown: string, citations = citationsByMessage([
  { id: "result", role: "tool_result", content: search, tool_name: "web_search" }, reply,
]).get(reply.id), isStreaming = false) {
  return renderToStaticMarkup(<RichMarkdown citations={citations} isStreaming={isStreaming}>{markdown}</RichMarkdown>);
}

describe("inline web citations", () => {
  it("renders a citation as a domain pill with an external link", () => {
    for (const streaming of [true, false]) {
      const html = render(answer, undefined, streaming);
      expect(html).toContain('class="web-citation"');
      expect(html).toContain('aria-label="Article title"');
      expect(html).toContain('href="https://example.com/article(a)?x=1&amp;y=2"');
      expect(html).toContain('rel="noopener noreferrer"');
      expect(html).toContain(">example.com</span>");
    }
  });

  it("leaves ordinary links, unmatched URLs and code untouched", () => {
    const html = render(`[Article](<${url}>) [source](https://other.example) \`${answer}\``);
    expect(html).not.toContain('class="web-citation"');
    expect(html).toContain('href="https://other.example"');
    expect(html).toContain("<code>");
  });

  it("scopes verified sources to the current user turn and ignores other tools", () => {
    const result = { id: "result", role: "tool_result", content: search, tool_name: "web_search" };
    const mapping = citationsByMessage([
      { ...reply, id: "before" }, result, reply,
      { id: "user", role: "user", content: "next question" },
      { ...result, id: "mcp", source: "mcp" },
      { ...result, id: "other", tool_name: "bash" },
      { ...reply, id: "after" },
    ]);
    expect([...mapping.keys()]).toEqual([reply.id]);
    expect(mapping.get(reply.id)?.size).toBe(1);
    expect(mapping.get(reply.id)?.get(url)?.snippet).toBe("A short preview.");
  });

  it("reads page previews and ignores selector failures", () => {
    const content = `# Page title\n${url}\n\nText from the page`;
    const tool = { id: "scrape", role: "tool_result", content, tool_name: "web_scrape" };
    expect(citationsByMessage([tool, reply]).get(reply.id)?.get(url)).toMatchObject({ title: "Page title", snippet: "Text from the page" });
    expect(citationsByMessage([{ ...tool, content: `${url}\n\nNo elements matched selector: article` }, reply]).size).toBe(0);
    expect(citationUrl("https://user:password@example.com")).toBeUndefined();
    expect(citationUrl("file:///tmp/file")).toBeUndefined();
  });

  it("preserves tool provenance in live and restored messages", () => {
    const messages = sseEventToMessages({
      timestamp: 0, type: "tool_result", data: { name: "web_search", result: search, id: "search-id" },
    }, []);
    expect(citationsByMessage([...messages, reply]).get(reply.id)?.has(url)).toBe(true);
    const restored = dbMessagesToChat([
      { id: 1, sequence: 1, role: "tool", name: "web_search", content: search, created_at: null },
      { id: 2, sequence: 2, role: "assistant", content: answer, created_at: null },
    ]);
    expect(citationsByMessage(restored).get("db-2")?.has(url)).toBe(true);
  });

  it("keeps signature stable during text streaming and preserves unchanged citation map references", () => {
    const tool = { id: "t1", role: "tool_result", content: search, tool_name: "web_search" };
    const firstMsgs = [tool, { id: "a1", role: "assistant", content: "partial" }];
    const streamedMsgs = [tool, { id: "a1", role: "assistant", content: "partial + more streamed tokens" }];
    expect(citationsSignature(streamedMsgs)).toBe(citationsSignature(firstMsgs));

    const map1 = citationsByMessage(firstMsgs);
    const nextTurnMsgs = [...streamedMsgs, { id: "u2", role: "user", content: "follow-up" }, { id: "a2", role: "assistant", content: "ok" }];
    const map2 = citationsByMessage(nextTurnMsgs, map1);
    expect(map2.get("a1")).toBe(map1.get("a1"));
  });
});
