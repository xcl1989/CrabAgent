import { ListSearch } from "./ListSearch";
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { useTranslation } from "react-i18next";
import { Area, AreaChart, Bar, BarChart, Cell, Tooltip, XAxis, YAxis } from "recharts";
import {
  ArrowDownUp,
  ChevronDown,
  ChevronRight,
  Coins,
  Database,
  RefreshCw,
  Sparkles,
  TrendingUp,
  Zap,
} from "lucide-react";
import { MeasuredChartContainer } from "../components/charts/MeasuredChartContainer";
import UsageHeatmap from "../components/UsageHeatmap";
import { cn } from "../lib/cn";
import {
  getOverview,
  getSessionUsageDetail,
  getSessionsUsage,
  getWorkspacesUsage,
  type SessionUsage,
  type SessionUsageDetail,
  type TokenUsageOverview,
  type WorkspaceUsage,
} from "../api/tokenUsage";

const DISTRIBUTION_COLORS = ["var(--brand)", "var(--accent)", "var(--warning)", "var(--accent-2)", "var(--success)"];
const PAGE_SIZE = 15;
type TrendMode = "total" | "input-output" | "cache";
type SessionSort = "total" | "recent" | "cache" | "calls";

function formatTokens(value: number): string {
  if (value >= 1_000_000) return `${(value / 1_000_000).toFixed(1)}M`;
  if (value >= 1_000) return `${(value / 1_000).toFixed(1)}K`;
  return String(value);
}

function formatDate(value: string): string {
  if (!value) return "-";
  return new Intl.DateTimeFormat(undefined, { month: "short", day: "numeric", hour: "2-digit", minute: "2-digit" }).format(new Date(value));
}

export default function UsagePage() {
  const { t } = useTranslation();
  const overviewRef = useRef<HTMLDivElement>(null);
  const distributionRef = useRef<HTMLDivElement>(null);
  const sessionsRef = useRef<HTMLDivElement>(null);
  const yearRef = useRef<HTMLDivElement>(null);
  const sections = [
    ["usage.summaryNav", overviewRef], ["usage.distributionNav", distributionRef],
    ["usage.sessionDetail", sessionsRef], ["usage.heatmapTitle", yearRef],
  ] as const;
  const [days, setDays] = useState(30);
  const [workspace, setWorkspace] = useState("");
  const [overview, setOverview] = useState<TokenUsageOverview | null>(null);
  const [sessions, setSessions] = useState<SessionUsage[]>([]);
  const [sessionsTotal, setSessionsTotal] = useState(0);
  const [workspaces, setWorkspaces] = useState<WorkspaceUsage[]>([]);
  const [loading, setLoading] = useState(true);
  const [loadingMore, setLoadingMore] = useState(false);
  const [loadError, setLoadError] = useState<string | null>(null);
  const [search, setSearch] = useState("");
  const [sort, setSort] = useState<SessionSort>("total");
  const [trendMode, setTrendMode] = useState<TrendMode>("total");
  const [expandedSession, setExpandedSession] = useState<string | null>(null);
  const [sessionDetail, setSessionDetail] = useState<SessionUsageDetail | null>(null);
  const [detailLoading, setDetailLoading] = useState(false);

  const dataVersion = useRef(0);
  const detailVersion = useRef(0);
  const [moreError, setMoreError] = useState(false);
  const [detailError, setDetailError] = useState(false);
  const fetchData = useCallback(async () => {
    const version = ++dataVersion.current;
    ++detailVersion.current;
    setMoreError(false); setDetailError(false); setLoadingMore(false);
    setLoading(true);
    setLoadError(null);
    setExpandedSession(null);
    setSessionDetail(null);
    try {
      const [ov, sess] = await Promise.all([
        getOverview(days, workspace),
        getSessionsUsage(PAGE_SIZE, 0, days, workspace),
      ]);
      if (version !== dataVersion.current) return;
      setOverview(ov);
      setSessions(sess.sessions);
      setSessionsTotal(sess.total);
    } catch (err) {
      if (version !== dataVersion.current) return;
      setLoadError(err instanceof Error ? err.message : t("common.loadFailed", "Failed to load usage data"));
    } finally {
      if (version === dataVersion.current) setLoading(false);
    }
  }, [days, workspace, t]);

  useEffect(() => { void fetchData(); }, [fetchData]);
  useEffect(() => { getWorkspacesUsage().then(setWorkspaces).catch(() => {}); }, []);

  const loadMore = async () => {
    const version = dataVersion.current;
    setMoreError(false);
    setLoadingMore(true);
    try {
      const result = await getSessionsUsage(PAGE_SIZE, sessions.length, days, workspace);
      if (version !== dataVersion.current) return;
      setSessionsTotal(result.total);
      setSessions((current) => [...current, ...result.sessions]);
    } catch {
      if (version === dataVersion.current) setMoreError(true);
    } finally {
      if (version === dataVersion.current) setLoadingMore(false);
    }
  };

  const handleExpand = async (sessionId: string, retry = false) => {
    const version = ++detailVersion.current;
    setDetailError(false);
    setSessionDetail(null);
    if (!retry && expandedSession === sessionId) {
      setExpandedSession(null);
      setDetailLoading(false);
      return;
    }
    setExpandedSession(sessionId);
    setDetailLoading(true);
    try {
      const detail = await getSessionUsageDetail(sessionId);
      if (version === detailVersion.current) setSessionDetail(detail);
    } catch {
      if (version === detailVersion.current) setDetailError(true);
    } finally {
      if (version === detailVersion.current) setDetailLoading(false);
    }
  };

  const visibleSessions = useMemo(() => {
    const query = search.trim().toLowerCase();
    return sessions
      .filter((session) => !query || `${session.title} ${session.session_id}`.toLowerCase().includes(query))
      .sort((a, b) => {
        if (sort === "recent") return new Date(b.last_active).getTime() - new Date(a.last_active).getTime();
        if (sort === "cache") return b.cache_hit_rate - a.cache_hit_rate;
        if (sort === "calls") return b.calls - a.calls;
        return b.total_tokens - a.total_tokens;
      });
  }, [search, sessions, sort]);

  const rangeOptions = [
    { days: 1, label: t("usage.rangeToday") }, { days: 7, label: t("usage.range7d") },
    { days: 30, label: t("usage.range30d") }, { days: 365, label: t("usage.rangeAll") },
  ];
  const wsLabel = (value: string) => value.split("/").filter(Boolean).pop() || value;
  const largestSessionShare = overview && sessions[0] ? sessions[0].total_tokens / overview.total_tokens : 0;
  const cacheStatus = overview && overview.cache_hit_rate >= 0.7 ? t("usage.cacheHealthy") : t("usage.cacheOpportunity");

  return (
    <div className="h-full overflow-y-auto bg-[var(--bg-primary)] text-[var(--text-primary)]">
      <main className="max-w-7xl mx-auto px-3 sm:px-6 py-5 sm:py-6 space-y-5">
        <header className="flex flex-col gap-4 lg:flex-row lg:items-end lg:justify-between">
          <div>
            <div className="flex items-center gap-2 text-[var(--brand)] mb-1"><Coins size={19} /><span className="text-xs font-bold tracking-[0.16em] uppercase">{t("usage.insights")}</span></div>
            <h1 className="text-2xl font-semibold tracking-tight">{t("usage.title")}</h1>
            <p className="text-sm text-[var(--text-secondary)] mt-1">{t("usage.description")}</p>
          </div>
          <div className="flex flex-wrap items-center gap-2">
            <select aria-label={t("usage.allProjects")} value={workspace} onChange={(event) => setWorkspace(event.target.value)} className="min-w-36 max-w-[75%] text-xs font-medium px-3 py-2 rounded-lg border border-[var(--border)] bg-[var(--bg-secondary)] text-[var(--text-secondary)] focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[var(--brand)]">
              <option value="">{t("usage.allProjects")}</option>
              {workspaces.map((item) => <option key={item.workspace} value={item.workspace}>{wsLabel(item.workspace)} ({formatTokens(item.total_tokens)})</option>)}
            </select>
            <button onClick={() => void fetchData()} disabled={loading} title={t("usage.refresh")} className="p-2 rounded-lg border border-[var(--border)] text-[var(--text-secondary)] hover:bg-[var(--bg-tertiary)] disabled:opacity-50"><RefreshCw size={15} className={loading ? "animate-spin" : ""} /></button>
          </div>
        </header>

        <div className="sticky top-0 z-10 flex flex-wrap items-center justify-between gap-2 border-b border-[var(--border-subtle)] bg-[var(--bg-primary)]/92 backdrop-blur-md py-2">
          <div className="flex w-full sm:w-fit gap-0.5 p-1 rounded-xl bg-[var(--bg-secondary)] border border-[var(--border-subtle)]">
          {rangeOptions.map((option) => <button key={option.days} aria-pressed={days === option.days} onClick={() => setDays(option.days)} className={cn("flex-1 sm:flex-none px-3.5 py-1.5 text-xs font-semibold rounded-lg transition-all", days === option.days ? "bg-[var(--bg-elevated)] text-[var(--text-primary)] shadow-[var(--shadow-sm)]" : "text-[var(--text-secondary)] hover:text-[var(--text-primary)]")}>{option.label}</button>)}
          </div>
          {!loading && !loadError && !!overview?.total_calls && <nav aria-label={t("usage.title")} className="flex max-w-full gap-1 overflow-auto">
            {sections.map(([label, target]) => <button key={label} className="shrink-0 rounded-md px-2 py-1.5 text-xs text-[var(--text-secondary)] hover:bg-[var(--brand-bg)] hover:text-[var(--brand)] focus-visible:ring-2 focus-visible:ring-[var(--brand)]"
              onClick={() => {
                target.current?.focus({ preventScroll: true });
                target.current?.scrollIntoView({ behavior: window.matchMedia("(prefers-reduced-motion: reduce)").matches ? "instant" : "smooth" });
              }}>{t(label)}</button>)}
          </nav>}
        </div>

        {loading ? (
          <PageState label={t("common.loading")} />
        ) : loadError ? (
          <div className="flex flex-col items-center justify-center gap-3 py-16 text-sm text-[var(--danger)]">
            <span>{loadError}</span>
            <button
              type="button"
              onClick={() => void fetchData()}
              className="px-3 py-1.5 rounded-lg text-xs font-medium bg-[var(--bg-secondary)] border border-[var(--border)] text-[var(--text-primary)] hover:border-[var(--brand)] transition-colors"
            >
              {t("common.retry", "Retry")}
            </button>
          </div>
        ) : !overview || overview.total_calls === 0 ? <PageState label={t("usage.noData")} /> : <>
          <div ref={overviewRef} tabIndex={-1} className="scroll-mt-28 outline-none">
          <section className="grid grid-cols-2 overflow-hidden rounded-xl border border-[var(--border)] bg-[var(--border)] gap-px lg:grid-cols-4">
            <MetricCard icon={<Coins size={16} />} label={t("usage.periodUsage")} value={formatTokens(overview.total_tokens)} detail={`${formatTokens(overview.prompt_tokens)} ${t("usage.inputAndOutput")} ${formatTokens(overview.completion_tokens)}`} emphasis />
            <MetricCard icon={<Zap size={16} />} label={t("usage.calls")} value={String(overview.total_calls)} detail={`${formatTokens(Math.round(overview.total_tokens / overview.total_calls))} ${t("usage.perCall")}`} />
            <MetricCard icon={<Database size={16} />} label={t("usage.cacheHitRate")} value={`${(overview.cache_hit_rate * 100).toFixed(0)}%`} detail={`${cacheStatus} - ${formatTokens(overview.cached_tokens)} ${t("usage.cached")}`} progress={overview.cache_hit_rate} />
            <MetricCard icon={<TrendingUp size={16} />} label={t("usage.activeSessions")} value={String(overview.sessions_count)} detail={largestSessionShare > 0 ? `${t("usage.topSession")} ${(largestSessionShare * 100).toFixed(0)}%` : undefined} />
          </section>

          </div>

          {overview.trend.length > 0 && <Card title={overview.hourly ? t("usage.hourlyTrend") : t("usage.dailyTrend")} action={<TrendTabs mode={trendMode} onChange={setTrendMode} t={t} />}>
            <MeasuredChartContainer height={260}>{({ width, height }) => <AreaChart width={width} height={height} data={overview.trend} margin={{ top: 12, right: 8, left: 8, bottom: 0 }}>
              <defs><linearGradient id="usage-total" x1="0" y1="0" x2="0" y2="1"><stop offset="0%" stopColor="var(--brand)" stopOpacity={0.42} /><stop offset="100%" stopColor="var(--brand)" stopOpacity={0.02} /></linearGradient></defs>
              <XAxis dataKey={overview.hourly ? "hour" : "date"} tick={{ fontSize: 10, fill: "var(--text-tertiary)" }} tickLine={false} axisLine={false} minTickGap={28} />
              <YAxis tick={{ fontSize: 10, fill: "var(--text-tertiary)" }} tickFormatter={formatTokens} tickLine={false} axisLine={false} width={64} />
              <Tooltip contentStyle={tooltipStyle} formatter={(value: unknown, name: unknown) => [formatTokens(Number(value)), String(name)]} />
              {trendMode === "total" && <Area type="monotone" dataKey="total_tokens" name={t("usage.total")} stroke="var(--brand)" strokeWidth={2.5} fill="url(#usage-total)" />}
              {trendMode === "input-output" && <><Area type="monotone" dataKey="prompt_tokens" name={t("usage.prompt")} stackId="flow" stroke="var(--accent)" fill="var(--accent)" fillOpacity={0.25} /><Area type="monotone" dataKey="completion_tokens" name={t("usage.completion")} stackId="flow" stroke="var(--warning)" fill="var(--warning)" fillOpacity={0.3} /></>}
              {trendMode === "cache" && <><Area type="monotone" dataKey="cached_tokens" name={t("usage.cached")} stackId="cache" stroke="var(--success)" fill="var(--success)" fillOpacity={0.3} /><Area type="monotone" dataKey="non_cached_tokens" name={t("usage.nonCached")} stackId="cache" stroke="var(--warning)" fill="var(--warning)" fillOpacity={0.3} /></>}
            </AreaChart>}</MeasuredChartContainer>
          </Card>}

          <div ref={distributionRef} tabIndex={-1} className="grid items-start scroll-mt-28 gap-4 outline-none lg:grid-cols-2">
            <RankedDistribution title={t("usage.byModel")} data={overview.by_model} nameKey="model" total={overview.total_tokens} callsLabel={t("usage.calls")} />
            <RankedDistribution title={t("usage.byAgent")} data={overview.by_agent} nameKey="agent_name" total={overview.total_tokens} callsLabel={t("usage.calls")} />
          </div>

          <div ref={sessionsRef} tabIndex={-1} className="scroll-mt-28 outline-none">
          <Card title={`${t("usage.sessionDetail")} (${sessionsTotal})`} action={<span className="hidden sm:flex items-center gap-1.5 text-xs text-[var(--text-tertiary)]"><Sparkles size={13} /> {t("usage.sessionHint")}</span>}>
            <div className="flex flex-col sm:flex-row gap-2 mb-4">
              <ListSearch label={t("usage.searchSessions")} value={search} onChange={setSearch} />
              <label className="flex items-center gap-2 text-xs text-[var(--text-secondary)]"><ArrowDownUp size={14} /><select aria-label={t("usage.sessionSort")} value={sort} onChange={(event) => setSort(event.target.value as SessionSort)} className="px-2.5 py-2 rounded-lg border border-[var(--border)] bg-[var(--bg-primary)] text-[var(--text-primary)]"><option value="total">{t("usage.sortUsage")}</option><option value="recent">{t("usage.sortRecent")}</option><option value="cache">{t("usage.sortCache")}</option><option value="calls">{t("usage.sortCalls")}</option></select></label>
            </div>
            <div className="mb-3 flex flex-wrap gap-2 text-xs text-[var(--text-secondary)]">
              <span role="status">{t("usage.matches", { loaded: sessions.length, total: sessionsTotal, matches: visibleSessions.length })}</span>
              {(search || sort !== "total") && <button className="text-[var(--brand)] hover:underline" onClick={() => { setSearch(""); setSort("total"); }}>{t("common.resetView")}</button>}
            </div>
            {detailError && expandedSession && visibleSessions.some(s => s.session_id === expandedSession) && <button className="text-sm text-[var(--danger)] underline" onClick={() => handleExpand(expandedSession, true)}>{t("usage.detailError")}</button>}
            <div className="space-y-2 sm:hidden">{visibleSessions.map((session) => <MobileSessionCard key={session.session_id} session={session} expanded={expandedSession === session.session_id} detail={expandedSession === session.session_id ? sessionDetail : null} detailLoading={expandedSession === session.session_id && detailLoading} onToggle={() => void handleExpand(session.session_id)} t={t} />)}</div>
            <div className="hidden sm:block overflow-x-auto"><table className="w-full min-w-[650px] text-sm"><thead><tr className="border-b border-[var(--border)] text-[var(--text-tertiary)] text-xs"><th className="w-8" /><th className="text-left font-medium py-2 px-2">{t("usage.sessionTitle")}</th><th className="text-right font-medium py-2 px-2">{t("usage.total")}</th><th className="text-right font-medium py-2 px-2">{t("usage.share")}</th><th className="text-right font-medium py-2 px-2">{t("usage.cacheRate")}</th><th className="text-right font-medium py-2 px-2">{t("usage.calls")}</th><th className="text-right font-medium py-2 px-2">{t("usage.lastActive")}</th></tr></thead>
              <tbody>{visibleSessions.map((session) => <SessionRow key={session.session_id} session={session} overviewTotal={overview.total_tokens} expanded={expandedSession === session.session_id} detail={expandedSession === session.session_id ? sessionDetail : null} detailLoading={expandedSession === session.session_id && detailLoading} onToggle={() => void handleExpand(session.session_id)} t={t} />)}</tbody>
            </table></div>
            {visibleSessions.length === 0 && <p className="py-8 text-center text-sm text-[var(--text-tertiary)]">{t("usage.noMatches")}</p>}
            {sessions.length < sessionsTotal && <button onClick={() => void loadMore()} disabled={loadingMore} className="mt-4 w-full py-2 text-sm font-semibold rounded-lg border border-[var(--border)] text-[var(--text-secondary)] hover:bg-[var(--bg-tertiary)] disabled:opacity-50">{loadingMore ? t("common.loading") : moreError ? t("common.retry") : t("usage.loadMore")}</button>}
          </Card>
          </div>
          <div ref={yearRef} tabIndex={-1} className="scroll-mt-28 outline-none"><UsageHeatmap workspace={workspace} /></div>
        </>}
      </main>
    </div>
  );
}

const tooltipStyle = { background: "var(--bg-elevated)", border: "1px solid var(--border-strong)", borderRadius: "10px", fontSize: "12px", color: "var(--text-primary)" };

function PageState({ label }: { label: string }) { return <div className="py-24 text-center text-sm text-[var(--text-tertiary)]">{label}</div>; }
function Card({ title, children, action }: { title: string; children: React.ReactNode; action?: React.ReactNode }) { return <section className="min-w-0 rounded-xl border border-[var(--border)] bg-[var(--bg-secondary)] p-4 sm:p-5"><div className="flex flex-wrap items-center justify-between gap-3 mb-4"><h2 className="text-sm font-semibold">{title}</h2>{action}</div>{children}</section>; }
function MetricCard({ icon, label, value, detail, progress, emphasis = false }: { icon: React.ReactNode; label: string; value: string; detail?: string; progress?: number; emphasis?: boolean }) { return <div className={cn("min-w-0 p-3 sm:p-5 bg-[var(--bg-secondary)]", emphasis && "shadow-[inset_3px_0_var(--brand)]")}><div className="flex items-center gap-1.5 text-xs font-semibold text-[var(--text-secondary)]">{icon}{label}</div><p className={cn("mt-2 text-2xl sm:text-3xl font-semibold tracking-tight tabular-nums", emphasis && "text-[var(--brand)]")}>{value}</p>{detail && <p className="mt-1 text-xs leading-5 text-[var(--text-secondary)]">{detail}</p>}{progress !== undefined && <div className="mt-3 h-1.5 rounded-full bg-[var(--bg-tertiary)] overflow-hidden"><div className="h-full rounded-full bg-[var(--success)]" style={{ width: `${progress * 100}%` }} /></div>}</div>; }
function TrendTabs({ mode, onChange, t }: { mode: TrendMode; onChange: (mode: TrendMode) => void; t: (key: string) => string }) { return <div className="flex gap-1 p-0.5 bg-[var(--bg-tertiary)] rounded-lg">{(["total", "input-output", "cache"] as TrendMode[]).map((item) => <button key={item} aria-pressed={mode === item} onClick={() => onChange(item)} className={cn("px-2 py-1 rounded-md text-[11px] font-medium", mode === item ? "bg-[var(--bg-secondary)] text-[var(--text-primary)]" : "text-[var(--text-tertiary)]")}>{t(`usage.trend${item === "total" ? "Total" : item === "cache" ? "Cache" : "Flow"}`)}</button>)}</div>; }
function RankedDistribution({ title, data, nameKey, total, callsLabel }: {
  title: string; data: Record<string, unknown>[]; nameKey: string; total: number; callsLabel: string;
}) {
  const { t } = useTranslation();
  const [all, setAll] = useState(false);
  const ranked = [...data].sort((a, b) => Number(b.total_tokens) - Number(a.total_tokens));
  return <Card title={title} action={data.length > 5 && (
    <button className="text-xs text-[var(--brand)] hover:underline" aria-expanded={all} onClick={() => setAll(!all)}>
      {all ? t("usage.lessRanks") : t("usage.allRanks", { count: data.length })}
    </button>
  )}>
    {!data.length && <p className="py-6 text-center text-xs text-[var(--text-secondary)]">{t("usage.noData")}</p>}
    {(all ? ranked : ranked.slice(0, 5)).map((item, index) => {
      const value = Number(item.total_tokens);
      const share = total ? value / total : 0;
      const name = String(item[nameKey] || "Unknown");
      return <div key={name} className="flex items-center gap-3 py-2.5 text-xs tabular-nums">
        <span className="font-mono text-[var(--text-tertiary)]">{String(index + 1).padStart(2, "0")}</span>
        <div className="min-w-0 flex-1">
          <div className="mb-1.5 flex items-baseline justify-between gap-2">
            <span title={name} className="truncate font-medium">{name}</span>
            <span className="hidden shrink-0 text-[var(--text-secondary)] sm:inline">{Number(item.calls)} {callsLabel}</span>
            <span className="ml-auto shrink-0 font-semibold">{formatTokens(value)}</span>
            <span className="w-12 text-right text-[var(--text-secondary)]">{(share * 100).toFixed(1)}%</span>
          </div>
          <div className="h-1.5 overflow-hidden rounded-full bg-[var(--bg-tertiary)]">
            <div className="h-full rounded-full" style={{ width: `${share * 100}%`, background: DISTRIBUTION_COLORS[index % DISTRIBUTION_COLORS.length] }} />
          </div>
        </div>
      </div>;
    })}
  </Card>;
}
function SessionRow({ session, overviewTotal, expanded, detail, detailLoading, onToggle, t }: { session: SessionUsage; overviewTotal: number; expanded: boolean; detail: SessionUsageDetail | null; detailLoading: boolean; onToggle: () => void; t: (key: string) => string }) { const share = overviewTotal ? session.total_tokens / overviewTotal : 0; return <><tr data-expanded={expanded} onClick={onToggle} className="data-[expanded=true]:bg-[var(--brand-bg)] tabular-nums cursor-pointer border-b border-[var(--border-subtle)] hover:bg-[var(--bg-tertiary)]/50"><td className="px-2 text-[var(--text-tertiary)]"><button aria-label={session.title || session.session_id} aria-expanded={expanded} className="grid size-7 place-items-center rounded hover:bg-[var(--bg-tertiary)]">{expanded ? <ChevronDown size={15} /> : <ChevronRight size={15} />}</button></td><td className="py-3 px-2 max-w-64"><p className="font-medium truncate">{session.title || session.session_id.slice(0, 12)}</p><p className="text-[11px] text-[var(--text-tertiary)]">{formatTokens(session.prompt_tokens)} {t("usage.inputAndOutput")} {formatTokens(session.completion_tokens)}</p></td><td className="py-3 px-2 text-right font-semibold">{formatTokens(session.total_tokens)}</td><td className="py-3 px-2 text-right text-[var(--text-secondary)]">{(share * 100).toFixed(0)}%</td><td className="py-3 px-2 text-right"><CacheBadge rate={session.cache_hit_rate} /></td><td className="py-3 px-2 text-right text-[var(--text-secondary)]">{session.calls}</td><td className="py-3 px-2 text-right text-xs text-[var(--text-tertiary)]">{formatDate(session.last_active)}</td></tr>{expanded && <tr><td colSpan={7} className="px-5 py-4 bg-[var(--bg-tertiary)]/35">{detailLoading ? <p className="text-center text-sm text-[var(--text-tertiary)]">{t("common.loading")}</p> : detail ? <div className="grid sm:grid-cols-3 gap-3"><DetailMetric label={t("usage.total")} value={formatTokens(detail.total.total_tokens)} /><DetailMetric label={t("usage.calls")} value={String(detail.total.calls)} /><DetailMetric label={t("usage.cacheHitRate")} value={`${(detail.total.cache_hit_rate * 100).toFixed(0)}%`} /><div className="sm:col-span-3 text-xs text-[var(--text-secondary)]">{t("usage.records")}: {detail.records.slice(0, 5).map((record) => `${record.model} ${formatTokens(record.total_tokens)}`).join(" · ")}{detail.records.length > 5 ? " ..." : ""}</div></div> : <p className="text-center text-sm text-[var(--text-tertiary)]">{t("usage.noData")}</p>}</td></tr>}</>; }
export function MobileSessionCard({ session, expanded, detail, detailLoading, onToggle, t }: { session: SessionUsage; expanded: boolean; detail: SessionUsageDetail | null; detailLoading: boolean; onToggle: () => void; t: (key: string) => string }) {
  return <article className="rounded-xl border border-[var(--border)] overflow-hidden">
    <button type="button" onClick={onToggle} aria-expanded={expanded} className="w-full text-left p-3 flex items-start gap-2">
      <span className="min-w-0 flex-1"><span className="block font-medium break-words">{session.title || session.session_id.slice(0, 12)}</span><span className="block mt-1 text-xs text-[var(--text-tertiary)]">{t("usage.lastActive")}: {formatDate(session.last_active)}</span><span className="block mt-2 text-sm font-semibold">{t("usage.total")}: {formatTokens(session.total_tokens)}</span><span className="block mt-1 text-xs text-[var(--text-secondary)]">{formatTokens(session.prompt_tokens)} {t("usage.inputAndOutput")} {formatTokens(session.completion_tokens)} · {t("usage.calls")}: {session.calls} · {t("usage.cacheRate")}: {(session.cache_hit_rate * 100).toFixed(0)}%</span></span>
      {expanded ? <ChevronDown size={16} /> : <ChevronRight size={16} />}
    </button>
    {expanded && <div className="p-3 bg-[var(--bg-tertiary)]/35">{detailLoading ? <p className="text-sm">{t("common.loading")}</p> : detail ? <div className="grid grid-cols-2 gap-2"><DetailMetric label={t("usage.total")} value={formatTokens(detail.total.total_tokens)} /><DetailMetric label={t("usage.calls")} value={String(detail.total.calls)} /><DetailMetric label={t("usage.cacheHitRate")} value={`${(detail.total.cache_hit_rate * 100).toFixed(0)}%`} /><div className="col-span-2 text-xs text-[var(--text-secondary)] break-words">{t("usage.records")}: {detail.records.slice(0, 5).map((record) => `${record.model} ${formatTokens(record.total_tokens)}`).join(" · ")}{detail.records.length > 5 ? " ..." : ""}</div></div> : <p className="text-sm">{t("usage.noData")}</p>}</div>}
  </article>;
}
function DetailMetric({ label, value }: { label: string; value: string }) { return <div className="rounded-lg bg-[var(--bg-secondary)] border border-[var(--border)] px-3 py-2"><p className="text-[11px] text-[var(--text-tertiary)]">{label}</p><p className="font-semibold">{value}</p></div>; }
function CacheBadge({ rate }: { rate: number }) { const color = rate >= 0.7 ? "var(--success)" : rate >= 0.4 ? "var(--warning)" : "var(--danger)"; return <span className="inline-block px-1.5 py-0.5 rounded text-xs font-semibold" style={{ color, background: `color-mix(in srgb, ${color} 14%, transparent)` }}>{(rate * 100).toFixed(0)}%</span>; }
