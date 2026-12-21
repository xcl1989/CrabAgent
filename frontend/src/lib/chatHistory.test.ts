import { expect, it, vi } from 'vitest';
import { getMessagePage } from '../api/sessions';
import { ChatHistory, mergeRunning } from './chatHistory';
vi.mock('../api/sessions', () => ({ getMessagePage: vi.fn() }));
const get = vi.mocked(getMessagePage);
const page = (start: number, end: number, has_more = false) => ({
  branch: 'b', has_more,
  messages: Array.from({length: end-start+1}, (_,i) => ({id:start+i, sequence:start+i, role:'assistant', content:'', created_at:null})),
});
it('keeps older pages while draining a multi-page gap and shares duplicate requests', async () => {
  const view = new ChatHistory();
  const {signal} = new AbortController();
  get.mockResolvedValueOnce(page(101,200,true)).mockResolvedValueOnce(page(1,100))
    .mockResolvedValueOnce(page(193,292,true)).mockResolvedValueOnce(page(293,310));
  await view.sync('s',signal,'initial');
  await view.older('s', signal);
  await Promise.all([view.sync('s',signal,'x'),view.sync('s',signal,'x')]);
  expect(get.mock.calls.map(c => c[1])).toEqual([{}, {before:'101:101',branch:'b'}, {after:'192:192',branch:'b'}, {after:'292:292',branch:'b'}]);
  expect(view.rows).toEqual(page(1,310).messages);
});
it('ignores cancelled responses', async () => {
  const view = new ChatHistory();
  const controller = new AbortController();
  get.mockResolvedValueOnce(page(1,10));
  const pending = view.sync('s',controller.signal,'x');
  controller.abort();
  await pending;
  expect(view.rows).toEqual([]);
});
it('preserves streaming text without duplicating a saved optimistic turn', () => {
  const user = {role:'user', content:'hello', id:'db-1'};
  const live = {role:'assistant', content:'a', id:'s-1', isStreaming:true};
  expect(mergeRunning([user],[{...user,id:'u-1'},live])).toEqual([user,live]);
});
it('does not commit a stale initial response after a newer refresh', async () => {
  const view = new ChatHistory();
  const {signal} = new AbortController();
  let finish!: (data: ReturnType<typeof page>) => void;
  get.mockImplementationOnce(() => new Promise(resolve => { finish = resolve; }))
    .mockResolvedValueOnce(page(3,102,true));
  const slow = view.sync('s',signal,'initial');
  await view.sync('s',signal,'newer');
  finish(page(1,100));
  expect(await slow).toBe(false);
  expect(view.rows).toEqual(page(3,102).messages);
});
