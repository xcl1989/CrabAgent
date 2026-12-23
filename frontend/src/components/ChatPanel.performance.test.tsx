// @vitest-environment jsdom
import { act } from 'react';
import { createRoot } from 'react-dom/client';
import { expect, it, vi } from 'vitest';
import ChatPanel from './ChatPanel';

vi.mock('react-i18next', () => ({ useTranslation: () => ({ t: (k: string, fallback?: string) => fallback ?? k }) }));
vi.mock('./MessageItem', () => ({ MessageItem: ({ item }: { item: { id: string; content: string } }) => <div data-message={item.id}>{item.content}</div> }));
vi.mock('./ExecutionTreePanel', () => ({ default: () => null }));

it('reproducible long conversation streaming and session restore', () => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  const oldScrollTo = HTMLElement.prototype.scrollTo;
  HTMLElement.prototype.scrollTo = function () {};
  const oldResize = globalThis.ResizeObserver;
  const oldRaf = globalThis.requestAnimationFrame;
  const oldCancel = globalThis.cancelAnimationFrame;
  globalThis.ResizeObserver = class { observe() {} unobserve() {} disconnect() {} } as any;
  globalThis.requestAnimationFrame = ((cb: FrameRequestCallback) => setTimeout(() => cb(performance.now()), 0)) as any;
  globalThis.cancelAnimationFrame = ((id: number) => clearTimeout(id)) as any;
  const host = document.createElement('div'); document.body.append(host);
  const root = createRoot(host);
  const history = Array.from({length: 1000}, (_, i) => ({ id: `h${i}`, role: i % 2 ? 'assistant' : 'user', content: `message ${i}` }));
  const tail = { id: 'tail', role: 'assistant', content: '', isStreaming: true };
  const render = (sessionId: string, messages: typeof history) => act(() => root.render(<ChatPanel sessionId={sessionId} messages={messages} connected sending />));
  try {
    const start = performance.now();
    render('perf-a', [...history, tail]);
    const initial = performance.now() - start;
    const scroller = host.querySelector('.chat-scroll') as HTMLElement;
    let top = 500;
    Object.defineProperties(scroller, { scrollHeight: { configurable: true, get: () => 5000 }, clientHeight: { configurable: true, get: () => 500 }, scrollTop: { configurable: true, get: () => top, set: (v: number) => { top = v; } } });
    scroller.scrollTo = ((options: ScrollToOptions) => { top = Math.min(options?.top ?? 0, 4500); }) as typeof scroller.scrollTo;
    act(() => scroller.dispatchEvent(new WheelEvent('wheel', { deltaY: -20, bubbles: true })));
    const streamingStart = performance.now();
    for (let i = 0; i < 20; i++) render('perf-a', [...history, {...tail, content: 'x'.repeat(i + 1)}]);
    const stream = performance.now() - streamingStart;
    expect(top).toBe(500);
    expect(host.querySelectorAll('[data-message]').length).toBe(1001);
    render('perf-b', [{id: 'b', role: 'user', content: 'b'}]);
    render('perf-a', [...history, tail]);
    expect(top).toBe(500);
    console.log(`ChatPanel jsdom mock 1001 messages: initial=${initial.toFixed(1)}ms, 20 streaming commits=${stream.toFixed(1)}ms, mean=${(stream / 20).toFixed(1)}ms`);
  } finally {
    act(() => root.unmount()); host.remove();
    HTMLElement.prototype.scrollTo = oldScrollTo;
    globalThis.ResizeObserver = oldResize; globalThis.requestAnimationFrame = oldRaf; globalThis.cancelAnimationFrame = oldCancel;
  }
});
