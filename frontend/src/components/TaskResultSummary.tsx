import { useId, useState } from 'react';
import { Modal } from './ui/Modal';
import { ChevronRight, Maximize2 } from 'lucide-react';
import Markdown from 'react-markdown';
import remarkGfm from 'remark-gfm';
import { useTranslation } from 'react-i18next';

// Keep card previews inert: no image downloads, embedded charts or raw HTML.
function SummaryBody({ text, preview }: { text: string; preview: boolean }) {
  return (
    <div className={`markdown-body min-w-0 [overflow-wrap:anywhere] ${preview ? 'line-clamp-2' : ''}`}
      style={{ fontSize: '13px', lineHeight: '1.65', color: 'var(--text-secondary)' }}>
      <Markdown skipHtml remarkPlugins={[remarkGfm]} components={{
        img: ({ alt }) => <span>{alt}</span>,
        a: ({ href, children }) => !preview && href && /^https?:\/\//i.test(href)
          ? <a href={href} target="_blank" rel="noopener noreferrer">{children}</a> : <>{children}</>,
        table: ({ children }) => <div className="max-w-full overflow-x-auto"><table className="min-w-max">{children}</table></div>,
        pre: ({ children }) => <pre className="max-w-full overflow-x-auto">{children}</pre>,
      }}>{text}</Markdown>
    </div>
  );
}

export function TaskResultSummary({ text, title }: { text: string; title?: string }) {
  const { i18n } = useTranslation();
  const zh = i18n.language?.toLowerCase().startsWith('zh');
  const [expanded, setExpanded] = useState(false);
  const [reading, setReading] = useState(false);
  const id = useId();
  let body = text.trim();
  // Avoid repeating a title used as the first Markdown heading or paragraph.
  const firstLine = body.split('\n', 1)[0].replace(/^#{1,6}\s+/, '').trim();
  if (title?.trim() && firstLine === title.trim()) {
    const newline = body.indexOf('\n');
    body = newline < 0 ? '' : body.slice(newline + 1).trim();
  }
  if (!body || body === title?.trim()) return null;
  const lead = body.split('\n', 1)[0].replace(/^#{1,6}\s+/, '');
  const structured = /^(?:\||```|~~~|[-*+]\s|\d+\.\s|>)/.test(lead) || (lead.includes('|') && /\n\s*\|?\s*:?-{3,}/.test(body));
  const collapsible = structured || body.includes('\n') || body.length > 75;
  const preview = collapsible && !expanded;
  return (
    <div className="mt-1.5 min-w-0">
      <div id={id} className={expanded ? 'mt-3 max-h-[min(50vh,28rem)] overflow-auto border-t border-[var(--border-subtle)] pt-3 pr-1' : ''}>
        {(!preview || !structured) && <SummaryBody text={preview ? lead : body} preview={preview} />}
      </div>
      {collapsible && (
        <div className="mt-1 flex flex-wrap items-center gap-x-4">
        <button type="button" aria-expanded={expanded} aria-controls={id} onClick={() => setExpanded(value => !value)}
          className="mt-1 inline-flex items-center gap-1 rounded py-1 text-xs font-medium text-[var(--brand)] hover:underline focus-visible:outline-offset-2">
          <ChevronRight aria-hidden size={14} className={`motion-safe:transition-transform ${expanded ? '-rotate-90' : 'rotate-90'}`} />
          {expanded ? (zh ? '收起摘要' : 'Collapse summary') : (zh ? '查看摘要' : 'View summary')}
        </button>
        <button type="button" aria-haspopup="dialog" onClick={() => setReading(true)}
          className="mt-1 inline-flex items-center gap-1 rounded py-1 text-xs font-medium text-[var(--brand)] hover:underline focus-visible:outline-offset-2">
          <Maximize2 size={13} aria-hidden />{zh ? '大窗阅读' : 'Reading view'}
        </button>
        </div>
      )}
      {reading && (
        <Modal open onOpenChange={setReading} size="full" title={title || (zh ? '任务成果' : 'Task result')}
          description={zh ? '任务结果 · 阅读视图' : 'Task result · Reading view'}>
          <article className="mx-auto max-w-[780px] pb-4"><SummaryBody text={body} preview={false} /></article>
        </Modal>
      )}
    </div>
  );
}
