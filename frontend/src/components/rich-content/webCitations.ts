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

export function citationsByMessage(messages: CitationMessage[]): Map<string, WebCitations> {
  const byMessage = new Map<string, WebCitations>();
  let current: WebCitations = new Map();
  for (const message of messages) {
    if (message.role === "user") current = new Map();
    if (message.role === "assistant" && current.size) byMessage.set(message.id, current);
    if (message.role !== "tool_result" || message.source === "mcp") continue;
    const sources = collectSources(message.tool_name, message.content);
    if (!sources.length) continue;
    const updated = new Map(current);
    for (const citation of sources) {
      const previous = updated.get(citation.url);
      // Prefer the search snippet over the start of a scraped page.
      updated.set(citation.url, {
        ...citation,
        title: citation.title || previous?.title || citation.hostname,
        snippet: message.tool_name === "web_scrape" && previous?.snippet
          ? previous.snippet : citation.snippet || previous?.snippet || "",
      });
    }
    current = updated;
  }
  return byMessage;
}
