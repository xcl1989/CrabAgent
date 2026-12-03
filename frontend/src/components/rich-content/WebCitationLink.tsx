import { ExternalLink } from "lucide-react";
import { Tooltip } from "../ui";
import type { WebCitation } from "./webCitations";

export function WebCitationLink({ source }: { source: WebCitation }) {
  return (
    <Tooltip asChild side="bottom" delayMs={180} content={
      <span className="block w-64 max-w-[calc(100vw-3rem)] space-y-1 py-1">
        <span className="block truncate text-[var(--text-secondary)]">{source.hostname}</span>
        <span className="block break-words text-sm font-semibold">{source.title}</span>
        {source.snippet && (
          <span className="line-clamp-3 break-words leading-relaxed text-[var(--text-secondary)]">{source.snippet}</span>
        )}
      </span>
    }>
      <a className="web-citation" href={source.url} target="_blank" rel="noopener noreferrer" aria-label={source.title}>
        <ExternalLink size={11} aria-hidden="true" />
        <span className="truncate">{source.hostname}</span>
      </a>
    </Tooltip>
  );
}
