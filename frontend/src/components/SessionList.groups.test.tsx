// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from 'vitest';
import { act } from 'react';
import { createRoot } from 'react-dom/client';
import SessionList from './SessionList';
import type { Session } from '../api/sessions';
vi.mock('../api/sessions',()=>({searchSessions:vi.fn(),listSessions:vi.fn()}));
vi.hoisted(()=>{
  const storage=new Map<string,string>();
  vi.stubGlobal('localStorage',{getItem:(k:string)=>storage.get(k)??null,setItem:(k:string,v:string)=>storage.set(k,v),clear:()=>storage.clear()});
});
vi.mock('react-i18next' , () => ({ useTranslation: () => ({ t: (key: string) => key }) }));
vi.mock('../lib/voiceQuestion', () => ({ voicePreferences: () => ({ group: true }) }));
const row = (id: string, extra: Partial<Session> = {}) => ({ session_id: id, title: id, updated_at: new Date().toISOString(), pinned: false, history_searchable: true, ...extra } as Session);
const noop = () => {};
const props = { activeId: null, onSelect: noop, onNew: noop, onDelete: noop, onToggleHistorySearchable: noop, onUpdateSession: async () => {}, onDuplicateSession: async () => {}, onOpenProviders: noop, onOpenMcpServers: noop, onOpenScheduledTasks: noop, onOpenTasks: noop, onOpenEmail: noop, onOpenSkills: noop };
(globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
afterEach(() => { localStorage.clear(); document.body.innerHTML = ''; });
describe('SessionList groups', () => {
  it('remembers collapse and keeps pinned voice outside voice section', async () => {
    const container = document.createElement('div'); document.body.appendChild(container);
    const root = createRoot(container);
    const sessions = [row('pinned voice', { pinned: true, source: 'voice' }), row('normal'), row('voice', { source: 'voice' })];
    await act(() => root.render(<SessionList {...props} sessions={sessions} />));
    const button = [...container.querySelectorAll('button')].find(b => b.textContent?.includes('session.group.today'))!;
    expect(container.textContent).toContain('pinned voice');
    expect(container.textContent).toContain('session.group.voice · 1');
    await act(() => button.click());
    expect(container.textContent).not.toContain('normal');
    expect(JSON.parse(localStorage.getItem('session-list-collapsed-groups')!)).toContain('today');
    await act(() => root.unmount());
    const root2 = createRoot(container);
    await act(() => root2.render(<SessionList {...props} sessions={sessions} />));
    expect(container.textContent).not.toContain('normal');
    await act(() => root2.unmount());
  });
});
