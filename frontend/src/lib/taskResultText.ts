// Match exact replies or known server truncations, never a title or a fuzzy prefix.
const marker = '\n\n… 摘要已截短，请查看对话原文。';
export function matchesTaskReply(summary: string, reply: string): boolean {
  if (!summary.trim() || !reply.trim()) return false;
  if (summary.trim() === reply.trim()) return true;
  const marked = summary.endsWith(marker);
  if (!marked && ![300, 1000, 4000].includes(Array.from(summary).length)) return false;
  const prefix = marked ? summary.slice(0, -marker.length) : summary;
  return !!prefix.trim() && reply.startsWith(prefix);
}
