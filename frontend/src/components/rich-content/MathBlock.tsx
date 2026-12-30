import { memo, useEffect, useState } from "react";

type KatexModule = typeof import("katex");

let katexPromise: Promise<KatexModule> | null = null;
let loadedKatex: KatexModule | null = null;

async function loadKatex(): Promise<KatexModule> {
  if (loadedKatex) return loadedKatex;
  if (!katexPromise) {
    katexPromise = Promise.all([
      import("katex"),
      import("katex/dist/katex.min.css").catch(() => undefined),
    ])
      .then(([mod]) => {
        loadedKatex = mod;
        return mod;
      })
      .catch((err) => {
        katexPromise = null;
        throw err;
      });
  }
  return katexPromise;
}

function renderLatex(katex: KatexModule, expr: string, displayMode: boolean): string {
  const api = (katex as any).default ?? katex;
  return api.renderToString(expr, {
    displayMode,
    throwOnError: false,
    strict: "ignore",
    trust: false,
  });
}

export const MathNode = memo(function MathNode({
  expr,
  display,
}: {
  expr?: string;
  display?: string | boolean;
}) {
  const expression = typeof expr === "string" ? expr : "";
  const isDisplay = display === true || display === "true";
  const [html, setHtml] = useState<string | null>(() =>
    loadedKatex && expression ? renderLatex(loadedKatex, expression, isDisplay) : null,
  );

  useEffect(() => {
    if (!expression) return;
    let active = true;
    if (loadedKatex) {
      setHtml(renderLatex(loadedKatex, expression, isDisplay));
      return;
    }
    loadKatex()
      .then((mod) => {
        if (active) setHtml(renderLatex(mod, expression, isDisplay));
      })
      .catch(() => {
        if (active) setHtml(null);
      });
    return () => {
      active = false;
    };
  }, [expression, isDisplay]);

  if (!expression) return null;

  if (isDisplay) {
    return html ? (
      <span className="crab-math-block" dangerouslySetInnerHTML={{ __html: html }} />
    ) : (
      <span className="crab-math-block crab-math-fallback">
        <code>{expression}</code>
      </span>
    );
  }

  return html ? (
    <span className="crab-math-inline" dangerouslySetInnerHTML={{ __html: html }} />
  ) : (
    <code className="crab-math-inline crab-math-fallback">{expression}</code>
  );
});
