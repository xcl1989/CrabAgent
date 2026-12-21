// @vitest-environment jsdom
import { act } from 'react';
import { createRoot } from 'react-dom/client';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import { dashboardDelay, useVisiblePoll } from './useVisiblePoll';

const poll = vi.fn<(signal: AbortSignal) => Promise<number>>();
let root: ReturnType<typeof createRoot>;
function Probe({ enabled = true }) {
  const refresh = useVisiblePoll(enabled, poll);
  return <button onClick={refresh} />;
}
beforeEach(() => {
  (globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
  vi.useFakeTimers();
  root = createRoot(document.createElement('div'));
  poll.mockReset().mockResolvedValue(10000);
});
afterEach(() => {
  act(() => root.unmount());
  vi.restoreAllMocks();
  vi.useRealTimers();
});

it('pauses while hidden or off-tab and resumes exactly once', async () => {
  const hidden = vi.spyOn(document, 'hidden', 'get').mockReturnValue(true);
  await act(async () => root.render(<Probe />));
  expect(poll).not.toHaveBeenCalled();
  hidden.mockReturnValue(false);
  document.dispatchEvent(new Event('visibilitychange'));
  await vi.advanceTimersByTimeAsync(10000);
  expect(poll).toHaveBeenCalledTimes(2);
  hidden.mockReturnValue(true);
  document.dispatchEvent(new Event('visibilitychange'));
  expect(poll.mock.calls[1][0].aborted).toBe(true);
  await vi.advanceTimersByTimeAsync(120000);
  await act(async () => root.render(<Probe enabled={false} />));
  hidden.mockReturnValue(false);
  document.dispatchEvent(new Event('visibilitychange'));
  await vi.advanceTimersByTimeAsync(120000);
  expect(poll).toHaveBeenCalledTimes(2);
  await act(async () => root.render(<Probe />));
  expect(poll).toHaveBeenCalledTimes(3);
});

it('never overlaps slow polls and backs off failures until recovery', async () => {
  let finish!: (delay: number) => void;
  poll.mockImplementationOnce(() => new Promise(resolve => { finish = resolve; }))
    .mockRejectedValueOnce(new Error()).mockRejectedValueOnce(new Error());
  await act(async () => root.render(<Probe />));
  await vi.advanceTimersByTimeAsync(60000);
  expect(poll).toHaveBeenCalledTimes(1);
  finish(30000);
  for (const [index, delay] of [30000, 5000, 10000, 10000].entries()) {
    await vi.advanceTimersByTimeAsync(delay - 1);
    expect(poll).toHaveBeenCalledTimes(index + 1);
    await vi.advanceTimersByTimeAsync(1);
    expect(poll).toHaveBeenCalledTimes(index + 2);
  }
});

it('distinguishes busy, idle and sustained idle snapshots', () => {
  expect([dashboardDelay(true, 0), dashboardDelay(false, 1), dashboardDelay(false, 5)])
    .toEqual([10000, 30000, 60000]);
});
