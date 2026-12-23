// @vitest-environment jsdom
import { act } from 'react';
import { createRoot } from 'react-dom/client';
import { expect, it, vi } from 'vitest';
import { MessageItem } from './MessageItem';
import { markResultViewed, openTaskArtifact } from '../api/tasks';

vi.mock('../api/client', () => ({ api: {} }));
vi.mock('../i18n', () => ({ default: { language: 'en', t: (key: string) => key } }));
let language = 'en';
vi.mock('react-i18next', async (importOriginal) => ({ ...(await importOriginal<typeof import('react-i18next')>()), useTranslation: () => ({ i18n: { language }, t: (key: string) => key }) }));
vi.mock('../api/tasks', () => ({ markResultViewed: vi.fn().mockResolvedValue(undefined), openTaskArtifact: vi.fn().mockResolvedValue(undefined) }));

it('renders factual verification and checks, opens files, and switches language', () => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
  const host = document.createElement('div');
  const root = createRoot(host);
  const result = { task_id: 7, title: 'Report', status: 'partial', verification_status: 'failed', checks: { passed: 1, total: 3 }, files: ['a/report.md'], result_summary: '# Report\n\nDetailed result.' };
  const render = () => act(() => root.render(<MessageItem item={{ id: '1', role: 'task_result', content: '', task_result: { ...result } }} />));
  try {
    render();
    expect(host.textContent).toContain('Partial result');
    expect(host.textContent).toContain('Verification failed');
    expect(host.textContent).toContain('Checks 1/3');
    expect(host.textContent?.match(/Report/g)).toHaveLength(1);
    act(() => Array.from(host.querySelectorAll('button')).find(b => b.textContent?.includes('a/report.md'))!.click());
    expect(openTaskArtifact).toHaveBeenCalledWith(7, 'a/report.md');
    expect(markResultViewed).toHaveBeenCalledWith(7);
    const locate = vi.fn();
    act(() => root.render(<MessageItem onLocateReply={locate} item={{ id: '1', role: 'task_result', content: '', replyAnchor: 'db-42', task_result: result }} />));
    expect(host.textContent).not.toContain('Detailed result.');
    expect(host.textContent).toContain('Checks 1/3');
    act(() => Array.from(host.querySelectorAll('button')).find(b => b.textContent?.includes('Go to reply'))!.click());
    expect(locate).toHaveBeenCalledWith('db-42');
    language = 'zh-CN';
    render();
    expect(host.textContent).toContain('阶段性成果');
    expect(host.textContent).toContain('验证未通过');
    expect(host.textContent).toContain('检查 1/3');
    result.verification_status = '';
    render();
    expect(host.textContent).toContain('尚未验证');
    expect(host.textContent).not.toContain('验证通过');
    act(() => root.render(<MessageItem item={{ id: 'db-42', role: 'assistant', content: 'Final reply body' }} />));
    const replyEl = host.querySelector<HTMLElement>('[data-reply-id="db-42"]');
    expect(replyEl).not.toBeNull();
    expect(replyEl?.hasAttribute('tabindex')).toBe(false);
    expect(replyEl?.className).not.toContain('focus:ring-');
  } finally {
    act(() => root.unmount());
    vi.unstubAllGlobals();
    language = 'en';
  }
});
