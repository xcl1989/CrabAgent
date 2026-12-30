import { memo, useCallback } from "react";
import { AlertTriangle, CheckCircle2, Circle, Clock, Loader2, XCircle } from "lucide-react";
import { useStableVisualization } from "./stableVisualization";
import { VisualizationFrame } from "./VisualizationFrame";

export type TimelineStatus = "done" | "active" | "pending" | "warning" | "error";

export interface TimelineItem {
  time?: string;
  title: string;
  description?: string;
  status?: TimelineStatus;
  tag?: string;
}

export interface CrabTimelineSpec {
  version: 1;
  title?: string;
  description?: string;
  items: TimelineItem[];
}

const VALID_STATUS: ReadonlySet<string> = new Set<TimelineStatus>([
  "done",
  "active",
  "pending",
  "warning",
  "error",
]);
const MAX_ITEMS = 100;

function isRecord(v: unknown): v is Record<string, unknown> {
  return !!v && typeof v === "object" && !Array.isArray(v);
}

function optText(v: unknown, field: string, required = false, maxLen = 240): string | undefined {
  if (v == null && !required) return undefined;
  if (typeof v !== "string" || !v.trim() || v.length > maxLen) {
    throw new Error(`${field} 必须是长度不超过 ${maxLen} 的文本`);
  }
  return v.trim();
}

export function parseTimelineSpec(source: string): CrabTimelineSpec {
  let raw: unknown;
  try {
    raw = JSON.parse(source);
  } catch {
    throw new Error("JSON 格式无效");
  }
  if (!isRecord(raw) || raw.version !== 1) throw new Error("仅支持 version: 1 的时间线");
  if (!Array.isArray(raw.items) || raw.items.length === 0 || raw.items.length > MAX_ITEMS) {
    throw new Error(`items 必须包含 1-${MAX_ITEMS} 条记录`);
  }
  const items: TimelineItem[] = raw.items.map((item, idx) => {
    if (!isRecord(item)) throw new Error(`items[${idx}] 无效`);
    const status = item.status == null ? "pending" : String(item.status);
    if (!VALID_STATUS.has(status)) {
      throw new Error(`items[${idx}].status 必须是 done、active、pending、warning 或 error`);
    }
    return {
      time: optText(item.time, `items[${idx}].time`, false, 60),
      title: optText(item.title, `items[${idx}].title`, true, 160)!,
      description: optText(item.description, `items[${idx}].description`, false, 400),
      status: status as TimelineStatus,
      tag: optText(item.tag, `items[${idx}].tag`, false, 40),
    };
  });
  return {
    version: 1,
    title: optText(raw.title, "title", false, 160),
    description: optText(raw.description, "description", false, 300),
    items,
  };
}

function StatusIcon({ status }: { status: TimelineStatus }) {
  switch (status) {
    case "done":
      return <CheckCircle2 size={15} />;
    case "active":
      return <Clock size={15} />;
    case "warning":
      return <AlertTriangle size={15} />;
    case "error":
      return <XCircle size={15} />;
    default:
      return <Circle size={14} />;
  }
}

export const TimelineBlock = memo(function TimelineBlock({
  source,
  isStreaming = false,
}: {
  source: string;
  isStreaming?: boolean;
}) {
  const parse = useCallback(parseTimelineSpec, []);
  const { candidate, stable } = useStableVisualization(source, parse);
  const spec = stable?.value;

  if (!candidate && !isStreaming) {
    return (
      <VisualizationFrame title="时间线" source={source} hideImageExport>
        <div className="visualization-error">
          <AlertTriangle size={17} />
          <span>时间线配置无效，已保留源内容。</span>
        </div>
      </VisualizationFrame>
    );
  }

  if (!spec) {
    return (
      <VisualizationFrame title="时间线" source={source} hideImageExport>
        <div className="visualization-loading">
          <Loader2 size={16} className="animate-spin" />
          正在生成时间线…
        </div>
      </VisualizationFrame>
    );
  }

  return (
    <VisualizationFrame
      title={spec.title || "时间线"}
      subtitle={`${spec.items.length} 个节点`}
      source={source}
    >
      {spec.description && <p className="visualization-description">{spec.description}</p>}
      <ol className="crab-timeline">
        {spec.items.map((item, idx) => {
          const status = item.status || "pending";
          return (
            <li key={`${item.title}-${idx}`} className={`crab-timeline__item crab-timeline__item--${status}`}>
              <div className="crab-timeline__rail" aria-hidden="true">
                <span className="crab-timeline__node">
                  <StatusIcon status={status} />
                </span>
                {idx < spec.items.length - 1 && <span className="crab-timeline__line" />}
              </div>
              <div className="crab-timeline__content">
                <div className="crab-timeline__head">
                  {item.time && <time className="crab-timeline__time">{item.time}</time>}
                  <strong className="crab-timeline__title">{item.title}</strong>
                  {item.tag && <span className="crab-timeline__tag">{item.tag}</span>}
                </div>
                {item.description && <p className="crab-timeline__desc">{item.description}</p>}
              </div>
            </li>
          );
        })}
      </ol>
    </VisualizationFrame>
  );
});
