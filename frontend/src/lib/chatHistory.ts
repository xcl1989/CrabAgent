import type { ChatMessage } from '../types/ChatMessage';
import { getMessagePage, type Message } from '../api/sessions';

const cursor = (m: Message) => `${m.sequence}:${m.id}`;

// A view owns its rows and requests. A branch/session switch discards the entire view.
export class ChatHistory {
  rows: Message[] = [];
  branch = '';
  more = false;
  private pending = new Map<string, Promise<boolean>>();

  async sync(sid: string, signal: AbortSignal, key: string) {
    const running = this.pending.get(key);
    if (running) return running;
    const job = this.catchUp(sid, signal);
    this.pending.set(key, job);
    try { return await job; } finally { this.pending.delete(key); }
  }

  async older(sid: string, signal: AbortSignal) {
    if (!this.more || !this.rows.length) return false;
    const first = this.rows[0];
    const page = await getMessagePage(sid, { branch: this.branch, before: cursor(first) }, signal);
    if (signal.aborted || first.id !== this.rows[0]?.id) return false;
    this.rows = [...page.messages, ...this.rows];
    this.more = page.has_more;
    return true;
  }

  private revision = 0;
  private async catchUp(sid: string, signal: AbortSignal) {
    const revision = ++this.revision;
    // Re-read a small overlap for status changes, then drain every forward page.
    const anchor = this.rows[Math.max(0, this.rows.length - 9)];
    if (anchor) {
      const inclusive = this.rows.length <= 8;
      let after = inclusive ? `${anchor.sequence}:${anchor.id - 1}` : cursor(anchor);
      const tail: Message[] = [];
      for (;;) {
        const page = await getMessagePage(sid, { branch: this.branch, after }, signal);
        if (signal.aborted || revision !== this.revision) return false;
        tail.push(...page.messages);
        if (!page.has_more) break;
        after = cursor(page.messages[page.messages.length - 1]);
      }
      // An older page may have landed in parallel. Keep that prefix intact.
      const at = this.rows.findIndex(m => m.id === anchor.id);
      const start = inclusive ? at : at + 1;
      if (at >= 0 && tail[0]?.id === this.rows[start]?.id) {
        this.rows = [...this.rows.slice(0, start), ...tail];
        return true;
      }
    }
    const page = await getMessagePage(sid, this.branch ? { branch: this.branch } : {}, signal);
    if (signal.aborted || revision !== this.revision) return false;
    this.rows = page.messages;
    this.branch = page.branch;
    this.more = page.has_more;
    return true;
  }
}


// Keep pending live-only events without replaying the persisted part of the turn.
export function mergeRunning(chat: ChatMessage[], prev: ChatMessage[]) {
  const ids = new Set(chat.map(m => m.id));
  let user = chat.length - 1;
  while (user >= 0 && chat[user].role !== 'user') user--;
  const tail = chat.slice(Math.max(0, user));
  const extras = prev.filter(m => {
    if (ids.has(m.id) || m.id.startsWith('db-')) return false;
    if (m.isStreaming) return true;
    return !tail.some(d => d.role === m.role && (
      m.confirm_id ? d.confirm_id === m.confirm_id :
      m.tool_call_id ? d.tool_call_id === m.tool_call_id : d.content === m.content
    ));
  });
  return [...chat, ...extras];
}
