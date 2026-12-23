import {
  Atom,
  BookOpen,
  Braces,
  CodeXml,
  Database,
  FileArchive,
  FileChartColumn,
  FileCode2,
  FileCog,
  FileImage,
  FileMusic,
  FileSpreadsheet,
  FileText,
  FileVideo,
  Package,
  Presentation,
  Terminal,
  type LucideIcon,
} from "lucide-react";

const kinds: [RegExp, LucideIcon, string][] = [
  [/\.(tsx|jsx)$/, Atom, "text-cyan-700 dark:text-cyan-400"],
  [/\.(ts|mts|cts|py|pyi)$/, FileCode2, "text-blue-600 dark:text-blue-400"],
  [/\.(js|mjs|cjs|json|jsonc)$/, Braces, "text-amber-700 dark:text-amber-400"],
  [/\.(html?|swift|vue|svelte)$/, CodeXml, "text-orange-700 dark:text-orange-400"],
  [/\.(css|scss|less|sass)$/, CodeXml, "text-violet-600 dark:text-violet-400"],
  [/\.(go|rs|c|h|cpp|java|rb|php|kt)$/, FileCode2, "text-[var(--brand)]"],
  [/\.(md|mdx|rst)$/, BookOpen, "text-slate-600 dark:text-slate-300"],
  [
    /\.(yaml|yml|toml|conf|ini|xml)$|^(dockerfile|makefile|package.json)$/,
    FileCog,
    "text-sky-700 dark:text-sky-400",
  ],
  [/\.(sh|zsh|bash|bat|ps1)$/, Terminal, "text-[var(--text-secondary)]"],
  [/\.(xls[xm]?|csv|ods)$/, FileSpreadsheet, "text-[var(--success)]"],
  [/\.(docx?|odt)$/, FileText, "text-blue-600 dark:text-blue-400"],
  [/\.pptx?$/, Presentation, "text-orange-700 dark:text-orange-400"],
  [/\.pdf$/, FileChartColumn, "text-[var(--danger)]"],
  [/\.(png|jpe?g|avif|svg|webp|gif|ico|bmp|heic)$/, FileImage, "text-purple-600 dark:text-purple-400"],
  [/\.(mov|mp4|webm|mkv|avi)$/, FileVideo, "text-fuchsia-700 dark:text-fuchsia-400"],
  [/\.(mp3|wav|flac|m4a)$/, FileMusic, "text-pink-700 dark:text-pink-400"],
  [/\.(dmg|pkg|ipa|apk|exe|msi)$/, Package, "text-[var(--text-secondary)]"],
  [/\.(zip|gz|bz2|rar|tar|7z|xz)$/, FileArchive, "text-[var(--warning)]"],
  [/\.(sql|db|sqlite3?)$/, Database, "text-[var(--brand)]"],
];
export function FileTypeIcon({ name }: { name: string }) {
  const lower = name.toLowerCase();
  const match = kinds.find(([pattern]) => pattern.test(lower));
  const Icon = match?.[1] ?? FileText;
  return (
    <Icon
      aria-hidden
      size={14}
      strokeWidth={1.8}
      className={`shrink-0 ${match?.[2] ?? "text-[var(--text-tertiary)]"}`}
    />
  );
}
