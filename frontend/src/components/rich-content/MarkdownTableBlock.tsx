import { useEffect, useRef, useState, type ReactNode } from "react";
import { createPortal } from "react-dom";
import { Check, ChevronDown, ChevronUp, ClipboardCopy, Download, Maximize2, Minimize2 } from "lucide-react";
import { buildCsv, buildTsv } from "./csvExport";
import { saveBlob } from "./VisualizationFrame";

const COLLAPSE_ROW_THRESHOLD = 14;
const COLLAPSE_VISIBLE_ROWS = 12;

function extractDomTable(table: HTMLTableElement): { headers: string[]; rows: string[][] } {
  const headers: string[] = [];
  const headRow = table.tHead?.rows[0];
  if (headRow) {
    for (const cell of Array.from(headRow.cells)) {
      headers.push((cell.textContent || "").trim());
    }
  }
  const rows: string[][] = [];
  const bodies = table.tBodies.length ? Array.from(table.tBodies) : [];
  for (const body of bodies) {
    for (const tr of Array.from(body.rows)) {
      rows.push(Array.from(tr.cells).map((cell) => (cell.textContent || "").trim()));
    }
  }
  if (!headers.length && rows.length) {
    headers.push(...rows.shift()!);
  }
  return { headers, rows };
}

export function MarkdownTableBlock({ children, ...props }: { children?: ReactNode; [key: string]: any }) {
  const tableRef = useRef<HTMLTableElement>(null);
  const [rowCount, setRowCount] = useState(0);
  const [colCount, setColCount] = useState(0);
  const [expandedRows, setExpandedRows] = useState(false);
  const [fullscreen, setFullscreen] = useState(false);
  const [copied, setCopied] = useState(false);

  useEffect(() => {
    const table = tableRef.current;
    if (!table) return;
    const bodyRows = Array.from(table.tBodies).reduce((sum, b) => sum + b.rows.length, 0);
    const cols = table.tHead?.rows[0]?.cells.length || table.rows[0]?.cells.length || 0;
    setRowCount(bodyRows);
    setColCount(cols);
  }, [children]);

  useEffect(() => {
    if (!fullscreen) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") {
        e.stopPropagation();
        setFullscreen(false);
      }
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [fullscreen]);

  const shouldCollapse = !fullscreen && rowCount > COLLAPSE_ROW_THRESHOLD && !expandedRows;

  const copyTsv = async () => {
    if (!tableRef.current) return;
    const { headers, rows } = extractDomTable(tableRef.current);
    try {
      await navigator.clipboard?.writeText(buildTsv(headers, rows));
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1500);
    } catch {
      // ignore
    }
  };

  const downloadCsv = () => {
    if (!tableRef.current) return;
    const { headers, rows } = extractDomTable(tableRef.current);
    const csv = buildCsv(headers, rows);
    saveBlob(new Blob([csv], { type: "text/csv;charset=utf-8" }), "table.csv");
  };

  const showBar = rowCount >= 2;

  const content = (
    <div className={`md-table-wrap${fullscreen ? " md-table-wrap--fullscreen" : ""}`}>
      {showBar && (
        <div className="md-table-wrap__bar">
          <span className="md-table-wrap__meta">
            {rowCount} 行 × {colCount} 列
          </span>
          <span className="md-table-wrap__actions">
            <button type="button" onClick={copyTsv} title="复制表格 (TSV)" aria-label="复制表格">
              {copied ? <Check size={12} /> : <ClipboardCopy size={12} />}
            </button>
            <button type="button" onClick={downloadCsv} title="下载 CSV" aria-label="下载 CSV">
              <Download size={12} />
            </button>
            <button
              type="button"
              onClick={() => setFullscreen((v) => !v)}
              title={fullscreen ? "退出全屏 (Esc)" : "放大查看表格"}
              aria-label={fullscreen ? "退出全屏" : "放大查看表格"}
            >
              {fullscreen ? <Minimize2 size={12} /> : <Maximize2 size={12} />}
            </button>
          </span>
        </div>
      )}
      <div
        className={`md-table-wrap__scroll${shouldCollapse ? " md-table-wrap__scroll--collapsed" : ""}`}
      >
        <table ref={tableRef} {...props}>
          {children}
        </table>
      </div>
      {!fullscreen && rowCount > COLLAPSE_ROW_THRESHOLD && (
        <button
          type="button"
          className="md-table-wrap__toggle"
          onClick={() => setExpandedRows((v) => !v)}
        >
          {expandedRows ? (
            <>
              <ChevronUp size={12} /> 收起表格
            </>
          ) : (
            <>
              <ChevronDown size={12} /> 展开全部 {rowCount} 行（当前显示前 {COLLAPSE_VISIBLE_ROWS} 行）
            </>
          )}
        </button>
      )}
    </div>
  );

  if (fullscreen && typeof document !== "undefined") {
    return (
      <>
        <div className="visualization-frame__placeholder" aria-hidden="true">
          表格已在大图模式中打开（{rowCount} 行 × {colCount} 列）
        </div>
        {createPortal(
          <>
            <div
              className="visualization-frame__backdrop"
              onClick={() => setFullscreen(false)}
              aria-hidden="true"
            />
            {content}
          </>,
          document.body,
        )}
      </>
    );
  }

  return content;
}
