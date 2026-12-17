export type VoiceQuestion = {
  key: string; question: string; options: string[]; multiple: boolean; recommended?: string;
};
export const defaults = {
  model:'', provider:'', effort:'', agent:'default', showModel:false, hideAfter:18,
  space:'personal', workspace:'', strategy:'smart', minutes:15, group:true, showSpace:true, showSession:true, expand: true, speech: 'options', rate: 1, result: false };
export const preferenceKey = 'voice.question.v1';
export function voicePreferences(): typeof defaults {
  try { return { ...defaults, ...JSON.parse(localStorage.getItem(preferenceKey) || '{}') }; }
  catch { return defaults; }
}

// Only interpret complete commands. Never discard qualifications after a choice.
export function spokenAnswer(q: VoiceQuestion, raw: string): string | undefined {
  const {options, multiple, recommended} = q;
  const original = raw.trim();
  if (!options.length) return original;
  const s = original.replace(/[。！.!，,]+$/, '').replace(/\s/g, '');
  const literal = options.find(x => x === original || x === s);
  if (literal) return literal;
  if (/^(就)?(按|选|用)?(你)?推荐的?(来|办)?$/.test(s)) return recommended;
  if (/^(全部|全选|都要|全部都要)$/.test(s)) return multiple ? options.join(', ') : undefined;
  const exclude = s.match(/^除了?(.+?)[，,]?(?:其他|其余)都要$/);
  const parts = (exclude?.[1] ?? s).split(/以及|和|、|，|,|还有/);
  const indexes: number[] = [];
  for (const part of parts) {
    const exact = options.indexOf(part);
    if (exact >= 0) { indexes.push(exact); continue; }
    if (/^(选)?最后一个$/.test(part)) { indexes.push(options.length - 1); continue; }
    const m = part.match(/^(?:我选|选|选择)?第?(\d+|[一二两三四五六七八九十])(?:个|项)?$/);
    if (!m) return original;
    indexes.push((Number(m[1]) || '零一二三四五六七八九十'.indexOf(m[1].replace('两','二'))) - 1);
  }
  if ((!multiple && (exclude || indexes.length !== 1)) || indexes.some(i => i < 0 || i >= options.length)) return;
  return options.filter((_, i) => indexes.includes(i) !== !!exclude).join(', ') || undefined;
}
