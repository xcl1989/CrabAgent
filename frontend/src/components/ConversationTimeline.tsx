import {
  memo,
  useCallback,
  useEffect,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
  type ComponentProps,
} from "react";
import { useTranslation } from "react-i18next";
import { ArrowDown, ArrowUpToLine, CornerUpLeft, Loader2, Waypoints, X } from "lucide-react";
import {
  getMessagePage,
  getMessageImages,
  getQuestionOutline,
  type QuestionPoint,
  type Message,
} from "../api/sessions";
import { dbMessagesToChat } from "../lib/messageTransforms";
import { ImageLoadQueue } from "../lib/imageLoadQueue";
import { questionLayout, turnGap } from "../lib/questionLayout";
import ChatPanel from "./ChatPanel";
import "./conversationTimeline.css";

type Props = ComponentProps<typeof ChatPanel> & { sessionId: string; branch: string };
type Archive = { rows: Message[]; older: boolean; newer: boolean };
const cursor = (m: Message) => `${m.sequence}:${m.id}`;

// A new session or branch owns its requests, scroll anchor and transient history.
export default memo(function ConversationTimeline(props: Props) {
  if (props.replaying) return <ChatPanel {...props} />;
  return <TimelineView key={JSON.stringify([props.sessionId, props.branch])} {...props} />;
});

function TimelineView(props: Props) {
  const { sessionId: sid, branch, messages, loadingMessages } = props;
  const { t } = useTranslation();
  const host = useRef<HTMLDivElement>(null);
  const [points, setPoints] = useState<QuestionPoint[]>([]);
  const [archive, setArchive] = useState<Archive | null>(null);
  const [current, setCurrent] = useState<number>();
  const [jumpVersion, setJumpVersion] = useState(0);
  const [pending, setPending] = useState(false);
  const [retry, setRetry] = useState<(() => void) | null>(null);
  const request = useRef<AbortController | null>(null);
  const saved = useRef<number | undefined>(undefined);
  const [restore, setRestore] = useState<number>();
  const [paging, setPaging] = useState(false);
  const indexCache = useRef<QuestionPoint[]>([]);
  // Only persisted user turns invalidate the index, not each streaming chunk.
  let lastQuestion = "";
  for (let i = messages.length - 1; i >= 0; i--) {
    if (messages[i].role === "user" && messages[i].id.startsWith("db-")) {
      lastQuestion = messages[i].id;
      break;
    }
  }
  useEffect(() => {
    if (loadingMessages || (!lastQuestion && !props.hasOlder)) return;
    const controller = new AbortController();
    const cached = indexCache.current;
    const since = cached[cached.length - 1]?.sequence;
    getQuestionOutline(sid, branch, controller.signal, since)
      .then((items) => {
        if (controller.signal.aborted) return;
        const merged =
          since === undefined || (items.length && items[0].sequence < since)
            ? items
            : [...cached.filter((p) => p.sequence < since), ...items];
        indexCache.current = merged;
        setPoints(merged);
      })
      .catch(() => {}); // The ordinary paged feed remains usable offline.
    return () => controller.abort();
  }, [sid, branch, loadingMessages, lastQuestion, props.hasOlder, props.sending]);
  useLayoutEffect(() => () => request.current?.abort(), []);

  const raw = archive?.rows;
  const historical = useMemo(() => (raw ? dbMessagesToChat(raw) : []), [raw]);
  const [images, setImages] = useState<Map<number, string[]>>(new Map());
  const imageJobs = useRef<{ queue: ImageLoadQueue; controller: AbortController } | null>(null);
  useLayoutEffect(() => {
    if (!archive) return;
    const jobs = { queue: new ImageLoadQueue(), controller: new AbortController() };
    imageJobs.current = jobs;
    return () => {
      jobs.controller.abort();
      jobs.queue.cancel();
      imageJobs.current = null;
    };
  }, [jumpVersion, !!archive]);
  const visibleImage = useCallback(
    (id: number) => {
      const jobs = imageJobs.current;
      if (!jobs) return;
      jobs.queue.enqueue(id, async () => {
        const res = await getMessageImages(sid, id, jobs.controller.signal);
        if (!jobs.controller.signal.aborted) setImages((old) => new Map(old).set(id, res.images));
      });
    },
    [sid],
  );
  const historyMessages = useMemo(
    () =>
      historical.map((m) =>
        m.lazy_images && m.db_message_id && images.has(m.db_message_id)
          ? { ...m, images: images.get(m.db_message_id), lazy_images: false }
          : m,
      ),
    [historical, images],
  );

  const viewport = () => host.current?.querySelector<HTMLElement>(".chat-scroll");
  const leave = useCallback((latest: boolean) => {
    request.current?.abort();
    request.current = null;
    setPending(false);
    setPaging(false);
    setRetry(null);
    setImages(new Map());
    setRestore(latest ? undefined : saved.current);
    saved.current = undefined;
    setArchive(null);
    if (latest)
      requestAnimationFrame(() => {
        const el = viewport();
        if (el) el.scrollTop = el.scrollHeight;
      });
  }, []);
  // A new local prompt should show the live turn; streaming an existing answer should not.
  const tail = messages[messages.length - 1];
  const localPrompt = tail?.role === "user" && !tail.id.startsWith("db-") ? tail.id : null;
  useEffect(() => {
    if (localPrompt) leave(true);
  }, [localPrompt, leave]);

  const jump = useCallback(
    async (point: QuestionPoint) => {
      request.current?.abort();
      const controller = new AbortController();
      request.current = controller;
      setPending(true);
      setRetry(null);
      setPaging(false);
      try {
        // Exclusive composite cursor immediately before the target includes the
        // question even when multiple rows share its sequence number.
        const page = await getMessagePage(
          sid,
          { branch, after: `${point.sequence}:${point.id - 1}`, limit: "80" },
          controller.signal,
        );
        if (controller.signal.aborted) return;
        if (page.messages[0]?.id !== point.id) throw Error("Question no longer exists");
        saved.current ??= viewport()?.scrollTop ?? 0;
        setImages(new Map());
        setJumpVersion((n) => n + 1);
        setArchive({
          rows: page.messages,
          older: point.id !== points[0]?.id,
          newer: page.has_more,
        });
        setCurrent(point.id);
      } catch {
        if (!controller.signal.aborted) setRetry(() => () => void jump(point));
      } finally {
        if (!controller.signal.aborted) {
          request.current = null;
          setPending(false);
        }
      }
    },
    [sid, branch, points],
  );

  const extend = useCallback(
    async (forward: boolean, beforeCommit?: () => void) => {
      if (!archive || request.current || !(forward ? archive.newer : archive.older)) return;
      const { rows } = archive;
      const controller = new AbortController();
      request.current = controller;
      setPaging(true);
      setRetry(null);
      try {
        const result = await getMessagePage(
          sid,
          { branch, ...(forward ? { after: cursor(rows[rows.length - 1]) } : { before: cursor(rows[0]) }) },
          controller.signal,
        );
        if (controller.signal.aborted) return;
        beforeCommit?.();
        setArchive(
          forward
            ? { ...archive, newer: result.has_more, rows: [...rows, ...result.messages] }
            : { ...archive, older: result.has_more, rows: [...result.messages, ...rows] },
        );
      } catch {
        // Both page boundaries keep a manual retry button.
      } finally {
        if (!controller.signal.aborted) {
          request.current = null;
          setPaging(false);
        }
      }
    },
    [archive, sid, branch],
  );

  // Track visible questions on scroll, never on individual generated tokens.
  useLayoutEffect(() => {
    const el = viewport();
    if (!el || !points.length) return;
    let frame = 0;
    const nodes = el.querySelectorAll<HTMLElement>('[data-question^="db-"]');
    const read = () => {
      frame = 0;
      const bounds = el.getBoundingClientRect();
      let lo = 0,
        hi = nodes.length;
      while (lo < hi) {
        const mid = (lo + hi) >> 1;
        if (nodes[mid].getBoundingClientRect().top <= bounds.top + 60) lo = mid + 1;
        else hi = mid;
      }
      const node = nodes[Math.max(0, lo - 1)];
      if (!archive && el.scrollHeight - el.clientHeight - el.scrollTop < 24)
        setCurrent(points[points.length - 1].id);
      else if (node) setCurrent(Number(node.dataset.question?.slice(3)));
    };
    const schedule = () => {
      if (!frame) frame = requestAnimationFrame(read);
    };
    schedule();
    el.addEventListener("scroll", schedule, { passive: true });
    return () => {
      cancelAnimationFrame(frame);
      el.removeEventListener("scroll", schedule);
    };
  }, [archive, points, archive ? 0 : messages.length, lastQuestion]);
  const earlier = useCallback((before: () => void) => extend(false, before), [extend]);
  const later = useCallback(() => void extend(true), [extend]);
  const endControl = useMemo(
    () =>
      archive?.newer ? (
        <button className="rail-more" disabled={paging} onClick={later}>
          {paging ? t("common.loading") : t("questionRail.more")}
        </button>
      ) : null,
    [archive?.newer, paging, later, t],
  );
  // Grow only the final stem during live output. Never move earlier nodes.
  let liveGap = 0;
  if (props.sending && !archive && lastQuestion === `db-${points[points.length - 1]?.id}`) {
    const live = { visual_outputs: 0, reply_chars: 0, tool_calls: 0, result_chars: 0, iterations: 0 };
    for (let i = messages.length - 1; i >= 0 && messages[i].role !== "user"; i--) {
      const m = messages[i];
      if (m.role === "assistant") {
        live.reply_chars += Math.min(6000, m.content.length);
        live.iterations++;
      }
      if (m.role === "tool_call") live.tool_calls++;
      if (m.role === "tool_result" && m.toolVisual) live.visual_outputs++;
      if (m.role === "tool_result" && !m.content.slice(0, 512).includes("data:image/"))
        live.result_chars += Math.min(4000, m.content.length);
    }
    liveGap = turnGap(live);
  }
  const visible = points.length > 1 || (!!props.hasOlder && points.length > 0);
  return (
    <div className="conversation-view" ref={host} data-rail={visible} data-history={!!archive}>
      {archive ? (
        <ChatPanel
          key={jumpVersion}
          historyView
          sessionId={sid}
          workspace={props.workspace}
          branch={branch}
          messages={historyMessages}
          connected
          onVisibleImage={visibleImage}
          hasOlder={archive.older}
          loadingOlder={paging}
          loadOlder={earlier}
          onReachEnd={later}
          endControl={endControl}
        />
      ) : (
        <ChatPanel key="live" {...props} initialTop={restore} />
      )}
      {visible && <Rail liveGap={liveGap} points={points} current={current} jump={jump} latest={leave} />}
      {(archive || pending || retry) && (
        <div className="rail-actions">
          {pending && <Loader2 aria-label={t("common.loading")} size={14} className="animate-spin" />}
          {retry && <button onClick={retry}>{t("questionRail.retry")}</button>}
          <button onClick={() => leave(false)}>
            <CornerUpLeft size={14} />
            {t("questionRail.back")}
          </button>
          {archive && (
            <button onClick={() => leave(true)}>
              <ArrowDown size={14} />
              {t("questionRail.latest")}
            </button>
          )}
        </div>
      )}
    </div>
  );
}

const Rail = memo(function Rail({
  liveGap,
  points,
  current,
  jump,
  latest,
}: {
  liveGap: number;
  points: QuestionPoint[];
  current?: number;
  jump: (p: QuestionPoint) => void;
  latest: (end: boolean) => void;
}) {
  const { t, i18n } = useTranslation();
  const [open, setOpen] = useState(false);
  const [hover, setHover] = useState<number | null>(null);
  const pointerY = useRef<number | null>(null);
  const [trackHeight, setTrackHeight] = useState(560);
  const layout = useMemo(() => questionLayout(points, open), [points, open]);
  const { centers, edges, at } = layout;
  const height = Math.max(layout.height, centers[centers.length - 1] + liveGap - 6);

  const [offset, setOffset] = useState(0);
  const start = Math.max(0, at(offset) - 2);
  const end = at(offset + trackHeight) + 3;
  const track = useRef<HTMLDivElement>(null);
  const active = useMemo(() => points.findIndex((p) => p.id === current), [points, current]);
  const date = useMemo(
    () => new Intl.DateTimeFormat(i18n.language, { month: "short", day: "numeric" }),
    [i18n.language],
  );
  const time = useMemo(
    () => new Intl.DateTimeFormat(i18n.language, { hour: "2-digit", minute: "2-digit", hour12: false }),
    [i18n.language],
  );
  const selected = hover === null ? null : points[hover];
  const close = () => {
    setOpen(false);
    setHover(null);
  };
  const go = (p: QuestionPoint) => {
    close();
    jump(p);
  };
  useLayoutEffect(() => {
    const el = track.current;
    if (!el || active < 0) return;
    const center = () => {
      if (!el.clientHeight) return;
      setTrackHeight(el.clientHeight);
      el.scrollTop = Math.max(0, centers[active] - el.clientHeight / 2);
      setOffset(el.scrollTop);
    };
    center();
    const observer = new ResizeObserver(center);
    observer.observe(el);
    return () => observer.disconnect();
  }, [active, centers]);
  const previousHeight = useRef(height);
  useLayoutEffect(() => {
    const el = track.current;
    // Keep a growing final stem in view only if the user was following it.
    if (
      el &&
      liveGap &&
      active === points.length - 1 &&
      previousHeight.current - el.clientHeight - el.scrollTop <= 2
    ) {
      el.scrollTop = height;
    }
    previousHeight.current = height;
  }, [height, liveGap, active, points.length]);
  const label = (p: QuestionPoint) => p.preview || t("questionRail.image");
  return (
    <>
      <button
        className="rail-trigger"
        aria-expanded={open}
        aria-label={t("questionRail.title")}
        onClick={() => setOpen(!open)}
      >
        <Waypoints size={17} />
      </button>
      {open && <button aria-label={t("questionRail.close")} className="rail-scrim" onClick={close} />}
      <nav
        className="question-rail"
        data-open={open}
        aria-label={t("questionRail.title")}
        onMouseLeave={() => setHover(null)}
        onKeyDown={(e) => {
          if (e.key === "Escape") close();
        }}
      >
        <div className="rail-heading">
          {t("questionRail.title")} · {points.length}
          <button onClick={close} aria-label={t("questionRail.close")}>
            <X size={16} />
          </button>
        </div>
        <button
          className="rail-edge"
          title={t("questionRail.first")}
          aria-label={t("questionRail.first")}
          onClick={() => go(points[0])}
        >
          <ArrowUpToLine size={15} />
        </button>
        <div className="rail-body">
          <div
            className="rail-track"
            ref={track}
            tabIndex={0}
            onMouseMove={(e) => {
              pointerY.current = e.clientY - e.currentTarget.getBoundingClientRect().top;
            }}
            onMouseLeave={() => {
              pointerY.current = null;
              setHover(null);
            }}
            onScroll={(e) => {
              const y = e.currentTarget.scrollTop;
              setOffset(y);

              setHover(pointerY.current === null ? null : at(y + pointerY.current));
            }}
          >
            <div style={{ height, position: "relative" }}>
              {points.slice(start, end).map((p, i) => {
                const idx = start + i;
                const stamp = p.created_at ? new Date(p.created_at) : null;
                const showDate = stamp && p.created_at?.slice(0, 10) !== points[idx - 1]?.created_at?.slice(0, 10);
                return (
                  <button
                    type="button"
                    key={p.id}
                    className="rail-node"
                    style={{
                      top: edges[idx],
                      height: edges[idx + 1] - edges[idx],
                      paddingTop: centers[idx] - edges[idx] - 8,
                    }}
                    aria-label={`${idx + 1}. ${label(p)}`}
                    aria-current={p.id === current ? "step" : undefined}
                    onMouseMove={() => setHover(idx)}
                    onMouseEnter={() => setHover(idx)}
                    onFocus={() => setHover(idx)}
                    onBlur={() => setHover(null)}
                    onClick={() => go(p)}
                  >
                    {showDate && (
                      <time>
                        {stamp.toDateString() === new Date().toDateString()
                          ? t("questionRail.today")
                          : date.format(stamp)}
                      </time>
                    )}
                    <i />
                    <span>{label(p)}</span>
                  </button>
                );
              })}
            </div>
          </div>
          {selected && hover !== null && (
            <div
              className="rail-tip"
              aria-hidden
              style={{ top: Math.max(24, Math.min(trackHeight - 24, centers[hover] - offset)) }}
            >
              <small>
                {hover + 1} / {points.length}{" "}
                {selected.created_at &&
                  ` · ${date.format(new Date(selected.created_at))} ${time.format(new Date(selected.created_at))}`}
              </small>
              <div>{label(selected)}</div>
              {(selected.tool_calls !== undefined || selected.elapsed !== undefined) && (
                <small>
                  {t("questionRail.calls", { n: selected.tool_calls ?? 0 })}
                  {!!selected.visual_outputs && ` · ${t("questionRail.visual", { n: selected.visual_outputs })}`}
                  {selected.elapsed !== undefined ? ` · ${selected.elapsed}s` : ""}
                </small>
              )}
            </div>
          )}
        </div>
        <button
          className="rail-edge"
          title={t("questionRail.latest")}
          aria-label={t("questionRail.latest")}
          onClick={() => {
            close();
            latest(true);
          }}
        >
          <ArrowDown size={15} />
        </button>
      </nav>
    </>
  );
});
