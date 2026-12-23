import { it, expect } from 'vitest';
import { matchesTaskReply } from './taskResultText';

it('links a legacy card cut inside a table, counting emoji as Python does', () => {
  const full = '✅🚀'.repeat(147) + '\n| 命令 |完整结果 |\n' + '正文'.repeat(2500);
  expect(matchesTaskReply(Array.from(full).slice(0, 300).join(''), full)).toBe(true);
});
it('distinguishes independent summaries from duplicate or truncated replies', () => {
  const reply = '报告\n\n详细内容';
  expect(matchesTaskReply('报告\n\n… 摘要已截短，请查看对话原文。', reply)).toBe(true);
  expect(matchesTaskReply(reply, reply)).toBe(true);
  expect(matchesTaskReply('报告', reply)).toBe(false);
  expect(matchesTaskReply('旧'.repeat(300), reply)).toBe(false);
  expect(matchesTaskReply(' ', '')).toBe(false);
});
