import { memo, useEffect, useId, useMemo, useRef, useState } from "react";
import { AlertTriangle, Check, Copy, FileCode2, Loader2, RotateCcw, ZoomIn, ZoomOut } from "lucide-react";
import { useOptionalTheme, type Theme } from "../../lib/theme";
import { getThemeColors } from "../../lib/theme-colors";
import { safeExportName, saveBlob, useVisualizationExpanded, VisualizationFrame } from "./VisualizationFrame";

type MermaidModule = typeof import("mermaid");

let mermaidPromise: Promise<MermaidModule> | null = null;
let initializedThemeKey: string | null = null;

function mermaidThemeConfig(theme: Theme, customColors?: Record<string, string>) {
  const c = getThemeColors(theme);
  const brand = customColors?.brand || c.brand;
  const textPrimary = customColors?.["text-primary"] || c.textPrimary;
  const textSecondary = customColors?.["text-secondary"] || c.textSecondary;
  const bgSecondary = customColors?.["bg-secondary"] || c.bgSecondary;
  const bgTertiary = customColors?.["bg-tertiary"] || c.bgTertiary;
  const bgElevated = customColors?.["bg-elevated"] || c.bgElevated;
  const border = customColors?.["border-strong"] || c.borderStrong;
  const isDark = theme === "dark";

  return {
    key: `${theme}:${brand}:${textPrimary}:${bgSecondary}`,
    config: {
      startOnLoad: false,
      securityLevel: "strict" as const,
      theme: "base" as const,
      themeVariables: {
        darkMode: isDark,
        background: bgSecondary,
        primaryColor: isDark ? "#1d3835" : "#d9f3ef",
        primaryTextColor: textPrimary,
        primaryBorderColor: brand,
        lineColor: textSecondary,
        textColor: textPrimary,
        mainBkg: isDark ? "#1d3835" : "#d9f3ef",
        nodeBorder: brand,
        secondaryColor: isDark ? bgElevated : "#f4efe6",
        secondaryTextColor: textPrimary,
        secondaryBorderColor: border,
        tertiaryColor: isDark ? bgTertiary : "#f8fafc",
        tertiaryTextColor: textPrimary,
        tertiaryBorderColor: border,
        clusterBkg: isDark ? bgTertiary : "#f5f4f0",
        clusterBorder: border,
        edgeLabelBackground: bgSecondary,
        actorBkg: isDark ? "#1d3835" : "#d9f3ef",
        actorBorder: brand,
        actorTextColor: textPrimary,
        actorLineColor: textSecondary,
        signalColor: textPrimary,
        signalTextColor: textPrimary,
        labelBoxBkgColor: bgElevated,
        labelBoxBorderColor: border,
        labelTextColor: textPrimary,
        noteBkgColor: isDark ? "#2d2820" : "#fff7ed",
        noteTextColor: textPrimary,
        noteBorderColor: isDark ? "#7c6538" : "#e5c38b",
        fontFamily: "-apple-system, BlinkMacSystemFont, 'PingFang SC', 'Segoe UI', Roboto, sans-serif",
        fontSize: "13px",
      },
    },
  };
}

async function getMermaid(theme: Theme, customColors?: Record<string, string>) {
  if (!mermaidPromise) {
    mermaidPromise = import("mermaid").catch((error) => {
      mermaidPromise = null;
      throw error;
    });
  }
  const module = await mermaidPromise;
  const mermaid = module.default;
  const { key, config } = mermaidThemeConfig(theme, customColors);
  if (initializedThemeKey !== key) {
    mermaid.initialize(config);
    initializedThemeKey = key;
  }
  return mermaid;
}

const DIAGRAM_LABELS: Array<[RegExp, string]> = [
  [/^(?:flowchart|graph)\b/i, "流程图"],
  [/^sequenceDiagram\b/i, "时序图"],
  [/^stateDiagram(?:-v2)?\b/i, "状态图"],
  [/^erDiagram\b/i, "ER 关系图"],
  [/^classDiagram\b/i, "类图"],
  [/^gantt\b/i, "甘特图"],
  [/^mindmap\b/i, "思维导图"],
  [/^pie\b/i, "饼图"],
  [/^gitGraph\b/i, "Git 分支图"],
  [/^journey\b/i, "用户旅程图"],
  [/^quadrantChart\b/i, "象限图"],
  [/^timeline\b/i, "时间线"],
  [/^xychart(?:-beta)?\b/i, "数据图"],
  [/^(?:architecture|C4Context|C4Container|C4Component|C4Dynamic|block-beta|kanban|sankey-beta)\b/i, "架构图"],
];

export function detectMermaidTitle(source: string): string {
  const frontmatter = source.match(/^---\s*\n([\s\S]*?)\n---/);
  if (frontmatter) {
    const titleLine = frontmatter[1].match(/^\s*title\s*:\s*(.+)$/m);
    if (titleLine) {
      const cleaned = titleLine[1].trim().replace(/^["']|["']$/g, "");
      if (cleaned) return cleaned;
    }
  }
  const body = frontmatter ? source.slice(frontmatter[0].length) : source;
  const lines = body
    .split(/\r?\n/)
    .map((line) => line.trim())
    .filter((line) => line && !line.startsWith("%%"));
  const first = lines[0] || "";
  for (const [pattern, label] of DIAGRAM_LABELS) {
    if (pattern.test(first)) return label;
  }
  return "流程图";
}

function clampScale(value: number) {
  return Math.min(3, Math.max(0.35, Number(value.toFixed(2))));
}

function MermaidViewport({
  svg,
  scale,
  offset,
  onScaleChange,
  onOffsetChange,
}: {
  svg: string;
  scale: number;
  offset: { x: number; y: number };
  onScaleChange: (next: number) => void;
  onOffsetChange: (next: { x: number; y: number }) => void;
}) {
  const expanded = useVisualizationExpanded();
  const [dragging, setDragging] = useState(false);
  const dragStartRef = useRef<{ x: number; y: number; ox: number; oy: number } | null>(null);
  const canDrag = expanded || scale !== 1;

  const handleWheel = (e: React.WheelEvent<HTMLDivElement>) => {
    if (!expanded && !e.ctrlKey && !e.metaKey) return;
    e.preventDefault();
    const factor = e.deltaY < 0 ? 1.12 : 0.89;
    onScaleChange(clampScale(scale * factor));
  };

  const handlePointerDown = (e: React.PointerEvent<HTMLDivElement>) => {
    if (!canDrag || e.button !== 0) return;
    e.currentTarget.setPointerCapture?.(e.pointerId);
    setDragging(true);
    dragStartRef.current = { x: e.clientX, y: e.clientY, ox: offset.x, oy: offset.y };
  };

  const handlePointerMove = (e: React.PointerEvent<HTMLDivElement>) => {
    if (!dragStartRef.current) return;
    const dx = e.clientX - dragStartRef.current.x;
    const dy = e.clientY - dragStartRef.current.y;
    onOffsetChange({ x: dragStartRef.current.ox + dx, y: dragStartRef.current.oy + dy });
  };

  const handlePointerUp = (e: React.PointerEvent<HTMLDivElement>) => {
    if (!dragStartRef.current) return;
    dragStartRef.current = null;
    setDragging(false);
    e.currentTarget.releasePointerCapture?.(e.pointerId);
  };

  const transformed = scale !== 1 || offset.x !== 0 || offset.y !== 0;

  return (
    <div
      className={`mermaid-viewport${canDrag ? " mermaid-viewport--pannable" : ""}${dragging ? " mermaid-viewport--dragging" : ""}`}
      onWheel={handleWheel}
      onPointerDown={handlePointerDown}
      onPointerMove={handlePointerMove}
      onPointerUp={handlePointerUp}
      onPointerCancel={handlePointerUp}
    >
      <div
        className="mermaid-diagram"
        style={
          transformed
            ? {
                transform: `translate(${offset.x}px, ${offset.y}px) scale(${scale})`,
                transformOrigin: "center center",
              }
            : undefined
        }
        dangerouslySetInnerHTML={{ __html: svg }}
      />
    </div>
  );
}

export const MermaidDiagram = memo(function MermaidDiagram({
  source,
  isStreaming = false,
}: {
  source: string;
  isStreaming?: boolean;
}) {
  const id = useId().replace(/:/g, "-");
  const themeCtx = useOptionalTheme();
  const theme: Theme = themeCtx?.theme ?? "light";
  const customColors = themeCtx?.colors as Record<string, string> | undefined;
  const themeKey = `${theme}:${customColors?.brand ?? ""}:${customColors?.["bg-secondary"] ?? ""}`;

  const [state, setState] = useState<{ svg?: string; error?: string; errorDetail?: string }>({});
  const [scale, setScale] = useState(1);
  const [offset, setOffset] = useState({ x: 0, y: 0 });
  const [copiedErrSource, setCopiedErrSource] = useState(false);

  const title = useMemo(() => detectMermaidTitle(source), [source]);

  const resetView = () => {
    setScale(1);
    setOffset({ x: 0, y: 0 });
  };

  useEffect(() => {
    resetView();
  }, [source]);

  useEffect(() => {
    let active = true;
    if (isStreaming) {
      // Warm up the Mermaid bundle while the fenced block is still streaming so
      // it can render immediately once the closing fence arrives.
      void getMermaid(theme, customColors).catch(() => {});
      return () => {
        active = false;
      };
    }

    setState({});
    const renderSeq = `${id}-${theme}`;
    getMermaid(theme, customColors)
      // Parse first: Mermaid can otherwise return an error SVG as a successful render.
      .then(async (mermaid) => {
        await mermaid.parse(source);
        return mermaid.render(`mermaid-${renderSeq}`, source);
      })
      .then(({ svg }) => {
        if (/Syntax error in text/i.test(svg)) throw new Error("Mermaid syntax error");
        if (active) setState({ svg });
      })
      .catch((err: unknown) => {
        if (!active) return;
        const detail = err instanceof Error ? err.message : String(err || "");
        setState({ error: "无法解析 Mermaid 图，请检查语法。", errorDetail: detail });
      });
    return () => {
      active = false;
    };
  }, [id, isStreaming, source, themeKey]);

  const downloadSvg = () => {
    if (!state.svg) return;
    saveBlob(new Blob([state.svg], { type: "image/svg+xml;charset=utf-8" }), `${safeExportName(title)}.svg`);
  };

  const copyErrorSource = async () => {
    try {
      await navigator.clipboard?.writeText(source);
      setCopiedErrSource(true);
      window.setTimeout(() => setCopiedErrSource(false), 1500);
    } catch {
      // ignore
    }
  };

  const extraActions = state.svg ? (
    <>
      <button
        type="button"
        onClick={() => setScale((s) => clampScale(s / 1.2))}
        title="缩小"
        aria-label="缩小"
      >
        <ZoomOut size={13} />
      </button>
      <button
        type="button"
        className="visualization-frame__zoom-label"
        onClick={resetView}
        title="重置缩放与位置"
        aria-label="重置缩放与位置"
      >
        {Math.round(scale * 100)}%
      </button>
      <button
        type="button"
        onClick={() => setScale((s) => clampScale(s * 1.2))}
        title="放大"
        aria-label="放大"
      >
        <ZoomIn size={13} />
      </button>
      {(scale !== 1 || offset.x !== 0 || offset.y !== 0) && (
        <button type="button" onClick={resetView} title="重置视图" aria-label="重置视图">
          <RotateCcw size={12} />
        </button>
      )}
      <button type="button" onClick={downloadSvg} title="下载 SVG 矢量图" aria-label="下载 SVG 矢量图">
        <FileCode2 size={13} />
      </button>
    </>
  ) : undefined;

  return (
    <VisualizationFrame
      title={title}
      source={source}
      extraActions={extraActions}
      onExpandedChange={resetView}
    >
      {state.svg ? (
        <MermaidViewport
          svg={state.svg}
          scale={scale}
          offset={offset}
          onScaleChange={setScale}
          onOffsetChange={setOffset}
        />
      ) : state.error ? (
        <div className="visualization-error visualization-error--detailed">
          <div className="visualization-error__row">
            <AlertTriangle size={17} />
            <span>{state.error}</span>
            <button type="button" className="visualization-error__copy" onClick={copyErrorSource}>
              {copiedErrSource ? <Check size={12} /> : <Copy size={12} />}
              <span>{copiedErrSource ? "已复制源码" : "复制源码"}</span>
            </button>
          </div>
          {state.errorDetail && (
            <details className="visualization-error__details">
              <summary>查看错误详情</summary>
              <pre>{state.errorDetail}</pre>
            </details>
          )}
        </div>
      ) : (
        <div className="visualization-loading">
          <Loader2 size={16} className="animate-spin" />
          {isStreaming ? "等待图表内容完成…" : "正在生成图表…"}
        </div>
      )}
    </VisualizationFrame>
  );
});
