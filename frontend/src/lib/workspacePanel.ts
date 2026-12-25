const CODE_EXTS = new Set([
  "py", "ts", "tsx", "js", "jsx", "json", "go", "rs", "java",
  "c", "cpp", "h", "css", "scss", "vue", "svelte", "sh", "bash",
  "yaml", "yml", "toml", "sql", "txt", "xml", "csv", "tsv", "log", "ini", "mjs", "cjs", "swift", "kt", "rb", "php",
  "dart", "cs", "hpp", "lua", "r", "gradle", "jsonl", "diff", "patch", "conf",
]);

export function workspacePanel(name: string) {
  const ext = name.split(".").pop()?.toLowerCase() || "";
  if (ext === "html" || ext === "htm") return "prototype";
  if (ext === "md" || ext === "markdown") return "markdown";
  if (CODE_EXTS.has(ext)) return "code";
  if (["docx", "xlsx", "pptx"].includes(ext)) return "document";
  return null;
}
