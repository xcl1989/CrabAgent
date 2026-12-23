import type { ReactNode } from 'react';
import { CheckCircle2 } from 'lucide-react';
import { useTranslation } from 'react-i18next';
import type { ChatMessage } from './MessageItem';

export interface TurnChanges {
  molt_id?: string;
  incomplete: boolean;
  files: { file: string; created?: boolean; added?: number; removed?: number; diff?: string; truncated?: boolean }[];
}

export function TurnStats({ stats: s, children }: { stats?: ChatMessage['stats']; children?: ReactNode }) {
  const zh = useTranslation().i18n.language.startsWith('zh');
  if (!s) return <>{children}</>;

  const files = s.changes?.files || [];

  // Latest single LLM call breakdown (current context step).
  // For single-step historical rows without `lastPrompt`, fall back to `totalPrompt`.
  const hasLatestBreakdown =
    (typeof s.lastPrompt === 'number' && s.lastPrompt > 0) ||
    ((s.iterations || 0) <= 1 && typeof s.totalPrompt === 'number' && s.totalPrompt > 0);
  const lastPrompt = typeof s.lastPrompt === 'number' && s.lastPrompt > 0 ? s.lastPrompt : (s.totalPrompt || 0);
  const lastCached = typeof s.lastPrompt === 'number' && s.lastPrompt > 0 ? (s.lastCached || 0) : (s.totalCached || 0);
  const lastCompletion = typeof s.lastPrompt === 'number' && s.lastPrompt > 0 ? (s.lastCompletion || 0) : (s.totalCompletion || 0);

  const parts: string[] = [];
  if (s.model) parts.push(s.model);
  if (s.elapsed) parts.push(`${s.elapsed}s`);
  if (s.toolCount) parts.push(zh ? `${s.toolCount} 次工具调用` : `${s.toolCount} tools`);
  if (hasLatestBreakdown) {
    parts.push(
      zh
        ? `输入 ${lastPrompt.toLocaleString()}`
        : `In ${lastPrompt.toLocaleString()}`,
    );
    parts.push(
      zh
        ? `缓存 ${lastCached.toLocaleString()}`
        : `Cached ${lastCached.toLocaleString()}`,
    );
    parts.push(
      zh
        ? `输出 ${lastCompletion.toLocaleString()}`
        : `Out ${lastCompletion.toLocaleString()}`,
    );
  } else if (s.tokens) {
    parts.push(zh ? `上下文 ${s.tokens.toLocaleString()}` : `Context ${s.tokens.toLocaleString()}`);
  }

  // Hover tooltip preserves turn-level cumulative total when the turn spanned multiple iterations.
  let tooltip: string | undefined;
  if (s.totalPrompt && (s.iterations || 0) > 1) {
    const turnTotal = s.totalPrompt + (s.totalCompletion || 0);
    const hitRate = s.totalCached ? Math.round((s.totalCached / s.totalPrompt) * 100) : 0;
    tooltip = zh
      ? `本轮 ${s.iterations} 轮累计 ${turnTotal.toLocaleString()} tokens（输入 ${s.totalPrompt.toLocaleString()}${s.totalCached ? ` · 缓存 ${hitRate}%` : ''} · 输出 ${(s.totalCompletion || 0).toLocaleString()}）`
      : `${s.iterations} iterations · total ${turnTotal.toLocaleString()} tokens (in ${s.totalPrompt.toLocaleString()}${s.totalCached ? ` · cached ${hitRate}%` : ''} · out ${(s.totalCompletion || 0).toLocaleString()})`;
  }

  return (
    <div className="mb-5 text-[11px] text-[var(--text-secondary)] tabular-nums">
      <div
        title={tooltip}
        className="inline-flex flex-wrap items-center gap-x-1.5 gap-y-1 px-3 py-1.5 rounded-full font-mono bg-[var(--bg-secondary)] border border-[var(--border)] text-[var(--text-secondary)]"
      >
        <CheckCircle2 size={12} className="text-[var(--success)] shrink-0" />
        {parts.map((p, idx) => (
          <span key={idx} className="inline-flex items-center">
            {idx > 0 && <span className="text-[var(--border-strong)] mr-1.5">·</span>}
            {p}
          </span>
        ))}
        {children}
      </div>
      {s.changes && (
        <details className="mt-2 rounded-lg border border-[var(--border)] p-2">
          <summary className="cursor-pointer" title={s.changes.molt_id || undefined}>
            {zh ? '本轮受管写入' : 'Managed changes'} · {files.length} {zh ? '个文件' : 'files'} · Molt
          </summary>
          <p className="my-1">
            {zh ? '仅包含可追踪的 write / edit，不含终端修改。' : 'Tracked write / edit only, excluding shell commands.'}
            {s.changes.incomplete && (zh ? ' 部分记录缺失。' : ' Partial records.')}
          </p>
          {files.map((f) => (
            <details key={f.file} className="border-t border-[var(--border)] py-1">
              <summary className="cursor-pointer break-all font-mono">
                {f.created && (zh ? '新建 ' : 'New ')}
                {f.file}{' '}
                {f.added == null ? (
                  zh ? '差异不可用' : 'Diff unavailable'
                ) : (
                  <>
                    <span className="text-[var(--success)]">+{f.added}</span>{' '}
                    <span className="text-[var(--danger)]">−{f.removed}</span>
                  </>
                )}
              </summary>
              {f.diff && (
                <pre className="max-h-72 overflow-auto overscroll-contain p-2 bg-[var(--bg-secondary)] select-text">
                  {f.diff.split('\n').map((line, i) => (
                    <span
                      className="block"
                      key={i}
                      style={{
                        color: line.startsWith('+')
                          ? 'var(--success)'
                          : line.startsWith('-')
                            ? 'var(--danger)'
                            : undefined,
                      }}
                    >
                      {line}
                    </span>
                  ))}
                </pre>
              )}
              {f.truncated && (zh ? '仅展示部分差异' : 'Preview truncated')}
            </details>
          ))}
        </details>
      )}
    </div>
  );
}
