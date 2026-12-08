export interface WebCitation {
  url: string;
  hostname: string;
  title: string;
  snippet: string;
}

export type WebCitations = ReadonlyMap<string, WebCitation>;

export function citationUrl(value: string): URL | undefined {
  if (!/^https?:\/\/[^/]/i.test(value) || /[\s\\]/.test(value)) return;
  try {
    const url = new URL(value);
    if (!url.username && !url.password) return url;
  } catch {
    // A malformed result is not a citation.
  }
}

function preview(text: string, limit: number): string {
  const plain = text.trim().replace(/\s+/g, " ");
  return plain.length > limit ? `${plain.slice(0, limit)}...` : plain;
}

function source(rawUrl: string, title: string, snippet: string): WebCitation | undefined {
  const url = citationUrl(rawUrl);
  if (!url) return;
  return { url: url.href, hostname: url.hostname, title: preview(title, 240), snippet: preview(snippet, 360) };
}

function collectSources(tool: string | undefined, content: string): WebCitation[] {
  if (tool === "web_search") {
    if (!content.startsWith("## Search results for ")) return [];
    // Both built-in providers use the same numbered title / URL / snippet format.
    return Array.from(content.matchAll(/^\d+\. \*\*(.+)\*\*\r?\n {3}(\S+)\r?\n(?: {3}([^\r\n]*))?/gm))
      .flatMap(([, title, url, snippet]) => source(url, title, snippet || "") ?? []);
  }
  if (tool === "web_scrape") {
    const match = /^(?:# (.*?)\r?\n)?(\S+)\r?\n\r?\n([\s\S]*)$/.exec(content);
    if (!match) return [];
    const [, title, url, body] = match;
    if (!body.trim() || body.startsWith("No elements matched selector:")) return [];
    const citation = source(url, title || "", body.slice(0, 1000));
    return citation ? [citation] : [];
  }
  return [];
}

interface CitationMessage {
  id: string;
  role: string;
  content: string;
  tool_name?: string;
  source?: string;
}

function citationsEqual(a: WebCitations | undefined, b: WebCitations): boolean {
  if (!a || a.size !== b.size) return false;
  for (const [url, item] of b) {
    const prev = a.get(url);
    if (!prev || prev.title !== item.title || prev.snippet !== item.snippet) return false;
  }
  return true;
}

/**
 * Lightweight structural signature for messages that can affect citation maps.
 * Streaming text/thinking deltas leave this signature unchanged so callers can
 * skip re-running regexes and keep per-message WebCitations identities stable.
 */
export function citationsSignature(messages: CitationMessage[]): string {
  const parts: string[] = [];
  for (const m of messages) {
    if (m.role === "user") {
      parts.push("u");
    } else if (m.role === "assistant") {
      parts.push(`a:${m.id}`);
    } else if (
      m.role === "tool_result" &&
      m.source !== "mcp" &&
      (m.tool_name === "web_search" || m.tool_name === "web_scrape")
    ) {
      parts.push(`t:${m.id}:${m.tool_name}:${m.content.length}`);
    }
  }
  return parts.join("|");
}

export function citationsByMessage(
  messages: CitationMessage[],
  previous?: Map<string, WebCitations>,
): Map<string, WebCitations> {
  const byMessage = new Map<string, WebCitations>();
  let current: WebCitations = new Map();
  for (const message of messages) {
    if (message.role === "user") current = new Map();
    if (message.role === "assistant" && current.size) {
      const prev = previous?.get(message.id);
      byMessage.set(message.id, citationsEqual(prev, current) ? prev! : current);
    }
    if (message.role !== "tool_result" || message.source === "mcp") continue;
    const sources = collectSources(message.tool_name, message.content);
    if (!sources.length) continue;
    const updated = new Map(current);
    for (const citation of sources) {
      const prevCitation = updated.get(citation.url);
      // Prefer the search snippet over the start of a scraped page.
      updated.set(citation.url, {
        ...citation,
        title: citation.title || prevCitation?.title || citation.hostname,
        snippet: message.tool_name === "web_scrape" && prevCitation?.snippet
          ? prevCitation.snippet : citation.snippet || prevCitation?.snippet || "",
      });
    }
    current = updated;
  }
  return byMessage;
}
