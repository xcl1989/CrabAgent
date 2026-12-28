import { isLocalFileUri, OpenWorkspaceFileContext, workspaceLinkPath } from "./workspaceLink";
import { createContext, memo, useCallback, useContext, type ReactNode } from "react";
import ReactMarkdown, { defaultUrlTransform } from "react-markdown";
import { WorkspaceMedia, workspaceVideoPath } from "./WorkspaceVideo";
import { workspacePanel } from "../../lib/workspacePanel";
import { getDownloadUrl, getMediaKind } from "../../api/files";
import { markdownImageUrl } from "./markdownImageUrl";
import remarkGfm from "remark-gfm";
import rehypeHighlight from "rehype-highlight";
import { CodeBlock } from "../ui";
import { ChartBlock, KpiBlock } from "./ChartBlock";
import { MermaidDiagram } from "./MermaidDiagram";
import { citationUrl, type WebCitations } from "./webCitations";
import { WebCitationLink } from "./WebCitationLink";

const WorkspaceContext = createContext<string | undefined>(undefined);
const CitationContext = createContext<WebCitations | undefined>(undefined);
const ImagePreviewContext = createContext<((url: string) => void) | undefined>(undefined);

function MarkdownLink({ children, node: _node, ...props }: any) {
  const citations = useContext(CitationContext);
  const workspace = useContext(WorkspaceContext);
  const openFile = useContext(OpenWorkspaceFileContext);
  const href = props.href || "";
  const video = workspaceVideoPath(href, workspace);
  if (video) return <WorkspaceMedia key={video} kind="video" path={video}>{children}</WorkspaceMedia>;
  const path = openFile && workspaceLinkPath(href, workspace);
  if (path && /\.[a-z0-9][a-z0-9_-]*$/i.test(path)) {
    const name = path.split("/").pop()!;
    const kind = getMediaKind(name);
    if (kind) return <WorkspaceMedia key={path} kind={kind} path={path}>{children}</WorkspaceMedia>;
    return <button type="button" title={path}
      className="cursor-pointer text-left text-[var(--accent)] underline underline-offset-2"
      onClick={() => {
        if (workspacePanel(name)) return openFile(path, name);
        const link = document.createElement("a");
        link.download = name;
        link.href = getDownloadUrl(path, path.startsWith("/"));
        link.click();
      }}>{children}</button>;
  }
  if (citations && children === "source" && props.href) {
    const url = citationUrl(props.href);
    const citation = url && citations.get(url.href);
    if (citation) return <WebCitationLink source={citation} />;
  }
  if (!href || /^file:/i.test(href)) {
    return <span className="text-[var(--text-secondary)]">{children}</span>;
  }
  return <a {...props} target="_blank" rel="noopener noreferrer">{children}</a>;
}

function MarkdownImage({ node: _node, ...props }: any) {
  const onPreviewImage = useContext(ImagePreviewContext);
  const src = typeof props.src === "string" ? props.src : "";
  return (
    <img
      {...props}
      loading="lazy"
      onClick={
        onPreviewImage && src
          ? (e) => {
              e.stopPropagation();
              onPreviewImage(src);
            }
          : undefined
      }
      onError={(e) => {
        const el = e.currentTarget;
        el.style.opacity = "0.5";
        el.alt = props.alt || "Image failed to load";
      }}
    />
  );
}

function MarkdownTable({ node: _node, children, ...props }: any) {
  return (
    <div className="overflow-x-auto my-2 max-w-full">
      <table {...props}>{children}</table>
    </div>
  );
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
  img: MarkdownImage,
  table: MarkdownTable,
  pre: MarkdownPre,
};

const streamingComponents = {
  ...components,
  pre: StreamingMarkdownPre,
};

const REMARK_PLUGINS = [remarkGfm];
const REHYPE_PLUGINS = [rehypeHighlight];
const STREAMING_REHYPE_PLUGINS: never[] = [];

function RichMarkdownBase({
  children,
  isStreaming = false,
  citations,
  workspace,
  onPreviewImage,
}: {
  children: string;
  isStreaming?: boolean;
  citations?: WebCitations;
  workspace?: string;
  onPreviewImage?: (url: string) => void;
}) {
  // Keep component identities and plugin arrays stable while text deltas arrive.
  // Skip synchronous highlight.js tokenization during streaming; full highlighting
  // runs once streaming finishes (isStreaming -> false).
  const urlTransform = useCallback(
    (url: string, key: string) => {
      if (key === "src") return markdownImageUrl(url, workspace);
      if (key === "href" && isLocalFileUri(url)) return url;
      return defaultUrlTransform(url);
    },
    [workspace],
  );
  return (
    <WorkspaceContext.Provider value={workspace}>
      <CitationContext.Provider value={citations}>
        <ImagePreviewContext.Provider value={onPreviewImage}>
          <ReactMarkdown
            remarkPlugins={REMARK_PLUGINS}
            rehypePlugins={isStreaming ? STREAMING_REHYPE_PLUGINS : REHYPE_PLUGINS}
            urlTransform={urlTransform}
            components={isStreaming ? streamingComponents : components}
          >
            {children}
          </ReactMarkdown>
        </ImagePreviewContext.Provider>
      </CitationContext.Provider>
    </WorkspaceContext.Provider>
  );
}

export const RichMarkdown = memo(RichMarkdownBase);
