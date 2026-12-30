export interface MarkdownNodePosition {
  start?: { offset?: number };
  end?: { offset?: number };
}

/**
 * Determines whether a fenced code block at `position` is still open while the
 * enclosing assistant message is streaming.
 *
 * Once the block has a valid closing fence (or later non-whitespace markdown
 * already follows it, e.g. exiting a blockquote), it is considered complete
 * even if the overall message is still streaming.
 */
export function isCodeBlockStreaming(
  markdown: string,
  position: MarkdownNodePosition | undefined,
  isMessageStreaming: boolean,
): boolean {
  if (!isMessageStreaming) return false;
  const start = position?.start?.offset;
  const end = position?.end?.offset;
  if (
    typeof start !== "number" ||
    typeof end !== "number" ||
    start < 0 ||
    end < start ||
    end > markdown.length
  ) {
    return true;
  }

  if (markdown.slice(end).trim().length > 0) return false;

  const raw = markdown.slice(start, end);
  const openingMatch = /^[ \t]*(`{3,}|~{3,})/.exec(raw);
  if (!openingMatch) return false;

  const fence = openingMatch[1];
  const lastNewline = Math.max(raw.lastIndexOf("\n"), raw.lastIndexOf("\r"));
  if (lastNewline < 0) return true;

  const lastLine = raw.slice(lastNewline + 1);
  const stripped = lastLine.replace(/^(?:[ \t]*>[ \t]?)*[ \t]*/, "").replace(/[ \t]+$/, "");
  const isClosingFence =
    stripped.length >= fence.length &&
    [...stripped].every((ch) => ch === fence[0]);

  return !isClosingFence;
}
