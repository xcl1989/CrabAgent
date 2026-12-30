interface MdastNode {
  type: string;
  value?: string;
  children?: MdastNode[];
  data?: Record<string, unknown>;
}

const SKIP_TYPES = new Set(["code", "inlineCode", "html", "link", "image", "definition"]);

/**
 * Splits a plain text string into text and math tokens.
 * Supports:
 * - Block math: $$...$$ and \[...\]
 * - Inline math: \(...\) and strict $...$ (avoids false positives on currency like $100 or $5-$10)
 */
export function splitMathText(input: string): Array<{ kind: "text" | "math"; value: string; display?: boolean }> {
  if (!input.includes("$") && !input.includes("\\(") && !input.includes("\\[")) {
    return [{ kind: "text", value: input }];
  }

  const out: Array<{ kind: "text" | "math"; value: string; display?: boolean }> = [];
  let cursor = 0;
  const len = input.length;

  const pushText = (chunk: string) => {
    if (!chunk) return;
    const prev = out[out.length - 1];
    if (prev && prev.kind === "text") prev.value += chunk;
    else out.push({ kind: "text", value: chunk });
  };

  while (cursor < len) {
    // 1. Block math: $$...$$
    if (input[cursor] === "$" && input[cursor + 1] === "$" && input[cursor - 1] !== "\\") {
      const close = findClosing(input, "$$", cursor + 2);
      if (close !== -1) {
        const expr = input.slice(cursor + 2, close).trim();
        if (expr) {
          out.push({ kind: "math", value: expr, display: true });
          cursor = close + 2;
          continue;
        }
      }
    }

    // 2. Block math: \[...\]
    if (input[cursor] === "\\" && input[cursor + 1] === "[" && input[cursor - 1] !== "\\") {
      const close = findClosing(input, "\\]", cursor + 2);
      if (close !== -1) {
        const expr = input.slice(cursor + 2, close).trim();
        if (expr) {
          out.push({ kind: "math", value: expr, display: true });
          cursor = close + 2;
          continue;
        }
      }
    }

    // 3. Inline math: \(...\)
    if (input[cursor] === "\\" && input[cursor + 1] === "(" && input[cursor - 1] !== "\\") {
      const close = findClosing(input, "\\)", cursor + 2);
      if (close !== -1) {
        const expr = input.slice(cursor + 2, close).trim();
        if (expr && !expr.includes("\n\n")) {
          out.push({ kind: "math", value: expr, display: false });
          cursor = close + 2;
          continue;
        }
      }
    }

    // 4. Strict inline math: $...$
    if (input[cursor] === "$" && input[cursor + 1] !== "$" && input[cursor - 1] !== "\\") {
      const prevChar = cursor > 0 ? input[cursor - 1] : "";
      const nextChar = input[cursor + 1] || "";
      const validOpen = !/[0-9$]/.test(prevChar) && !!nextChar && !/\s/.test(nextChar);
      if (validOpen) {
        const close = findInlineDollarClose(input, cursor + 1);
        if (close !== -1) {
          const expr = input.slice(cursor + 1, close);
          if (expr && !/\s$/.test(expr) && !expr.includes("\n")) {
            out.push({ kind: "math", value: expr, display: false });
            cursor = close + 1;
            continue;
          }
        }
      }
    }

    pushText(input[cursor]);
    cursor += 1;
  }

  return out;
}

function findClosing(input: string, marker: string, from: number): number {
  let idx = from;
  while (idx < input.length) {
    const found = input.indexOf(marker, idx);
    if (found === -1) return -1;
    if (input[found - 1] === "\\") {
      idx = found + 1;
      continue;
    }
    return found;
  }
  return -1;
}

function findInlineDollarClose(input: string, from: number): number {
  for (let i = from; i < input.length; i += 1) {
    if (input[i] === "\n") return -1;
    if (input[i] === "\\" && i + 1 < input.length) {
      i += 1;
      continue;
    }
    if (input[i] === "$") {
      if (input[i + 1] === "$") return -1;
      const after = input[i + 1] || "";
      // Currency protection: do not close before a digit (e.g. $5-$10)
      if (/[0-9]/.test(after)) return -1;
      return i;
    }
  }
  return -1;
}

function transformChildren(node: MdastNode) {
  if (!node.children || SKIP_TYPES.has(node.type)) return;
  const nextChildren: MdastNode[] = [];
  for (const child of node.children) {
    if (child.type === "text" && typeof child.value === "string") {
      const parts = splitMathText(child.value);
      if (parts.length === 1 && parts[0].kind === "text") {
        nextChildren.push(child);
      } else {
        for (const part of parts) {
          if (part.kind === "text") {
            nextChildren.push({ type: "text", value: part.value });
          } else {
            nextChildren.push({
              type: "crabMath",
              value: part.value,
              data: {
                hName: "crab-math",
                hProperties: {
                  expr: part.value,
                  display: part.display ? "true" : "false",
                },
              },
            });
          }
        }
      }
    } else {
      transformChildren(child);
      nextChildren.push(child);
    }
  }
  node.children = nextChildren;
}

export function remarkMathInline() {
  return (tree: MdastNode) => {
    transformChildren(tree);
  };
}
