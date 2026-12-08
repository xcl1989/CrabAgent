import { createContext, memo, useContext, type ReactNode } from "react";
import ReactMarkdown, { defaultUrlTransform } from "react-markdown";
import { markdownImageUrl } from "./markdownImageUrl";
import remarkGfm from "remark-gfm";
import rehypeHighlight from "rehype-highlight";
import { CodeBlock } from "../ui";
import { ChartBlock, KpiBlock } from "./ChartBlock";
import { MermaidDiagram } from "./MermaidDiagram";
import { citationUrl, type WebCitations } from "./webCitations";
import { WebCitationLink } from "./WebCitationLink";

const CitationContext = createContext<WebCitations | undefined>(undefined);

function MarkdownLink({ children, node: _node, ...props }: any) {
  const citations = useContext(CitationContext);
  if (citations && children === "source" && props.href) {
    const url = citationUrl(props.href);
    const citation = url && citations.get(url.href);
    if (citation) return <WebCitationLink source={citation} />;
  }
  return <a {...props} target="_blank" rel="noopener noreferrer">{children}</a>;
}

function extractText(node: any): string {
  if (node == null) return "";
  if (typeof node === "string") return node;
  if (Array.isArray(node)) return node.map(extractText).join("");
  return node.props?.children ? extractText(node.props.children) : "";
}

function languageOf(node: any): string {
  const className: string = node?.props?.className || "";
  return /language-([\w-]+)/.exec(className)?.[1]?.toLowerCase() || "";
}

function MarkdownPre({ children, isStreaming = false }: { children?: ReactNode; isStreaming?: boolean }) {
  const code = Array.isArray(children) ? children[0] : children;
  const language = languageOf(code);
  const source = extractText(code).replace(/\n$/, "");
  if (language === "mermaid") return <MermaidDiagram source={source} isStreaming={isStreaming} />;
  if (language === "crab-chart") return <ChartBlock source={source} isStreaming={isStreaming} />;
  if (language === "crab-kpi") return <KpiBlock source={source} isStreaming={isStreaming} />;
  return <CodeBlock language={language} code={source}>{code}</CodeBlock>;
}

function StreamingMarkdownPre({ children }: { children?: ReactNode }) {
  return <MarkdownPre isStreaming>{children}</MarkdownPre>;
}

const components = {
  a: MarkdownLink,
  img({ node: _node, ...props }: any) { return <img {...props} loading="lazy" />; },
  pre: MarkdownPre,
};

const streamingComponents = {
  ...components,
  pre: StreamingMarkdownPre,
};

const REMARK_PLUGINS = [remarkGfm];
const REHYPE_PLUGINS = [rehypeHighlight];
const STREAMING_REHYPE_PLUGINS: never[] = [];

function transformMarkdownUrl(url: string, key: string) {
  return key === "src" ? markdownImageUrl(url) : defaultUrlTransform(url);
}

function RichMarkdownBase({ children, isStreaming = false, citations }: { children: string; isStreaming?: boolean; citations?: WebCitations }) {
  // Keep component identities and plugin arrays stable while text deltas arrive.
  // Skip synchronous highlight.js tokenization during streaming; full highlighting
  // runs once streaming finishes (isStreaming -> false).
  return (
    <CitationContext.Provider value={citations}>
      <ReactMarkdown
        remarkPlugins={REMARK_PLUGINS}
        rehypePlugins={isStreaming ? STREAMING_REHYPE_PLUGINS : REHYPE_PLUGINS}
        urlTransform={transformMarkdownUrl}
        components={isStreaming ? streamingComponents : components}
      >
        {children}
      </ReactMarkdown>
    </CitationContext.Provider>
  );
}

export const RichMarkdown = memo(RichMarkdownBase);
