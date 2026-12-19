import VoiceModels from './VoiceModels';
import { useVoiceAssistant } from './VoiceAssistant';
import { getAcpModelCatalogue, listAgentProfiles, type AcpModelCatalogue, type AgentProfile } from '../api/agents';
import type { ProviderModels } from '../hooks/useModelSelector';
import { reasoningOptions } from '../lib/reasoningEffort';
import AcpModelPicker from './AcpModelPicker';
import ModelSelector from './ModelSelector';
import { listWorkspaces, type WorkspaceInfo } from '../api/sessions';
import { useState, useEffect } from 'react';
import { voicePreferences, preferenceKey } from '../lib/voiceQuestion';

type Props = { providerModels: ProviderModels[]; loading: boolean; globalModel?: string; globalProvider?: string };

export default function VoiceSettings({providerModels, loading, globalModel, globalProvider}: Props) {
  const assistant = useVoiceAssistant();
  const [agents, setAgents] = useState<AgentProfile[]>([]);
  const [prefs, set] = useState(voicePreferences);
  const [spaces, setSpaces] = useState<WorkspaceInfo[]>([]);
  const [acpCatalogue, setAcpCatalogue] = useState<AcpModelCatalogue | null>(null);
  const [acpPickerOpen, setAcpPickerOpen] = useState(false);
  useEffect(() => {
    if (!window.electronAPI?.toggleVoice) return;
    void listAgentProfiles()
      .then(rows =>
        setAgents(
          rows.filter(
            a =>
              a.enabled &&
              ((!a.runtime || a.runtime === 'llm') || a.availability === 'ready') &&
              !['default', '__default__'].includes(a.name),
          ),
        ),
      )
      .catch(() => {});
    void listWorkspaces().then(setSpaces).catch(() => {});
  }, []);

  const selectedAgent = agents.find(a => a.name === prefs.agent);
  const isAcpAgent = selectedAgent?.runtime === 'acp';
  const acpAgentName = isAcpAgent ? selectedAgent?.name : undefined;

  useEffect(() => {
    if (!acpAgentName) {
      setAcpCatalogue(null);
      setAcpPickerOpen(false);
      return;
    }
    let cancelled = false;
    setAcpCatalogue(null);
    void getAcpModelCatalogue(acpAgentName)
      .then(cat => { if (!cancelled) setAcpCatalogue(cat); })
      .catch(() => {
        if (!cancelled) {
          setAcpCatalogue({
            available: false,
            models: [],
            thinking_levels: [],
            default_model: '',
            default_thinking_level: '',
            usage: null,
          });
        }
      });
    return () => { cancelled = true; };
  }, [acpAgentName]);

  if (!window.electronAPI?.toggleVoice) return null;
  function change(patch: Partial<typeof prefs>) {
    const next = {...prefs, ...patch};
    localStorage.setItem(preferenceKey, JSON.stringify(next));
    set(next);
    window.dispatchEvent(new Event('voice-settings-changed'));
  }
  function handleAgentChange(nextAgent: string) {
    const nextIsAcp = agents.find(a => a.name === nextAgent)?.runtime === 'acp';
    if (nextIsAcp !== isAcpAgent) {
      change({agent: nextAgent, model: '', provider: '', effort: ''});
    } else {
      change({agent: nextAgent});
    }
  }
  const available = providerModels.filter(p => p.provider.enabled && p.provider.type !== 'gemini-subscription');
  const model = isAcpAgent ? prefs.model : (prefs.model || globalModel || '');
  const provider = isAcpAgent
    ? ''
    : (prefs.model ? prefs.provider : globalProvider || available.find(p => p.provider.is_default)?.provider.name);
  const group = available.find(p => p.provider.name === provider);
  const valid = isAcpAgent
    ? (!prefs.model || Boolean(acpCatalogue?.models.some(m => m.id === prefs.model)))
    : Boolean(group?.models.some(m => m.id === model));
  const levels = isAcpAgent
    ? (acpCatalogue?.available ? acpCatalogue.thinking_levels : [])
    : (valid ? reasoningOptions(available, available.map(p => p.provider), provider || null, model)
        .filter(level => group?.provider.type !== 'zhipu' || level === 'high') : []);
  const section = 'voice-section rounded-xl border border-[var(--border)] bg-[var(--bg-secondary)] text-sm';
  const hint = 'text-xs text-[var(--text-tertiary)]';
  return <div className="voice-options space-y-4">
    <p className="text-sm text-[var(--text-secondary)]">按住 <kbd>右 Option</kbd> 说话，松开提交。</p>
    {assistant && <fieldset className={section}>
      <h3>全局快捷键</h3>
      <label className="voice-row">启用语音助手<input type="checkbox" checked={assistant.voice.state !== 'off'} onChange={()=>assistant.voice.toggle()}/></label>
      <label className="voice-row">启动 CrabAgent 时自动开启<input type="checkbox" checked={assistant.auto} onChange={e=>assistant.setAuto(e.target.checked)}/></label>
      <p className={hint}>仅在按住右 Option 时录音。关闭语音助手不会修改下次启动的偏好。</p>
    </fieldset>}
    <VoiceModels section={section} />
    <fieldset className={section}>
      <h3>模型与 Agent</h3>
      <div className="flex items-center justify-between gap-2"><span>新语音会话的默认模型</span>
        {prefs.model && <button type="button" className="text-xs text-[var(--brand)]" onClick={()=>change({model:'',provider:'',effort:''})}>{isAcpAgent ? '恢复 Agent 默认' : '恢复系统默认'}</button>}
      </div>
      {isAcpAgent ? (
        <AcpModelPicker
          catalogue={acpCatalogue}
          value={prefs.model}
          onChange={nextModel => change({model: nextModel, provider: '', effort: ''})}
          label=""
          open={acpPickerOpen}
          onOpenChange={setAcpPickerOpen}
        />
      ) : (
        <ModelSelector className="settings-model" providerModels={available} disabled={loading} selectedModel={model} selectedProvider={provider}
          dropdownUpward={false} onChange={(model,provider)=>change({model,provider,effort:''})}/>
      )}
      <p className={hint}>
        {isAcpAgent
          ? `${prefs.model ? '独立配置' : '使用 Agent 默认'} · ${selectedAgent?.display_name || selectedAgent?.name} / ${prefs.model || acpCatalogue?.default_model || '默认模型'}`
          : `${prefs.model ? '独立配置' : '使用系统全局默认'} · ${provider || '默认供应商'} / ${model || '服务端默认模型'}`}
      </p>
      {!isAcpAgent && !loading && model && !valid && <p className="text-xs text-amber-500">当前列表中未找到该模型，请检查供应商或重新选择。</p>}
      {isAcpAgent && acpCatalogue?.available && prefs.model && !valid && <p className="text-xs text-amber-500">当前外部 Agent 列表中未找到该模型，请重新选择。</p>}
      <label className="voice-row">推理强度<select disabled={!levels.length && !prefs.effort} value={prefs.effort} onChange={e=>change({effort:e.target.value})}>
        <option value="">模型默认</option>
        {prefs.effort && !levels.includes(prefs.effort) && <option disabled value={prefs.effort}>{prefs.effort}（不可用）</option>}
        {levels.map(level=><option key={level} value={level}>{level}</option>)}
      </select></label>
      <label className="voice-row">默认 Agent<select value={prefs.agent} onChange={e=>handleAgentChange(e.target.value)}>
        <option value="default">默认助手</option>
        {prefs.agent !== 'default' && !agents.some(a=>a.name===prefs.agent) && <option disabled value={prefs.agent}>{prefs.agent}（不可用）</option>}
        {agents.map(a=><option key={a.name} value={a.name}>{a.display_name || a.name}</option>)}
      </select></label>
      <p className={hint}>仅影响新会话。延续时保留原配置；模型或 Agent 不可用时提示，不自动切换。</p>
    </fieldset>
    <fieldset className={section}>
    <h3>会话与工作空间</h3>
    <label className="voice-row">其他应用中的会话<select value={prefs.strategy} onChange={e=>change({strategy:e.target.value})}>
      <option value="smart">按应用智能延续</option><option value="new">每次新建</option>
      <option value="recent">继续最近的语音会话</option><option value="current">使用主窗口会话</option>
    </select></label>
    {prefs.strategy === 'smart' && <label className="voice-row">任务结束后延续<select value={prefs.minutes} onChange={e=>change({minutes:Number(e.target.value)})}>
      {[5,15,30,60,120].map(n=><option key={n} value={n}>{n} 分钟</option>)}
    </select></label>}
    <label className="voice-row">新任务工作空间<select value={prefs.space} onChange={e=>change({space:e.target.value})}>
      <option value="personal">个人助手</option><option value="follow">跟随主窗口</option><option value="fixed">指定工作空间</option>
    </select></label>
    {prefs.space === 'fixed' && <select aria-label="指定工作空间" className="w-full bg-transparent" value={prefs.workspace} onChange={e=>change({workspace:e.target.value})}>
      <option value="">请选择已使用的工作空间</option>{spaces.map(s=><option key={s.workspace} value={s.workspace}>{s.workspace}</option>)}
    </select>}
    <p className="text-xs text-[var(--text-tertiary)]">{prefs.space === 'personal' && '默认目录：~/Documents/CrabAgent/个人助手。'}延续时保留原工作空间。可说“新任务”“接着刚才的”或“接着当前对话”。</p>
    <label className="voice-row">语音会话独立分组<input type="checkbox" checked={prefs.group} onChange={e=>change({group:e.target.checked})}/></label>
    </fieldset>
    <fieldset className={section}>
    <h3>语音交互</h3>
    <label className="voice-row">提问时自动展开悬浮窗<input type="checkbox" checked={prefs.expand} onChange={e=>change({expand:e.target.checked})}/></label>
    <label className="voice-row">系统语音播报<select value={prefs.speech} onChange={e=>change({speech:e.target.value})}>
      <option value="off">关闭</option><option value="question">只读问题</option><option value="options">问题和选项</option>
    </select></label>
    <label className="voice-row">播报速度 · {prefs.rate}×<input type="range" min="0.6" max="1.6" step="0.1" value={prefs.rate} onChange={e=>change({rate:Number(e.target.value)})}/></label>
    <label className="voice-row">完成时朗读回复开头（最多 120 字）<input type="checkbox" checked={prefs.result} onChange={e=>change({result:e.target.checked})}/></label>
    </fieldset>
    <fieldset className={section}>
    <h3>悬浮窗</h3>
    <label className="voice-row">悬浮窗显示会话<input type="checkbox" checked={prefs.showSession} onChange={e=>change({showSession:e.target.checked})}/></label>
    <label className="voice-row">悬浮窗显示工作空间<input type="checkbox" checked={prefs.showSpace} onChange={e=>change({showSpace:e.target.checked})}/></label>
    <label className="voice-row">显示当前模型<input type="checkbox" checked={prefs.showModel} onChange={e=>change({showModel:e.target.checked})}/></label>
    <label className="voice-row">任务结束后自动隐藏<select value={prefs.hideAfter} onChange={e=>change({hideAfter:Number(e.target.value)})}>
      {[5,10,18,30,60,0].map(n=><option key={n} value={n}>{n ? `${n} 秒` : '不自动隐藏'}</option>)}
    </select></label>
    </fieldset>
  </div>;
}
