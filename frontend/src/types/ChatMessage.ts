/** A memory injected with a user turn. Older rows / SSE events may carry a
 *  bare key string; normalise with `toMemoryReference` before rendering. */
export interface MemoryReference {
  key: string;
  summary?: string;
  memory_type?: string;
}

export type MemoryReferenceInput = MemoryReference | string;

export function toMemoryReference(ref: MemoryReferenceInput): MemoryReference {
  return typeof ref === "string" ? { key: ref } : ref;
}

export interface ChatMessage {
  id: string;
  role: string;
  content: string;
  reasoning_content?: string;
  tool_calls?: unknown[];
  isStreaming?: boolean;
  stats?: {
    elapsed: number;
    model: string;
    tokens: number;
    iterations: number;
    totalPrompt?: number;
    totalCached?: number;
    totalCompletion?: number;
    totalConsumed?: number;
    lastPrompt?: number;
    lastCached?: number;
    lastCompletion?: number;
    toolCount?: number;
    changes?: import("../components/TurnStats").TurnChanges;
  };
  confirm_id?: string;
  tool_name?: string;
  tool_call_id?: string;
  args_summary?: string;
  confirmed?: boolean;
  /** Who raised a confirm/input card: the main agent omits it; a synchronous
   * sub-agent that bubbled the request up sets it so the UI can label it. */
  origin?: { agent_name: string; display_name: string; sub_agent_id: string };
  options?: string[];
  input_answer?: string;
  input_multiple?: boolean;
  /** Agent's suggested option (one of `options`); rendered first and highlighted. */
  input_recommended?: string;
  /** Short card title for a question, e.g. "Rate limit strategy". */
  input_header?: string;
  source?: "builtin" | "mcp";
  server_name?: string;
  images?: string[];
  lazy_images?: boolean; // true when images need to be fetched separately
  toolVisual?: { messageId?: number; urls?: string[] };
  db_message_id?: number; // original DB message ID for lazy image fetching
  sub_agent_id?: string;
  sub_agent_name?: string;
  sub_agent_display?: string;
  sub_agent_error?: string;
  sub_agent_elapsed?: number;
  sub_agent_tokens?: number;
  sub_agent_iterations?: number;
  sub_agent_task?: string;
  sub_agent_model?: string;
  sub_agent_pipeline_run_id?: number | null;
  sub_agent_pipeline_step_id?: string | null;
  // Streaming bash output attached to a tool_call message
  bashStream?: string;
  error_info?: {
    code: string;
    title: string;
    message?: string;
    action?: string;
    retryable?: boolean;
  };
  task_card?: {
    task_id: number;
    title: string;
    deadline?: string;
    project?: string;
  };
  memory_references?: MemoryReference[];
  task_result?: {
    task_id: number;
    title: string;
    status: string;
    run_id?: number;
    result_summary?: string;
    warning_summary?: string;
    verification_status?: string;
    files?: string[];
    checks?: { passed: number; total: number };
  };
  // LLM retry status
  retry_info?: {
    phase: "retrying" | "countdown" | "exhausted";
    message: string;
    attempt: number;
    max_attempts: number;
    remaining_seconds?: number;
    delay_seconds?: number;
  };
}
