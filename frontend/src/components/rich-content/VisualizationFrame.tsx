import { createContext, useContext, useEffect, useRef, useState, type ReactNode } from "react";
import { createPortal } from "react-dom";
import { Check, Copy, ImageDown, Maximize2, Minimize2, ChevronDown, ChevronUp } from "lucide-react";

const VisualizationExpandedContext = createContext(false);

export function useVisualizationExpanded() {
  return useContext(VisualizationExpandedContext);
}

export function safeExportName(title: string) {
  return title.replace(/[<>:"/\\|?*\u0000-\u001f]/g, "-").trim() || "visualization";
}

export function saveBlob(blob: Blob, filename: string) {
  const url = URL.createObjectURL(blob);
  const link = document.createElement("a");
  link.href = url;
  link.download = filename;
  link.click();
  URL.revokeObjectURL(url);
}

function resolveExportBackground(): string {
  if (typeof window === "undefined" || typeof document === "undefined") return "#ffffff";
  const value = getComputedStyle(document.documentElement).getPropertyValue("--bg-secondary").trim();
  return value || "#ffffff";
}

async function svgPngBlob(svg: SVGSVGElement, background: string) {
  const clone = svg.cloneNode(true) as SVGSVGElement;
  const rect = svg.getBoundingClientRect();
  const width = Math.ceil(rect.width || svg.clientWidth || svg.viewBox?.baseVal?.width || 1200);
  const height = Math.ceil(rect.height || svg.clientHeight || svg.viewBox?.baseVal?.height || 800);
  clone.setAttribute("xmlns", "http://www.w3.org/2000/svg");
  clone.setAttribute("width", String(width));
  clone.setAttribute("height", String(height));
  const image = new Image();
  const url = URL.createObjectURL(
    new Blob([new XMLSerializer().serializeToString(clone)], { type: "image/svg+xml;charset=utf-8" }),
  );
  try {
    await new Promise<void>((resolve, reject) => {
      image.onload = () => resolve();
      image.onerror = () => reject(new Error("图片转换失败"));
      image.src = url;
    });
    const scale = 2;
    const canvas = document.createElement("canvas");
    canvas.width = width * scale;
    canvas.height = height * scale;
    const context = canvas.getContext("2d");
    if (!context) throw new Error("无法创建图片画布");
    context.fillStyle = background;
    context.fillRect(0, 0, canvas.width, canvas.height);
    context.drawImage(image, 0, 0, canvas.width, canvas.height);
    return await new Promise<Blob>((resolve, reject) =>
      canvas.toBlob((blob) => (blob ? resolve(blob) : reject(new Error("图片转换失败"))), "image/png"),
    );
  } finally {
    URL.revokeObjectURL(url);
  }
}

async function pngBlob(container: HTMLElement) {
  const background = resolveExportBackground();
  const mermaidSvg = container.querySelector(".mermaid-diagram svg") as SVGSVGElement | null;
  // Mermaid already outputs a self-contained SVG. Rasterize directly first, and
  // fall back to html-to-image if foreignObject taints the canvas.
  if (mermaidSvg) {
    try {
      return await svgPngBlob(mermaidSvg, background);
    } catch {
      // Fallback to DOM capture below.
    }
  }
  const { toBlob } = await import("html-to-image");
  const blob = await toBlob(container, {
    backgroundColor: background,
    pixelRatio: 2,
    cacheBust: true,
    filter: (node) => !(node instanceof HTMLElement && node.classList.contains("visualization-frame__actions")),
  });
  if (!blob) throw new Error("图片转换失败");
  return blob;
}

export function VisualizationFrame({
  title,
  subtitle,
  source,
  extraActions,
  hideImageExport = false,
  onExpandedChange,
  children,
}: {
  title: string;
  subtitle?: string;
  source: string;
  extraActions?: ReactNode;
  hideImageExport?: boolean;
  onExpandedChange?: (expanded: boolean) => void;
  children: ReactNode;
}) {
  const contentRef = useRef<HTMLDivElement>(null);
  const [showSource, setShowSource] = useState(false);
  const [copied, setCopied] = useState(false);
  const [sourceCopied, setSourceCopied] = useState(false);
  const [expanded, setExpanded] = useState(false);
  const [exportError, setExportError] = useState(false);

  const toggleExpanded = (next?: boolean) => {
    setExpanded((prev) => {
      const value = typeof next === "boolean" ? next : !prev;
      onExpandedChange?.(value);
      return value;
    });
  };

  useEffect(() => {
    if (!expanded) return;
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key === "Escape") {
        event.stopPropagation();
        toggleExpanded(false);
      }
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [expanded]);

  const flashCopied = () => {
    setCopied(true);
    window.setTimeout(() => setCopied(false), 1500);
  };
  const copySource = async () => {
    try {
      await navigator.clipboard?.writeText(source);
      setSourceCopied(true);
      window.setTimeout(() => setSourceCopied(false), 1500);
    } catch {
      // ignore
    }
  };
  const downloadPng = async () => {
    if (!contentRef.current) return;
    try {
      saveBlob(await pngBlob(contentRef.current), `${safeExportName(title)}.png`);
      setExportError(false);
    } catch {
      setExportError(true);
    }
  };
  const copyImage = async () => {
    if (!contentRef.current || !navigator.clipboard?.write || typeof ClipboardItem === "undefined") return;
    try {
      await navigator.clipboard.write([new ClipboardItem({ "image/png": await pngBlob(contentRef.current) })]);
      flashCopied();
      setExportError(false);
    } catch {
      setExportError(true);
    }
  };

  const frame = (
    <VisualizationExpandedContext.Provider value={expanded}>
      <section
        className={`visualization-frame${expanded ? " visualization-frame--expanded" : ""}`}
        aria-label={title}
        role={expanded ? "dialog" : undefined}
        aria-modal={expanded ? true : undefined}
      >
        <header className="visualization-frame__header">
          <span className="visualization-frame__title-group">
            <span className="visualization-frame__title">{title}</span>
            {subtitle && <span className="visualization-frame__subtitle">{subtitle}</span>}
            {exportError && <em className="visualization-frame__export-error">图片导出失败</em>}
          </span>
          <span className="visualization-frame__actions">
            {extraActions}
            {!hideImageExport && (
              <>
                <button type="button" onClick={copyImage} title="复制图片" aria-label="复制图片">
                  {copied ? <Check size={13} /> : <Copy size={13} />}
                </button>
                <button type="button" onClick={downloadPng} title="下载 PNG 图片" aria-label="下载 PNG 图片">
                  <ImageDown size={14} />
                </button>
              </>
            )}
            <button
              type="button"
              onClick={() => toggleExpanded()}
              title={expanded ? "退出大图模式 (Esc)" : "放大查看"}
              aria-label={expanded ? "退出大图模式" : "放大查看"}
            >
              {expanded ? <Minimize2 size={14} /> : <Maximize2 size={14} />}
            </button>
            <button
              type="button"
              onClick={() => setShowSource((value) => !value)}
              title={showSource ? "隐藏源数据" : "查看源数据"}
              aria-label={showSource ? "隐藏源数据" : "查看源数据"}
            >
              {showSource ? <ChevronUp size={14} /> : <ChevronDown size={14} />}
            </button>
          </span>
        </header>
        <div ref={contentRef} className="visualization-frame__content">
          {children}
        </div>
        {showSource && (
          <div className="visualization-frame__source-wrap">
            <div className="visualization-frame__source-bar">
              <span>源数据</span>
              <button type="button" onClick={copySource} title="复制源码" aria-label="复制源码">
                {sourceCopied ? <Check size={12} /> : <Copy size={12} />}
                <span>{sourceCopied ? "已复制" : "复制源码"}</span>
              </button>
            </div>
            <pre className="visualization-frame__source">{source}</pre>
          </div>
        )}
      </section>
    </VisualizationExpandedContext.Provider>
  );

  if (expanded && typeof document !== "undefined") {
    return (
      <>
        <div className="visualization-frame__placeholder" aria-hidden="true">
          已在大图模式中打开：{title}
        </div>
        {createPortal(
          <>
            <div
              className="visualization-frame__backdrop"
              onClick={() => toggleExpanded(false)}
              aria-hidden="true"
            />
            {frame}
          </>,
          document.body,
        )}
      </>
    );
  }

  return frame;
}
