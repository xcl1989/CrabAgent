/** Remove workspace boilerplate from the label only; retain the source in details. */
export function taskTitle(raw = '') {
  const text = raw.trim().replace(/^(?:请)?(?:在|于|in\s+|under\s+)?\s*`?(?:[A-Za-z]:[\\/]|~?\/)[^\s`]+`?\s+[，,:：]?\s*/i, '')
    .replace(/^(?:实际修改代码[，,]\s*)?(?:实际|请)?(?:负责|实现|优化|完成)\s*(?=.{4})/, '')
    .split(/(?:[。；;\n]|[，,]\s*(?:限|补|不要|保留|不建|兼顾|仅|避免|按需))/)[0].trim();
  return text || raw.trim();
}
export function agentLabel(name = '') {
  return name.replace(/^[\p{Extended_Pictographic}\uFE0F\u200D\s]+/u,'') || name || 'Agent';
}
export function stepLabel(name: string, args: Record<string, unknown>) {
  const summary = args.summary || args._summary || args.toolSummary;
  if (typeof summary === 'string' && summary.trim()) return summary.trim().slice(0,90);
  const file = args.file_path || args.path;
  if (typeof file === 'string') return `${name} · ${file.split(/[\\/]/).pop()}`;
  if (typeof args.command === 'string') {
    const cmd = args.command.split(/\n|<</)[0].replace(/^cd\s+[^;]+;\s*/, '').trim();
    return `${name} · ${cmd.replace(/\/Users\/[^/]+\/[^\s]+\//g, '').slice(0,64)}`;
  }
  return name;
}
