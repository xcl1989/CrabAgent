// @vitest-environment jsdom
import { act } from 'react';
import { createRoot } from 'react-dom/client';
import { expect, it, vi } from 'vitest';
import { TaskResultSummary } from './TaskResultSummary';

vi.mock('react-i18next', () => ({ useTranslation: () => ({ i18n: { language: 'en' }, t: (key: string) => key }) }));

it('previews only the lead and expands a formatted table without loading images', () => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
  const host = document.createElement('div');
  const root = createRoot(host);
  try {
    const text = '已**修复**。\n\n### 行为\n\n|命令|结果|\n|---|---|\n|`pwd`|项目|\n\n![说明](https://example.org/a)';
    act(() => root.render(<TaskResultSummary text={text} />));
    expect(host.querySelector('strong')?.textContent).toBe('修复');
    expect(host.textContent).not.toContain('行为');
    const toggle = host.querySelector('button')!;
    act(() => toggle.click());
    expect(toggle.getAttribute('aria-expanded')).toBe('true');
    expect(host.querySelector('h3')?.textContent).toBe('行为');
    expect(host.querySelector('td code')?.textContent).toBe('pwd');
    expect(host.querySelector('img')).toBeNull();
    act(() => toggle.click());
    expect(host.querySelector('table')).toBeNull();
    act(() => root.render(<TaskResultSummary text="短摘要" />));
    expect(host.querySelector('button')).toBeNull();
  } finally {
    act(() => root.unmount());
    vi.unstubAllGlobals();
  }
});

it('avoids repeating the title and localizes the summary control', () => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
  const host = document.createElement('div');
  const root = createRoot(host);
  try {
    act(() => root.render(<TaskResultSummary title="Delivery" text={'# Delivery\n\nDetails here.\n\nMore details.'} />));
    expect(host.textContent).not.toContain('Delivery');
    expect(host.textContent).toContain('Details here.');
    expect(host.querySelector('button')?.textContent).toContain('View summary');
    act(() => root.render(<TaskResultSummary title="Delivery" text="# Delivery" />));
    expect(host.textContent).toBe('');
  } finally {
    act(() => root.unmount());
    vi.unstubAllGlobals();
  }
});

it('opens the last paragraph in a reading dialog without first expanding the preview', async () => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
  const host = document.createElement('div');
  const root = createRoot(host);
  try {
    act(() => root.render(<TaskResultSummary text={'Intro\n\n' + 'Long text '.repeat(500) + '\n\nFinal paragraph'} />));
    await act(async () => host.querySelector<HTMLButtonElement>('[aria-haspopup="dialog"]')!.click());
    expect(document.querySelector('[role="dialog"] article')?.textContent).toContain('Final paragraph');
  } finally {
    act(() => root.unmount());
    vi.unstubAllGlobals();
  }
});
