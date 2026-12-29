import { useCallback, useEffect, useRef, useState } from "react";
import { Loader2, RefreshCw } from "lucide-react";
import { api, ApiError } from "../api/client";
import { DataChat } from "./WorkbenchBlocks";
import { formatNextRefresh, formatRefreshInterval } from "./workbenchUtils";

export type DailyApp = {
  kind: "daily";
  title: string;
  id: string;
  revision: number;
  refreshSeconds: number;
  sources: string[];
};
type Snapshot = {
  dataRevision: number;
  updatedAt: string;
  stale?: boolean;
  content: {
    day: string;
    limit: number;
    counts: { tasks: number; overdue: number; events: number; todos: number };
    tasks: {
      title: string;
      due: string | null;
      overdue: boolean;
      priority: string;
      status: string;
    }[];
    events: {
      title: string;
      start: string;
      end: string | null;
      allDay: boolean;
    }[];
    todos: string[];
  };
};

export function useSnapshot<
  T extends {
    content: unknown;
    updatedAt?: string;
    stale?: boolean;
    cached?: boolean;
  },
>(app: Pick<DailyApp, "id" | "refreshSeconds" | "revision">) {
  const [snapshot, setSnapshot] = useState<T>();
  const [busy, setBusy] = useState(true),
    [failed, setFailed] = useState(false);
  const running = useRef(false);
  const mounted = useRef(true);
  const nextDue = useRef(0);
  useEffect(() => {
    mounted.current = true;
    return () => {
      mounted.current = false;
    };
  }, []);
  const refresh = useCallback(
    async (force = true) => {
      if (running.current) return;
      running.current = true;
      setBusy(true);
      try {
        const next = await api.post<T>(
          `/workbench/${encodeURIComponent(app.id)}/refresh?force=${force ? "true" : "false"}&revision=${app.revision}`,
          {},
        );
        if (!next?.content) throw Error();
        if (!mounted.current) return;
        setSnapshot(next);
        setFailed(!!next.stale);
        const updatedMs = next.updatedAt
          ? Date.parse(next.updatedAt)
          : Date.now();
        nextDue.current =
          (Number.isFinite(updatedMs) ? updatedMs : Date.now()) +
          app.refreshSeconds * 1000;
      } catch (e) {
        if (!mounted.current) return;
        if (e instanceof ApiError && [403, 404, 409].includes(e.status))
          setSnapshot(undefined);
        setFailed(true);
      } finally {
        running.current = false;
        if (mounted.current) setBusy(false);
      }
    },
    [app.id, app.refreshSeconds, app.revision],
  );
  useEffect(() => {
    nextDue.current = 0;
    void refresh(false);
  }, [refresh, app.revision]);
  useEffect(() => {
    let timer: ReturnType<typeof setTimeout> | undefined;
    const schedule = () => {
      if (timer) clearTimeout(timer);
      const due = nextDue.current;
      if (!due) return;
      const delay = Math.max(1000, due - Date.now());
      timer = setTimeout(
        () => {
          if (!document.hidden && Date.now() >= nextDue.current) {
            void refresh(false);
          }
        },
        Math.min(delay, 2_147_483_647),
      );
    };
    schedule();
    const onVisible = () => {
      if (document.hidden) return;
      if (nextDue.current && Date.now() >= nextDue.current) {
        void refresh(false);
      } else {
        schedule();
      }
    };
    document.addEventListener("visibilitychange", onVisible);
    return () => {
      if (timer) clearTimeout(timer);
      document.removeEventListener("visibilitychange", onVisible);
    };
  }, [refresh, snapshot?.updatedAt, app.refreshSeconds]);
  return { snapshot, busy, failed, refresh };
}
export function WorkbenchDaily({
  app,
  deleting,
}: {
  app: DailyApp;
  deleting?: boolean;
}) {
  const { snapshot, busy, failed, refresh } = useSnapshot<Snapshot>(app);
  const d = snapshot?.content;
  function section(title: string, count: number, rows: React.ReactNode[]) {
    return (
      <section className="wb-card wd-list">
        <h2>
          {title}
          <small>{count}</small>
        </h2>
        {rows.length ? (
          <ol>
            {rows.map((row, i) => (
              <li key={i}>{row}</li>
            ))}
          </ol>
        ) : (
          <p>暂无记录</p>
        )}
        {count > rows.length && <small>仅展示前 {rows.length} 条</small>}
      </section>
    );
  }
  const nextLabel = formatNextRefresh(snapshot?.updatedAt, app.refreshSeconds);
  return (
    <section className="wd" aria-busy={busy}>
      <header>
        <div>
          <h2>{app.title}</h2>
          <small>
            {d?.day ? `${d.day} · ` : ""}每{" "}
            {formatRefreshInterval(app.refreshSeconds)}自动更新
            {snapshot &&
              ` · 更新于 ${new Date(snapshot.updatedAt).toLocaleTimeString()}`}
            {nextLabel ? ` · 下次自动刷新 ${nextLabel}` : ""}
          </small>
        </div>
        <div className="wd-actions">
          <button
            className="wb-outline"
            disabled={busy || deleting}
            onClick={() => void refresh(true)}
          >
            <RefreshCw size={15} className={busy ? "wb-spin" : ""} />
            {busy ? "刷新中…" : "刷新数据"}
          </button>
        </div>
      </header>
      {busy && snapshot && <div className="wb-progress-bar" aria-hidden />}
      {failed && (
        <p role="alert" className="wb-error">
          刷新失败，{d ? "正在显示上次成功的快照。" : "请稍后重试。"}
        </p>
      )}
      {!snapshot && busy && (
        <div className="wb-loading-wrap" role="status">
          <div className="wb-loading-banner">
            <Loader2 size={16} className="wb-spin" />
            <span>正在汇总今日日程、任务与待办…</span>
          </div>
          <div className="wd-stats wb-card">
            {[0, 1, 2, 3].map((k) => (
              <div key={k}>
                <div className="wb-skel wb-skel-line short" />
                <div className="wb-skel wb-skel-num" />
              </div>
            ))}
          </div>
          <div className="wb-split">
            <div className="wd-columns">
              <div className="wb-card wb-skel-card">
                <div className="wb-skel wb-skel-line short" />
                <div className="wb-skel wb-skel-block" />
              </div>
              <div className="wb-card wb-skel-card">
                <div className="wb-skel wb-skel-line short" />
                <div className="wb-skel wb-skel-block" />
              </div>
            </div>
            <div className="wb-card wb-skel-card">
              <div className="wb-skel wb-skel-line short" />
              <div className="wb-skel wb-skel-block" />
            </div>
          </div>
        </div>
      )}
      {d && snapshot && (
        <>
          <div className="wd-stats wb-card">
            {(
              [
                ["tasks", "待处理任务"],
                ["overdue", "已逾期"],
                ["events", "今日日程"],
                ["todos", "会话待办"],
              ] as const
            ).map(([key, label]) => (
              <div key={key}>
                <small>{label}</small>
                <strong
                  className={
                    key === "overdue" && d.counts.overdue ? "wd-late" : ""
                  }
                >
                  {d.counts[key]}
                </strong>
              </div>
            ))}
          </div>
          <div className="wb-split">
            <div className="wd-columns">
              <div>
                {section(
                  "今日日程",
                  d.counts.events,
                  d.events.map((e) => (
                    <>
                      <time>
                        {e.allDay
                          ? "全天"
                          : e.start.startsWith(d.day)
                            ? e.start.slice(11)
                            : "跨日"}
                        {!e.allDay &&
                          e.end &&
                          " – " +
                            (e.end.startsWith(d.day) ? e.end.slice(11) : e.end)}
                      </time>
                      {e.title}
                    </>
                  )),
                )}
                {section(
                  "最近待办",
                  d.counts.todos,
                  d.todos.map((t) => (
                    <>
                      <span aria-hidden>○</span>
                      {t}
                    </>
                  )),
                )}
              </div>
              {section(
                "待处理任务",
                d.counts.tasks,
                d.tasks.map((t) => (
                  <div>
                    {t.title}
                    <small className={t.overdue ? "wd-late" : ""}>
                      {t.overdue ? "已逾期 · " : ""}
                      {t.due ?? "未设期限"}
                      {t.priority === "high" ? " · 高优先级" : ""}
                    </small>
                  </div>
                )),
              )}
            </div>
            <DataChat
              key={snapshot.dataRevision}
              app={app}
              selected={0}
              dataRevision={snapshot.dataRevision}
            />
          </div>
        </>
      )}
    </section>
  );
}
