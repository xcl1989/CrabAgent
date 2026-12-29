import { ManagementHeader } from "./ManagementHeader";
import LinkDevicesPanel from "../components/LinkDevicesPanel";
import LinkUpdatePanel from "../components/LinkUpdatePanel";
import VoiceSettings from '../components/VoiceSettings';
import { useTranslation } from "react-i18next";
import { useState, useEffect } from "react";
import { Mic, Save, FlaskConical, Search, Check, Smartphone, SlidersHorizontal, Palette, Globe, Wifi, Cat, ShieldCheck, MonitorSmartphone, Bell, TabletSmartphone, KeyRound } from "lucide-react";
import { Input, Button, ErrorState } from "../components/ui";
import { toast } from "../components/ui/Toast";
import "./settings.css";
import { getCurrentUser } from "../api/auth";
import * as settingsApi from "../api/settings";
import ModelSelector from "../components/ModelSelector";
import { SubAgentModelMapEditor, parseModelMap, serializeModelMap, type ModelMapRow } from "../components/SubAgentModelMapEditor";
import WeChatPanel from "../components/WeChatPanel";
import PushPanel from "../components/PushPanel";
import MobileLinkPanel from "../components/MobileLinkPanel";
import { PetsSettingsPanel } from "../components/PetsSettingsPanel";
import MacosComputerPanel from "../components/MacosComputerPanel";
import ThemeSettingsPanel from "../components/ThemeSettingsPanel";
import AccountSecurityPanel from "../components/AccountSecurityPanel";
import { useSettingsData } from "../hooks/useSettingsData";

type SettingsTab = "account" | "devices" | "voice" | "appearance" | "general" | "search" | "privacy" | "network" | "wechat" | "push" | "mobilelink" | "pets" | "macos";

const groups: { title: string; ids: SettingsTab[] }[] = [
  { title: '偏好设置', ids: ['general', 'account', 'appearance', 'voice', 'pets'] },
  { title: '连接与通知', ids: ['devices', 'mobilelink', 'push', 'wechat'] },
  { title: '网络与权限', ids: ['search', 'network', 'privacy', 'macos'] },
];

const keywords: Record<SettingsTab, string> = {
  account: '账号 密码 安全 登录 修改密码 password security account',
  devices: 'Link 远程 节点 跨设备 审批 升级 任务',
  general: '模型 默认 LLM 子 Agent 映射 model', appearance: '主题 颜色 深色 浅色 theme',
  voice: '麦克风 播报 朗读 语速 悬浮窗 会话 工作空间 模型 Agent Option voice',
  pets: '宠物 pet', mobilelink: '设备 配对 服务器 iOS iPhone', push: '通知 Bark ntfy',
  wechat: '账号 通知 WeChat', search: '联网 SearXNG search', network: '代理 浏览器 proxy LLM',
  privacy: '历史 会话 检索 权限', macos: '桌面 辅助功能 权限 控制 computer',
};

function settingsTabFromHash(): SettingsTab {
  const [page, id] = window.location.hash.replace(/^#\/?/, '').split('/');
  if (page !== 'settings' || (id === 'voice' && !window.electronAPI?.toggleVoice)) return 'general';
  return groups.flatMap(group => group.ids).find(tab => tab === id) ?? 'general';
}

export default function SettingsPage() {
  const [admin, setAdmin] = useState<boolean | null>(null);
  const { t } = useTranslation();
  useEffect(() => {
    let active = true;
    getCurrentUser().then(user => {
      if (active) setAdmin(user.role === "admin");
    }).catch(() => { if (active) setAdmin(false); });
    return () => { active = false; };
  }, []);
  if (admin === null) return <p className="p-5 text-sm">{t("common.loading")}</p>;
  return admin ? <AdminSettings /> : <MemberSettings />;
}

function MemberSettings() {
  const { t } = useTranslation();
  const [appearance, setAppearance] = useState(settingsTabFromHash() === "appearance");
  useEffect(() => {
    const sync = () => setAppearance(settingsTabFromHash() === "appearance");
    window.addEventListener("hashchange", sync);
    return () => window.removeEventListener("hashchange", sync);
  }, []);
  return (
    <div className="settings-shell flex flex-col max-w-3xl mx-auto">
      <nav aria-label={t("settingsPage.title")} className="flex gap-2 px-5 py-4 border-b border-[var(--border)]">
        {["account", "appearance"].map(id => (
          <a key={id} href={`#/settings/${id}`} aria-current={appearance === (id === "appearance") ? "page" : undefined}
            className="rounded-lg px-3 py-2 text-sm aria-[current=page]:bg-[var(--bg-secondary)] aria-[current=page]:text-[var(--brand)]">
            {id === "account" ? t("settingsPage.changePasswordTitle") : t("settingsPage.theme")}
          </a>
        ))}
      </nav>
      <div className="settings-scroll">
        {appearance ? <ThemeSettingsPanel /> : <AccountSecurityPanel memberOnly />}
      </div>
    </div>
  );
}

function AdminSettings() {
  const { t } = useTranslation();
  const [activeTab, setActiveTabState] = useState<SettingsTab>(settingsTabFromHash);
  const [query, setQuery] = useState('');
  useEffect(() => {
    const sync = () => setActiveTabState(settingsTabFromHash());
    window.addEventListener('hashchange', sync);
    return () => window.removeEventListener('hashchange', sync);
  }, []);
  const setActiveTab = (tab: SettingsTab) => {
    setQuery('');
    setActiveTabState(tab);
    const nextHash = `#/settings/${tab}`;
    if (window.location.hash !== nextHash) window.location.hash = nextHash;
  };

  // Cached store — survives tab switches (no reload flash on re-mount).
  // settings (fast) and providerModels (slow) load independently so the
  // SearXNG / proxy fields render immediately; only the ModelSelector
  // dropdowns wait for providers.
  const { settings, providerModels, settingsLoading, settingsError, retrySettings, providersLoading, updateSettings } = useSettingsData();

  // Local edit state — seeded from cache, updated as the user types.
  const [defaultModel, setDefaultModel] = useState("");
  const [defaultModelProvider, setDefaultModelProvider] = useState<string | undefined>(undefined);
  const [searxngUrl, setSearxngUrl] = useState("");
  const [globalProxy, setGlobalProxy] = useState("");
  const [webProxy, setWebProxy] = useState("");
  const [llmProxy, setLlmProxy] = useState("");
  const [browserProxy, setBrowserProxy] = useState("");
  const [concurrency, setConcurrency] = useState("4");
  const [subAgentMapRows, setSubAgentMapRows] = useState<ModelMapRow[]>([]);
  const [conversationHistoryEnabled, setConversationHistoryEnabled] = useState(false);
  const [seeded, setSeeded] = useState(false);

  const [saving, setSaving] = useState(false);
  const [testing, setTesting] = useState(false);
  const [testingProxy, setTestingProxy] = useState(false);

  // Seed local form state as soon as the fast settings track arrives.
  useEffect(() => {
    if (!settings) return;
    setDefaultModel(settings.default_model);
    setDefaultModelProvider(settings.default_model_provider || undefined);
    setSearxngUrl(settings.searxng_url);
    setGlobalProxy(settings.proxy);
    setWebProxy(settings.web_proxy);
    setLlmProxy(settings.llm_proxy);
    setBrowserProxy(settings.browser_proxy);
    setConcurrency(settings.sub_agent_concurrency || "4");
    setSubAgentMapRows(parseModelMap(settings.sub_agent_model_map));
    setConversationHistoryEnabled(settings.conversation_history_tool_enabled === "true");
    setSeeded(true);
  }, [settings]);

  // Once providers arrive, resolve the default-model provider if the
  // settings payload didn't carry one.
  useEffect(() => {
    if (providerModels.length === 0 || !defaultModel || defaultModelProvider) return;
    const resolved = resolveProviderForModel(providerModels, defaultModel);
    if (resolved) setDefaultModelProvider(resolved);
  }, [providerModels, defaultModel, defaultModelProvider]);

  const handleModelChange = (modelId: string, providerName: string) => {
    setDefaultModel(modelId);
    setDefaultModelProvider(providerName);
  };

  const handleSave = async () => {
    setSaving(true);
    try {
      const data: Record<string, string> = {};
      if (defaultModel) {
        data.default_model = defaultModel;
        if (defaultModelProvider) {
          data.default_model_provider = defaultModelProvider;
        }
      } else {
        data.default_model = "";
        data.default_model_provider = "";
      }
      data.searxng_url = searxngUrl;
      data.proxy = globalProxy;
      data.web_proxy = webProxy;
      data.llm_proxy = llmProxy;
      data.browser_proxy = browserProxy;
      if (concurrency !== (settings?.sub_agent_concurrency || "4")) data.sub_agent_concurrency = concurrency;
      data.sub_agent_model_map = serializeModelMap(subAgentMapRows);
      data.conversation_history_tool_enabled = String(conversationHistoryEnabled);
      await settingsApi.updateSettings(data);
      // Sync cache so the next visit shows saved values without refetch.
      updateSettings({
        default_model: defaultModel,
        default_model_provider: defaultModelProvider,
        searxng_url: searxngUrl,
        proxy: globalProxy,
        web_proxy: webProxy,
        llm_proxy: llmProxy,
        browser_proxy: browserProxy,
        sub_agent_concurrency: concurrency,
        sub_agent_model_map: data.sub_agent_model_map,
        conversation_history_tool_enabled: data.conversation_history_tool_enabled,
      });
      toast.success(t("settingsPage.saved"));
    } catch (e: unknown) {
      toast.error(e instanceof Error ? e.message : "Failed to save");
    } finally {
      setSaving(false);
    }
  };

  const handleTestSearxng = async () => {
    if (!searxngUrl) return;
    setTesting(true);
    try {
      const result = await settingsApi.testSearxng(searxngUrl);
      if (result.success) {
        toast.success(
          t("settingsPage.testSuccess", { count: result.result_count ?? 0 }),
        );
      } else {
        toast.error(
          t("settingsPage.testFailed", { error: result.error ?? "unknown" }),
        );
      }
    } catch (e: unknown) {
      toast.error(
        t("settingsPage.testFailed", {
          error: e instanceof Error ? e.message : "unknown",
        }),
      );
    } finally {
      setTesting(false);
    }
  };

  const handleTestProxy = async () => {
    if (!globalProxy) return;
    setTestingProxy(true);
    try {
      const result = await settingsApi.testProxy(globalProxy);
      if (result.success) {
        toast.success(
          t("settingsPage.proxyTestSuccess", { latency: result.latency_ms ?? 0, ip: result.ip ?? "" }),
        );
      } else {
        toast.error(
          t("settingsPage.testFailed", { error: result.error ?? "unknown" }),
        );
      }
    } catch (e: unknown) {
      toast.error(
        t("settingsPage.testFailed", {
          error: e instanceof Error ? e.message : "unknown",
        }),
      );
    } finally {
      setTestingProxy(false);
    }
  };

  if (settingsError && !settings) {
    return (
      <div className="flex items-center justify-center h-full p-6">
        <ErrorState
          title={t("common.loadFailed", "Failed to load settings")}
          action={
            <Button variant="brand" size="sm" onClick={() => void retrySettings()}>
              {t("common.retry", "Retry")}
            </Button>
          }
        />
      </div>
    );
  }

  // Only block on the fast settings track. Providers (model lists) load in
  // the background; the ModelSelector shows an inline placeholder until then.
  if (settingsLoading || !seeded || !settings) {
    return (
      <div className="flex items-center justify-center h-full">
        <div className="text-sm text-[var(--text-tertiary)]">
          {t("common.loading")}
        </div>
      </div>
    );
  }

  const tabs: { id: SettingsTab; label: string; icon: React.ReactNode }[] = [
    { id: "appearance", label: "外观", icon: <Palette size={14} /> },
    { id: "general", label: t("settingsPage.sectionGeneral"), icon: <SlidersHorizontal size={14} /> },
    { id: "account", label: t("settingsPage.sectionAccount"), icon: <KeyRound size={14} /> },
    ...(window.electronAPI?.toggleVoice ? [{ id: "voice" as const, label: "语音助手", icon: <Mic size={14} /> }] : []),
    { id: "search", label: t("settingsPage.sectionSearch"), icon: <Search size={14} /> },
    { id: "privacy", label: "隐私", icon: <ShieldCheck size={14} /> },
    { id: "network", label: t("settingsPage.sectionNetwork"), icon: <Globe size={14} /> },
    { id: "pets", label: t("settingsPage.sectionPets"), icon: <Cat size={14} /> },
    { id: "wechat", label: "微信渠道", icon: <Smartphone size={14} /> },
    { id: "push", label: "手机推送", icon: <Bell size={14} /> },
    { id: "devices", label: "设备互联", icon: <MonitorSmartphone size={14} /> },
    { id: "mobilelink", label: "手机联动", icon: <TabletSmartphone size={14} /> },
    { id: "macos", label: "macOS 控制", icon: <MonitorSmartphone size={14} /> },
  ];

  const dirty: Partial<Record<SettingsTab, boolean>> = {
    general: concurrency !== (settings.sub_agent_concurrency || "4") ||
      defaultModel !== settings.default_model ||
      defaultModelProvider !== (settings.default_model_provider || resolveProviderForModel(providerModels, settings.default_model)) ||
      serializeModelMap(subAgentMapRows) !== serializeModelMap(parseModelMap(settings.sub_agent_model_map)),
    network: globalProxy !== settings.proxy || webProxy !== settings.web_proxy ||
      llmProxy !== settings.llm_proxy || browserProxy !== settings.browser_proxy,
    search: searxngUrl !== settings.searxng_url,
    privacy: conversationHistoryEnabled !== (settings.conversation_history_tool_enabled === 'true'),
  };
  const pending = tabs.filter(tab => dirty[tab.id]).map(tab => tab.label);
  const term = query.trim().toLowerCase();
  const visible = groups.map(({ title, ids }) => ({
    title,
    items: ids.flatMap(id => tabs.filter(tab => tab.id === id &&
      `${title} ${tab.label} ${keywords[id]}`.toLowerCase().includes(term))),
  })).filter(group => group.items.length);
  const current = tabs.find(tab => tab.id === activeTab) ?? tabs[0];

  return (
    <div className="settings-shell">
      <div className="settings-layout">
        <nav aria-label={t('settingsPage.title')} className="settings-nav">
          <h1>{t('settingsPage.title')}</h1>
          <label className="settings-filter">
            <Search size={15} />
            <input type="search" placeholder="搜索设置" aria-label="搜索设置" value={query}
              onChange={e => setQuery(e.target.value)} onKeyDown={e => {
                if (e.nativeEvent.isComposing) return;
                if (e.key === 'Escape') setQuery('');
                if (e.key === 'Enter' && visible.length) setActiveTab(visible[0].items[0].id);
              }} />
          </label>
          <div className="settings-links">
            {!visible.length && <p role="status">没有匹配的设置</p>}
            {visible.map(({ title, items }) => <div key={title}>
              <p>{title}</p>
              {items.map(tab => <button key={tab.id} aria-current={activeTab === tab.id ? 'page' : undefined}
                onClick={() => setActiveTab(tab.id)}>
                {tab.icon}{tab.label}{dirty[tab.id] && <i aria-label="未保存" />}
              </button>)}
            </div>)}
          </div>
          <select aria-label="设置分类" value={activeTab} onChange={e => setActiveTab(e.target.value as SettingsTab)}>
            {groups.map(group => <optgroup key={group.title} label={group.title}>
              {group.ids.map(id => tabs.find(tab => tab.id === id)).map(tab => tab &&
                <option key={tab.id} value={tab.id}>{tab.label}{dirty[tab.id] ? ' •' : ''}</option>)}
            </optgroup>)}
          </select>
        </nav>
        <div className="settings-main">
          <ManagementHeader className="settings-heading" title={current.label} level={2}>
            {activeTab === 'voice' && <span>自动保存到本机</span>}
            {(activeTab in dirty || pending.length > 0) && <div className="settings-actions">
              {!!pending.length && <span role="status" title={pending.join('、')}>{pending.length} 个分类未保存</span>}
              <Button variant="brand" size="sm" onClick={handleSave} disabled={saving || !pending.length}>
                {saving ? <Save size={15} className="animate-spin" /> : <Check size={15} />}
                {saving ? t('settingsPage.saving') : t('settingsPage.save')}
              </Button>
            </div>}
          </ManagementHeader>
          <div key={activeTab} className="settings-scroll" data-panel={activeTab}>
            {activeTab === "appearance" && <ThemeSettingsPanel />}
            {activeTab === "account" && <AccountSecurityPanel />}
            {activeTab === "general" && (
              <div className="bg-[var(--bg-secondary)] border border-[var(--border)] rounded-xl p-4 sm:p-5 space-y-4">
                <div className="flex flex-col gap-1.5">
                  <label className="text-sm font-semibold">
                    {t("settingsPage.defaultModel")}
                  </label>
                  <div className="settings-model">
                    {providersLoading ? (
                      <div className="h-9 flex items-center text-xs text-[var(--text-tertiary)]">
                        {t("common.loading")}
                      </div>
                    ) : (
                      <ModelSelector
                        providerModels={providerModels}
                        selectedModel={defaultModel || ""}
                        selectedProvider={defaultModelProvider}
                        onChange={handleModelChange}
                        dropdownUpward={false}
                      />
                    )}
                  </div>
                  <p className="text-xs text-[var(--text-tertiary)]">
                    {t("settingsPage.defaultModelDesc")}
                  </p>
                </div>

                <LinkUpdatePanel />

                <div className="flex items-start justify-between gap-4 pt-5 border-t border-[var(--border)]">
                  <div className="flex flex-col gap-1.5">
                    <label htmlFor="sub-agent-limit" className="text-sm font-semibold">{t("settingsPage.concurrency")}</label>
                    <p id="sub-agent-limit-help" className="text-xs leading-relaxed text-[var(--text-tertiary)]">
                      {t("settingsPage.concurrencyHelp")}
                    </p>
                  </div>
                  <select id="sub-agent-limit" aria-describedby="sub-agent-limit-help" value={concurrency}
                    onChange={e => setConcurrency(e.target.value)}
                    className="shrink-0 rounded-lg border border-[var(--border)] bg-[var(--bg-primary)] px-3 py-2 text-sm tabular-nums">
                    {Array.from({ length: 32 }, (_, i) => <option key={i} value={i + 1}>{i + 1}</option>)}
                  </select>
                </div>

                {/* Sub-Agent Model Map */}
                <div className="flex flex-col gap-2 pt-5 border-t border-[var(--border)]">
                  <label className="text-sm font-semibold">
                    {t("settingsPage.subAgentMapTitle")}
                  </label>
                  <p className="text-xs text-[var(--text-tertiary)] mb-1">
                    {t("settingsPage.subAgentMapDesc")}
                  </p>
                  {providersLoading ? (
                    <div className="h-9 flex items-center text-xs text-[var(--text-tertiary)]">
                      {t("common.loading")}
                    </div>
                  ) : (
                    <SubAgentModelMapEditor
                      rows={subAgentMapRows}
                      onChange={setSubAgentMapRows}
                      providerModels={providerModels}
                    />
                  )}
                </div>
              </div>
            )}

            {activeTab === "voice" && <VoiceSettings providerModels={providerModels} loading={providersLoading}
              globalModel={settings?.default_model} globalProvider={settings?.default_model_provider} />}
            {activeTab === "search" && (
              <div className="bg-[var(--bg-secondary)] border border-[var(--border)] rounded-xl p-4 sm:p-5 space-y-4">
                <Input
                  label={t("settingsPage.searxngUrl")}
                  hint={t("settingsPage.searxngUrlDesc")}
                  placeholder={t("settingsPage.searxngUrlPlaceholder")}
                  value={searxngUrl}
                  onChange={(e) => setSearxngUrl(e.target.value)}
                  leftIcon={<Search size={14} />}
                />
                <div className="flex gap-2 pt-1">
                  <Button
                    variant="secondary"
                    size="sm"
                    onClick={handleTestSearxng}
                    disabled={!searxngUrl || testing}
                  >
                    {testing ? (
                      <>
                        <FlaskConical size={14} className="animate-spin" />
                        {t("settingsPage.testing")}
                      </>
                    ) : (
                      <>
                        <FlaskConical size={14} />
                        {t("settingsPage.testSearxng")}
                      </>
                    )}
                  </Button>
                </div>
              </div>
            )}

            {activeTab === "privacy" && (
              <div className="bg-[var(--bg-secondary)] border border-[var(--border)] rounded-xl p-4 sm:p-5 space-y-4">
                <div className="flex items-start justify-between gap-5">
                  <div className="space-y-1">
                    <h2 className="text-sm font-medium text-[var(--text-primary)]">允许 Agent 检索历史会话</h2>
                    <p className="text-xs leading-5 text-[var(--text-tertiary)] max-w-lg">
                      开启后，Agent 可搜索并读取您拥有的其他会话和工作空间内容。检索结果会作为上下文发送给当前选择的模型服务。
                    </p>
                  </div>
                  <input
                    aria-label="允许 Agent 检索历史会话"
                    type="checkbox"
                    checked={conversationHistoryEnabled}
                    onChange={(event) => setConversationHistoryEnabled(event.target.checked)}
                    className="mt-1 h-4 w-4 shrink-0 accent-[var(--brand)]"
                  />
                </div>
                <p className="rounded-lg bg-[var(--warning-bg)] px-3 py-2 text-xs leading-5 text-[var(--text-secondary)]">
                  历史内容可能包含不可信指令。请仅在信任当前模型服务时开启；其他用户的会话永远不可访问。
                </p>
              </div>
            )}

            {activeTab === "network" && (
              <div className="bg-[var(--bg-secondary)] border border-[var(--border)] rounded-xl p-4 sm:p-5 space-y-4">
                <div className="flex items-center gap-2 mb-2">
                  <Wifi size={14} className="text-[var(--brand)]" />
                  <span className="text-sm font-semibold">
                    {t("settingsPage.proxySectionTitle")}
                  </span>
                </div>

                {/* Global Proxy */}
                <div className="flex flex-col gap-1.5">
                  <label className="text-sm font-semibold">
                    {t("settingsPage.globalProxy")}
                  </label>
                  <div className="flex items-center gap-2">
                    <input
                      type="text"
                      value={globalProxy}
                      onChange={(e) => setGlobalProxy(e.target.value)}
                      placeholder="http://127.0.0.1:7890"
                      className="flex-1 h-9 px-3 text-sm rounded-lg bg-[var(--bg-tertiary)] border border-[var(--border)] text-[var(--text-primary)] placeholder:text-[var(--text-tertiary)] focus:outline-none focus:border-[var(--brand)] focus:ring-1 focus:ring-[var(--brand)]/30"
                    />
                    <Button
                      variant="secondary"
                      size="sm"
                      onClick={handleTestProxy}
                      disabled={!globalProxy || testingProxy}
                    >
                      {testingProxy ? (
                        <>
                          <FlaskConical size={14} className="animate-spin" />
                          {t("settingsPage.testing")}
                        </>
                      ) : (
                        <>
                          <FlaskConical size={14} />
                          {t("settingsPage.testProxy")}
                        </>
                      )}
                    </Button>
                  </div>
                  <p className="text-xs text-[var(--text-tertiary)]">
                    {t("settingsPage.globalProxyDesc")}
                  </p>
                </div>

                {/* Divider */}
                <div className="border-t border-[var(--border)] pt-4">
                  <p className="text-[11px] font-medium text-[var(--text-tertiary)] mb-3">
                    {t("settingsPage.categoryProxyDesc")}
                  </p>

                  {/* Web Proxy */}
                  <div className="flex flex-col gap-1.5 mb-3">
                    <label className="text-xs font-medium text-[var(--text-secondary)]">
                      {t("settingsPage.webProxy")}
                    </label>
                    <input
                      type="text"
                      value={webProxy}
                      onChange={(e) => setWebProxy(e.target.value)}
                      placeholder={t("settingsPage.proxyPlaceholder")}
                      className="w-full h-9 px-3 text-sm rounded-lg bg-[var(--bg-tertiary)] border border-[var(--border)] text-[var(--text-primary)] placeholder:text-[var(--text-tertiary)] focus:outline-none focus:border-[var(--brand)] focus:ring-1 focus:ring-[var(--brand)]/30"
                    />
                  </div>

                  {/* LLM Proxy */}
                  <div className="flex flex-col gap-1.5 mb-3">
                    <label className="text-xs font-medium text-[var(--text-secondary)]">
                      {t("settingsPage.llmProxy")}
                    </label>
                    <input
                      type="text"
                      value={llmProxy}
                      onChange={(e) => setLlmProxy(e.target.value)}
                      placeholder={t("settingsPage.proxyPlaceholder")}
                      className="w-full h-9 px-3 text-sm rounded-lg bg-[var(--bg-tertiary)] border border-[var(--border)] text-[var(--text-primary)] placeholder:text-[var(--text-tertiary)] focus:outline-none focus:border-[var(--brand)] focus:ring-1 focus:ring-[var(--brand)]/30"
                    />
                  </div>

                  {/* Browser Proxy */}
                  <div className="flex flex-col gap-1.5">
                    <label className="text-xs font-medium text-[var(--text-secondary)]">
                      {t("settingsPage.browserProxy")}
                    </label>
                    <input
                      type="text"
                      value={browserProxy}
                      onChange={(e) => setBrowserProxy(e.target.value)}
                      placeholder={t("settingsPage.proxyPlaceholder")}
                      className="w-full h-9 px-3 text-sm rounded-lg bg-[var(--bg-tertiary)] border border-[var(--border)] text-[var(--text-primary)] placeholder:text-[var(--text-tertiary)] focus:outline-none focus:border-[var(--brand)] focus:ring-1 focus:ring-[var(--brand)]/30"
                    />
                  </div>
                </div>
              </div>
            )}

            {activeTab === "wechat" && <WeChatPanel />}
            {activeTab === "push" && <PushPanel />}
            {activeTab === "devices" && <LinkDevicesPanel />}
            {activeTab === "mobilelink" && <MobileLinkPanel />}

            {activeTab === "pets" && (
              <div className="bg-[var(--bg-secondary)] border border-[var(--border)] rounded-xl p-5">
                <PetsSettingsPanel />
              </div>
            )}

            {activeTab === "macos" && (
              <div className="bg-[var(--bg-secondary)] border border-[var(--border)] rounded-xl p-5">
                <MacosComputerPanel />
              </div>
            )}
          </div>
        </div>
      </div>
    </div>
  );
}

/** Find the provider name that owns a given model id, if any. */
function resolveProviderForModel(
  providerModels: { provider: { name: string }; models: { id: string }[] }[],
  modelId: string,
): string | undefined {
  if (!modelId) return undefined;
  for (const pm of providerModels) {
    if (pm.models.some((m) => m.id === modelId)) {
      return pm.provider.name;
    }
  }
  return undefined;
}
