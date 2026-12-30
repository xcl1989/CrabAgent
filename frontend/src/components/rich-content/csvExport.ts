export type PrimitiveCell = string | number | boolean | null | undefined;

const FORMULA_PREFIX = /^[=+@\t\r]/;
const NEGATIVE_FORMULA = /^-(?!\d+(?:\.\d+)?$)/;

/**
 * Prevents spreadsheet formula injection (CSV/TSV) while preserving normal negative numbers.
 */
export function sanitizeSpreadsheetText(raw: string): string {
  if (FORMULA_PREFIX.test(raw) || NEGATIVE_FORMULA.test(raw)) {
    return `'${raw}`;
  }
  return raw;
}

function cellToString(value: PrimitiveCell): string {
  if (value === null || value === undefined) return "";
  if (typeof value === "number") return Number.isFinite(value) ? String(value) : "";
  if (typeof value === "boolean") return value ? "true" : "false";
  return value;
}

function escapeCsvCell(value: PrimitiveCell): string {
  const str = sanitizeSpreadsheetText(cellToString(value));
  if (/[",\r\n]/.test(str)) {
    return `"${str.replace(/"/g, '""')}"`;
  }
  return str;
}

export function buildCsv(headers: string[], rows: PrimitiveCell[][]): string {
  const head = headers.map((h) => escapeCsvCell(h)).join(",");
  const body = rows.map((row) => row.map((cell) => escapeCsvCell(cell)).join(","));
  return `\uFEFF${[head, ...body].join("\r\n")}`;
}

export function buildTsv(headers: string[], rows: PrimitiveCell[][]): string {
  const normalize = (v: PrimitiveCell) =>
    sanitizeSpreadsheetText(cellToString(v)).replace(/[\t\r\n]+/g, " ");
  const head = headers.map(normalize).join("\t");
  const body = rows.map((row) => row.map(normalize).join("\t"));
  return [head, ...body].join("\n");
}

export function formatNumericValue(
  value: number,
  options?: { unit?: string; decimals?: number; compact?: boolean },
): string {
  if (!Number.isFinite(value)) return "—";
  const { unit, decimals, compact = false } = options ?? {};
  let text: string;
  if (compact) {
    const abs = Math.abs(value);
    if (abs >= 1_000_000_000) text = `${(value / 1_000_000_000).toFixed(decimals ?? 1)}B`;
    else if (abs >= 1_000_000) text = `${(value / 1_000_000).toFixed(decimals ?? 1)}M`;
    else if (abs >= 10_000) text = `${(value / 1_000).toFixed(decimals ?? 1)}K`;
    else text = decimals !== undefined ? value.toFixed(decimals) : Number(value.toFixed(2)).toString();
  } else if (decimals !== undefined) {
    text = value.toLocaleString(undefined, {
      minimumFractionDigits: decimals,
      maximumFractionDigits: decimals,
    });
  } else {
    text = value.toLocaleString(undefined, { maximumFractionDigits: 4 });
  }
  if (!unit) return text;
  if (unit === "%" || unit === "‰") return `${text}${unit}`;
  if (unit === "$" || unit === "¥" || unit === "€" || unit === "£") return `${unit}${text}`;
  return `${text} ${unit}`;
}
