import { memo, useMemo, useState } from "react";
import { Check, ChevronDown, ChevronUp, Copy } from "lucide-react";

const COLLAPSE_THRESHOLD = 32;
const COLLAPSE_PREVIEW = 24;

type LineKind = "add" | "del" | "hunk" | "meta" | "ctx";

function classifyLine(line: string): LineKind {
  if (line.startsWith("+++") || line.startsWith("---") || line.startsWith("diff --git") || line.startsWith("index ")) {
    return "meta";
  }
  if (line.startsWith("@@")) return "hunk";
  if (line.startsWith("+")) return "add";
  if (line.startsWith("-")) return "del";
  return "ctx";
}

export const DiffBlock = memo(function DiffBlock({ code }: { code: string }) {
  const [copied, setCopied] = useState(false);
  const [expanded, setExpanded] = useState(false);

  const { lines, additions, deletions } = useMemo(() => {
    const rawLines = code.split("\n");
    let add = 0;
    let del = 0;
    const parsed = rawLines.map((text) => {
      const kind = classifyLine(text);
      if (kind === "add") add += 1;
      else if (kind === "del") del += 1;
      return { text, kind };
    });
    return { lines: parsed, additions: add, deletions: del };
  }, [code]);

  const shouldCollapse = lines.length > COLLAPSE_THRESHOLD;
  const visibleLines = shouldCollapse && !expanded ? lines.slice(0, COLLAPSE_PREVIEW) : lines;

  const copyCode = async () => {
    try {
      await navigator.clipboard?.writeText(code);
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1500);
    } catch {
      // ignore
    }
  };

  return (
    <div className="crab-diff">
      <div className="crab-diff__header">
        <span className="crab-diff__meta">
          <span className="crab-diff__lang">diff</span>
          <span className="crab-diff__stat crab-diff__stat--add">+{additions}</span>
          <span className="crab-diff__stat crab-diff__stat--del">-{deletions}</span>
        </span>
        <button type="button" className="crab-diff__copy" onClick={copyCode} aria-label="复制 Diff">
          {copied ? <Check size={11} /> : <Copy size={11} />}
          <span>{copied ? "已复制" : "复制"}</span>
        </button>
      </div>
      <div className="crab-diff__body">
        {visibleLines.map((line, idx) => (
          <div key={idx} className={`crab-diff__line crab-diff__line--${line.kind}`}>
            <span className="crab-diff__ln" aria-hidden="true">
              {idx + 1}
            </span>
            <span className="crab-diff__text">{line.text || " "}</span>
          </div>
        ))}
      </div>
      {shouldCollapse && (
        <button type="button" className="crab-diff__toggle" onClick={() => setExpanded((v) => !v)}>
          {expanded ? (
            <>
              <ChevronUp size={12} /> 收起差异
            </>
          ) : (
            <>
              <ChevronDown size={12} /> 展开其余 {lines.length - COLLAPSE_PREVIEW} 行
            </>
          )}
        </button>
      )}
    </div>
  );
});
