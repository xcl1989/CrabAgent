import { useEffect, useState } from "react";
import { api } from "../api/client";

type Rule = {
  source: string;
  measure: string;
  op: "gt" | "gte" | "lt" | "lte";
  threshold: number;
};
type Config = {
  enabled: boolean;
  summary: boolean;
  push: boolean;
  rules: Rule[];
};
type Event = {
  id: string;
  kind: string;
  text: string;
  todoId?: number | null;
  push?: string;
};
type State = {
  canPush: boolean;
  staleBindings?: boolean;
  config: Config;
  day: string;
  events: Event[];
};
const blank: Config = {
  enabled: false,
  summary: false,
  push: false,
  rules: [],
};

/** Mount inside a live workbench page; all side effects require explicit opt-in. */
export default function WorkbenchAlerts({
  appId,
  bindings,
}: {
  appId: string;
  bindings: import("./WorkbenchLive").Binding[];
}) {
  const options = bindings
    .map((b, i) => ({ ...b, i }))
    .filter((b) => b.kind === "metric");
  const [state, setState] = useState<State | null>(null);
  const [config, setConfig] = useState<Config>(blank);
  const [rawThresholds, setRawThresholds] = useState<string[]>([]);
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const [titles, setTitles] = useState<Record<string, string>>({});
  const path = `/workbench/alerts/${encodeURIComponent(appId)}`;
  useEffect(() => {
    let active = true;
    setState(null);
    setConfig(blank);
    setRawThresholds([]);
    setTitles({});
    setError("");
    api
      .get<State>(path)
      .then((s) => {
        if (active) {
          setState(s);
          setConfig(s.config);
          setRawThresholds(s.config.rules.map((r) => String(r.threshold)));
        }
      })
      .catch((e) => {
        if (active) setError(e instanceof Error ? e.message : "加载失败");
      });
    return () => {
      active = false;
    };
  }, [path]);
  async function save() {
    const parsedRules: Rule[] = [];
    for (let i = 0; i < config.rules.length; i++) {
      const raw = (rawThresholds[i] ?? String(config.rules[i].threshold)).trim();
      const num = Number(raw);
      if (!raw || !Number.isFinite(num)) {
        setError(`请为第 ${i + 1} 条预警规则填写有效数字阈值`);
        return;
      }
      parsedRules.push({ ...config.rules[i], threshold: num });
    }
    setBusy(true);
    setError("");
    try {
      const s = await api.put<State>(path, { ...config, rules: parsedRules });
      setState(s);
      setConfig(s.config);
      setRawThresholds(s.config.rules.map((r) => String(r.threshold)));
    } catch (e) {
      setError(e instanceof Error ? e.message : "保存失败");
    } finally {
      setBusy(false);
    }
  }
  async function confirm(event: Event) {
    const title = (titles[event.id] ?? event.text.slice(0, 500)).trim();
    if (!title || !window.confirm(`确认创建待办：${title}？`)) return;
    setBusy(true);
    setError("");
    try {
      await api.post(`${path}/events/${encodeURIComponent(event.id)}/confirm`, {
        title,
        confirmed: true,
      });
      setState(await api.get<State>(path));
    } catch (e) {
      setError(e instanceof Error ? e.message : "创建失败");
    } finally {
      setBusy(false);
    }
  }
  const patchRule = (i: number, patch: Partial<Rule>) =>
    setConfig((c) => ({
      ...c,
      rules: c.rules.map((r, n) => (n === i ? { ...r, ...patch } : r)),
    }));
  return (
    <section className="wb-card" aria-label="定时摘要与预警">
      <h3>定时摘要与预警</h3>
      <p>
        默认关闭；服务在线时每天处理当日已刷新快照。若希望无人访问时也运行，请同时开启每日后台刷新。更改绑定后请重新保存预警。
      </p>
      {state?.staleBindings && (
        <div className="wb-notice" role="status">
          <span>预警已暂停</span>
          看板组件布局或绑定已变更，请核对下方监测指标后重新点击「保存设置」以恢复每日预警。
        </div>
      )}
      {error && <p role="alert" className="wb-error">{error}</p>}
      {!state ? (
        <p>加载配置中…</p>
      ) : (
        <fieldset disabled={busy}>
          <label>
            <input
              type="checkbox"
              checked={config.enabled}
              onChange={(e) =>
                setConfig({ ...config, enabled: e.target.checked })
              }
            />
            启用每日检查
          </label>{" "}
          <label>
            <input
              type="checkbox"
              checked={config.summary}
              onChange={(e) =>
                setConfig({ ...config, summary: e.target.checked })
              }
            />
            AI 摘要（发送快照到配置的模型）
          </label>{" "}
          {state.canPush && (
            <label>
              <input
                type="checkbox"
                checked={config.push}
                onChange={(e) =>
                  setConfig({ ...config, push: e.target.checked })
                }
              />
              使用服务器推送通道（不含业务数据）
            </label>
          )}
          <p>
            {options.length
              ? "选择指标与触发条件"
              : "请先添加业务指标组件，再设置阈值。"}
          </p>
          {config.rules.map((rule, i) => (
            <div className="wb-tools" key={i}>
              <select
                aria-label={`监测指标 ${i + 1}`}
                value={rule.measure}
                onChange={(e) =>
                  patchRule(i, {
                    source: bindings[Number(e.target.value)].source,
                    measure: e.target.value,
                  })
                }
              >
                {options.map((b) => (
                  <option value={b.i} key={b.i}>
                    {b.i + 1} · {b.caption || b.field || b.source}
                  </option>
                ))}
              </select>
              <select
                aria-label={`比较方式 ${i + 1}`}
                value={rule.op}
                onChange={(e) =>
                  patchRule(i, { op: e.target.value as Rule["op"] })
                }
              >
                <option value="gt">大于</option>
                <option value="gte">大于等于</option>
                <option value="lt">小于</option>
                <option value="lte">小于等于</option>
              </select>
              <input
                aria-label={`阈值 ${i + 1}`}
                type="number"
                step="any"
                value={rawThresholds[i] ?? String(rule.threshold)}
                onChange={(e) => {
                  const val = e.target.value;
                  setRawThresholds((prev) => {
                    const next = config.rules.map(
                      (r, n) => prev[n] ?? String(r.threshold),
                    );
                    next[i] = val;
                    return next;
                  });
                  const parsed = Number(val);
                  if (val.trim() !== "" && Number.isFinite(parsed)) {
                    patchRule(i, { threshold: parsed });
                  }
                }}
              />
              <button
                type="button"
                onClick={() => {
                  setConfig({
                    ...config,
                    rules: config.rules.filter((_, n) => n !== i),
                  });
                  setRawThresholds((prev) => prev.filter((_, n) => n !== i));
                }}
              >
                删除
              </button>
            </div>
          ))}
          <button
            type="button"
            disabled={!options.length || config.rules.length >= 20}
            onClick={() => {
              setConfig({
                ...config,
                rules: [
                  ...config.rules,
                  {
                    source: options[0].source,
                    measure: String(options[0].i),
                    op: "gt",
                    threshold: 0,
                  },
                ],
              });
              setRawThresholds((prev) => [...prev, "0"]);
            }}
          >
            添加阈值
          </button>{" "}
          <button type="button" onClick={() => void save()}>
            保存设置
          </button>
          <h4>最近记录 {state.day && `· ${state.day}`}</h4>
          {!state.events.length && <p>暂无记录</p>}
          {state.events.map((event) => (
            <article key={event.id}>
              <p>
                {event.kind === "summary" ? "AI 摘要" : "指标预警"}：
                {event.text}
              </p>
              {event.push && (
                <small>
                  手机推送：
                  {event.push === "sent" ? "已发送" : "未发送，请检查通道设置"}
                </small>
              )}
              {event.todoId ? (
                <p>已创建待办 #{event.todoId}</p>
              ) : (
                <div className="wb-tools">
                  <input
                    aria-label="待办标题"
                    maxLength={500}
                    value={titles[event.id] ?? event.text.slice(0, 500)}
                    onChange={(e) =>
                      setTitles({ ...titles, [event.id]: e.target.value })
                    }
                  />
                  <button type="button" onClick={() => void confirm(event)}>
                    确认后创建待办
                  </button>
                </div>
              )}
            </article>
          ))}
        </fieldset>
      )}
    </section>
  );
}
