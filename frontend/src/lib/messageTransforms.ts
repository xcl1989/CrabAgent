import { ChatMessage, toMemoryReference } from "../types/ChatMessage";
import { SSEEvent } from "../api/events";
import { Message } from "../api/sessions";

/** Append `text` to the last message's `content` if `predicate` matches.
 *  Returns true when the message was updated (and the array slot now holds
 *  a new object reference, so memoized consumers re-render). */
function appendToLast(
  messages: ChatMessage[],
  predicate: (m: ChatMessage) => boolean,
  text: string,
): boolean {
  const last = messages[messages.length - 1];
  if (!last || !predicate(last)) return false;
  messages[messages.length - 1] = { ...last, content: last.content + text };
  return true;
}

/** Append `text` to the `bashStream` of the most recent bash tool_call.
 *  Returns true when a matching tool_call was found. */
function appendBashOutput(messages: ChatMessage[], text: string, callId?: string): boolean {
  for (let i = messages.length - 1; i >= 0; i--) {
    const m = messages[i];
    if (m.role !== "tool_call") continue;
    if (callId && m.tool_call_id !== callId && m.id !== `tc-${callId}`) continue;
    try {
      if (JSON.parse(m.content).name !== "bash") continue;
    } catch { continue; }
    messages[i] = { ...m, bashStream: (m.bashStream || "") + text };
    return true;
  }
  return false;
}

/** Normalise the optional `origin` payload of confirm/input events. The
 *  backend omits it for the main agent and sets `{agent_name, display_name,
 *  sub_agent_id}` when a synchronous sub-agent bubbled the request up. */
function asOrigin(value: unknown): ChatMessage["origin"] {
  if (!value || typeof value !== "object") return undefined;
  const o = value as Record<string, unknown>;
  const agentName = typeof o.agent_name === "string" ? o.agent_name : "";
  const displayName = typeof o.display_name === "string" ? o.display_name : agentName;
  const subAgentId = typeof o.sub_agent_id === "string" ? o.sub_agent_id : "";
  if (!agentName && !displayName) return undefined;
  return { agent_name: agentName, display_name: displayName, sub_agent_id: subAgentId };
}

/** Clear `isStreaming` on any open thinking block once the turn moves on. */
function finalizeStreamingThinking(messages: ChatMessage[]): void {
  for (let i = messages.length - 1; i >= 0; i -= 1) {
    if (messages[i].role === "thinking" && messages[i].isStreaming) {
      messages[i] = { ...messages[i], isStreaming: false };
    }
  }
}

// Old rows only have the exact transport marker. New rows also identify the
// call, so two parallel reads of the same tool cannot swap screenshots.
function toolVisual(blocks: unknown) {
  if (!Array.isArray(blocks) || blocks.length < 2 || blocks[0]?.type !== "text" ||
      !blocks.slice(1).every(b => b?.type === "image_url")) return;
  const match = /^Visual output returned by tool `([^`\n]+)`\. Inspect it directly\.$/.exec(blocks[0].text);
  if (!match) return;
  const urls = blocks.slice(1).map(b => b.image_url?.url).filter((u): u is string =>
    typeof u === "string" && /^data:image\//i.test(u));
  return { name: match[1], callId: blocks[0].visual_call_id as string | undefined, urls };
}

function linkVisual(rows: ChatMessage[], visual: NonNullable<ReturnType<typeof toolVisual>>, messageId?: number) {
  const { name, callId, urls } = visual;
  if (!urls.length && !messageId) return;
  let target = -1;
  for (let i = rows.length - 1; i >= 0; i--) {
    const row = rows[i];
    if (row.role === "user" || row.role === "assistant") break;
    if (row.role !== "tool_result" || row.tool_name !== name || row.toolVisual) continue;
    if (callId && row.tool_call_id !== callId) continue;
    // Legacy text reads have no image block. Never attach an old screenshot to one.
    if (!callId && name === "read" && !row.content.startsWith("[Image file:")) continue;
    if (!callId && target >= 0) return; // ambiguous: do not guess
    target = i;
    if (callId) break;
  }
  if (target >= 0) rows[target] = { ...rows[target], toolVisual: urls.length ? { urls } : { messageId } };
}

export function sseEventToMessages(event: SSEEvent, messages: ChatMessage[]): ChatMessage[] {
  const updated = [...messages];

  if (event.type === "message_created") {
    const msg = event.data.message as { role?: string; internal?: boolean; content?: unknown } | undefined;
    const visual = msg?.internal && msg.role === "user" && toolVisual(msg.content);
    if (!visual) return messages;
    linkVisual(updated, visual);
    return updated;
  }

  if (event.type === "memory_references") {
    const { anchor_id, keys } = event.data;
    // Accept both rich `{key, summary, memory_type}` receipts and legacy bare
    // string keys so live SSE events and reloaded history share one shape.
    if (typeof anchor_id !== "number" || !Array.isArray(keys) || !keys.length ||
        !keys.every((key) => typeof key === "string" ||
          (key && typeof key === "object" && typeof (key as { key?: unknown }).key === "string"))) {
      return messages;
    }
    const id = `memory-references-${anchor_id}`;
    if (messages.some((message) => message.id === id)) return messages;
    const card: ChatMessage = {
      id, role: "memory_references", content: "",
      memory_references: keys.map((key) => toMemoryReference(key as Parameters<typeof toMemoryReference>[0])),
    };
    // The receipt arrives after the provider handoff, i.e. while thinking/text
    // is already streaming. Anchor it right after its user turn so it never
    // splits a streaming block.
    let index = -1;
    let sawOptimisticTurn = false;
    for (let i = messages.length - 1; i >= 0; i--) {
      const message = messages[i];
      if (message.role !== "user") continue;
      if (String(message.id).startsWith("u-")) sawOptimisticTurn = true;
      const messageId = message.db_message_id ?? Number(String(message.id).replace(/^db-/, ""));
      if (messageId === anchor_id) { index = i; break; }
    }
    // During streaming the user turn still carries its optimistic local id
    // (`u-<ts>`); the DB id only arrives with the post-run reload. Matching by
    // id therefore fails and the card was silently dropped until the reload.
    // Fall back to the last user turn — but only when such an optimistic turn
    // exists, so a receipt for a turn that has scrolled out of view is still
    // dropped rather than attached to the wrong message.
    if (index < 0 && sawOptimisticTurn) {
      for (let i = messages.length - 1; i >= 0; i--) {
        if (messages[i].role === "user") { index = i; break; }
      }
    }
    if (index < 0) return messages;
    updated.splice(index + 1, 0, card);
    return updated;
  }

  if (event.type === "text_delta") {
    const text = (event.data.text as string) || "";
    finalizeStreamingThinking(updated);
    if (appendToLast(updated, (m) => m.role === "assistant" && !!m.isStreaming, text)) {
      return updated;
    }
    updated.push({ id: `s-${Date.now()}`, role: (event.data.role as string) || "assistant", content: text, isStreaming: true });
    return updated;
  }

  if (event.type === "thinking_delta") {
    const text = (event.data.text as string) || "";
    if (appendToLast(updated, (m) => m.role === "thinking" && !!m.isStreaming, text)) {
      return updated;
    }
    updated.push({ id: `t-${Date.now()}`, role: "thinking", content: text, isStreaming: true });
    return updated;
  }

  if (event.type === "thinking_done") {
    finalizeStreamingThinking(updated);
    return updated;
  }

  if (event.type === "text_done") {
    const fullText = (event.data.text as string) || "";
    finalizeStreamingThinking(updated);
    // Finalise only the *last* streaming assistant bubble. A turn may contain several
    // assistant bubbles (text → tool card → text); each receives its own
    // text_done carrying just its own text. Blanket-replacing every streaming
    // bubble with that text rendered the reply twice.
    let lastStreaming = -1;
    for (let i = updated.length - 1; i >= 0; i -= 1) {
      if (updated[i].role === "assistant" && updated[i].isStreaming) { lastStreaming = i; break; }
    }
    if (lastStreaming < 0) return updated;
    return updated.map((m, idx) =>
      idx === lastStreaming ? { ...m, content: fullText || m.content, isStreaming: false } : m,
    );
  }

  if (event.type === "tool_call") {
    const callId = event.data.id as string;
    if (callId && messages.some((m) => m.id === `tc-${callId}`)) {
      return messages;
    }
    finalizeStreamingThinking(updated);
    updated.push({
      id: callId ? `tc-${callId}` : `tc-${Date.now()}`,
      role: "tool_call",
      tool_call_id: callId || undefined,
      content: JSON.stringify({ name: event.data.name, arguments: event.data.arguments }),
      source: (event.data.source as "builtin" | "mcp") || "builtin",
      server_name: (event.data.server_name as string) || undefined,
    });
    return updated;
  }

  if (event.type === "tool_result") {
    const callId = event.data.id as string;
    if (callId && messages.some((m) => m.id === `tr-${callId}`)) {
      return messages;
    }
    // Finalize any streaming bash output for this tool_call
    const bashKey = event.data.name === "bash" ? `bash-stream` : "";
    updated.push({
      id: callId ? `tr-${callId}` : `tr-${Date.now()}`,
      role: "tool_result",
      tool_call_id: callId || undefined,
      content: (event.data.result as string) || "",
      tool_name: event.data.name as string | undefined,
      source: (event.data.source as "builtin" | "mcp") || "builtin",
      server_name: (event.data.server_name as string) || undefined,
    });
    return updated;
  }

  if (event.type === "bash_output") {
    const text = (event.data.text as string) || "";
    if (appendBashOutput(updated, text, event.data.tool_call_id as string | undefined)) return updated;
    return updated;
  }

  if (event.type === "goal_continuation_scheduled" || event.type === "goal_continuation_started") {
    const content = event.type === "goal_continuation_started"
      ? "目标模式正在继续下一轮执行。"
      : "目标模式将在几秒后自动继续。";
    updated.push({ id: `goal-continue-${Date.now()}`, role: "notice", content });
    return updated;
  }

  if (event.type === "goal_created" || event.type === "goal_status_changed" || event.type === "goal_checkpoint") {
    const goal = event.data.goal as { objective?: string; status?: string; latest_checkpoint?: string } | undefined;
    const content = event.type === "goal_created"
      ? `目标已创建：${goal?.objective || ""}`
      : event.type === "goal_checkpoint"
        ? `目标检查点：${(event.data.checkpoint as { summary?: string } | undefined)?.summary || goal?.latest_checkpoint || ""}`
        : `目标状态已更新：${goal?.status || ""}`;
    updated.push({ id: `goal-${Date.now()}`, role: "notice", content });
    return updated;
  }

  if (event.type === "task_created") {
    const card = event.data as { task_id?: number; title?: string; deadline?: string; project?: string };
    if (card.task_id && card.title) {
      const existingIdx = updated.findIndex((m) => m.task_card && m.task_card.task_id === card.task_id);
      if (existingIdx !== -1 && updated[existingIdx].task_card) {
        const existingCard = updated[existingIdx];
        updated[existingIdx] = {
          ...existingCard,
          task_card: {
            ...existingCard.task_card!,
            title: card.title,
            deadline: card.deadline || existingCard.task_card!.deadline,
            project: card.project || existingCard.task_card!.project,
          },
        };
        return updated;
      }
      updated.push({
        id: `task-${card.task_id}-${Date.now()}`,
        role: "task_card",
        content: card.title,
        task_card: {
          task_id: card.task_id,
          title: card.title,
          deadline: card.deadline || undefined,
          project: card.project || undefined,
        },
      });
    }
    return updated;
  }

  if (event.type === "task_updated") {
    const d = event.data as {
      task_id?: number;
      status?: string;
      title?: string;
      run_id?: number;
      result_summary?: string;
      warning_summary?: string;
      verification_status?: string;
      files?: string[];
      checks?: { passed: number; total: number };
    };
    if (d.task_id && d.status) {
      const terminal = ["done", "partial", "failed", "cancelled"].includes(d.status);
      const matchingResults = updated.filter((m) => m.task_result?.task_id === d.task_id);
      // Match cards by run. Looking up only by task would repeatedly select
      // the first historical card and duplicate later updates for a new run.
      const existing = d.run_id
        ? matchingResults.find((m) => m.task_result?.run_id === d.run_id)
        : matchingResults.slice().reverse().find((m) => !m.task_result?.run_id);
      if (existing && existing.task_result) {
        const existingIdx = updated.indexOf(existing);
        if (existingIdx !== -1) {
          updated[existingIdx] = {
            ...existing,
            task_result: {
              ...existing.task_result,
              status: d.status!,
              title: d.title || existing.task_result.title,
              run_id: d.run_id ?? existing.task_result.run_id,
              result_summary: d.result_summary || existing.task_result.result_summary,
              warning_summary: d.warning_summary || existing.task_result.warning_summary,
              verification_status: d.verification_status || existing.task_result.verification_status,
              files: d.files || existing.task_result.files,
              checks: d.checks || existing.task_result.checks,
            },
          };
        }
        return updated;
      }
      if (terminal) {
        updated.push({
          id: `task-result-${d.task_id}-${Date.now()}`,
          role: "task_result",
          content: d.title || "",
          task_result: {
            task_id: d.task_id,
            title: d.title || "",
            status: d.status,
            run_id: d.run_id,
            result_summary: d.result_summary,
            warning_summary: d.warning_summary,
            verification_status: d.verification_status,
            files: d.files,
            checks: d.checks,
          },
        });
      }
    }
    return updated;
  }

  if (event.type === "agent_error") {
    finalizeStreamingThinking(updated);
    const errorInfo = event.data.error_info as ChatMessage["error_info"] | undefined;
    const content = (event.data.error as string) || "Unknown error";
    let existingIdx = -1;
    for (let i = updated.length - 1; i >= 0; i -= 1) {
      if (updated[i].role === "error" && updated[i].content === content) {
        existingIdx = i;
        break;
      }
    }
    if (existingIdx !== -1) {
      const existing = updated[existingIdx];
      updated[existingIdx] = { ...existing, error_info: errorInfo || existing.error_info };
      return updated;
    }
    updated.push({ id: `e-${Date.now()}`, role: "error", content, error_info: errorInfo });
    return updated;
  }

  if (event.type === "llm_retry") {
    const phase = (event.data.phase as string) || "retrying";
    const msg = (event.data.message as string) || "";
    const attempt = (event.data.attempt as number) || 0;
    const maxAttempts = (event.data.max_attempts as number) || 0;

    if (phase === "exhausted") {
      // Remove any existing retry messages, then push final error
      const filtered = updated.filter((m) => m.role !== "retry");
      filtered.push({
        id: `e-${Date.now()}`,
        role: "error",
        content: msg,
        error_info: event.data.error_info as ChatMessage["error_info"] | undefined,
      });
      return filtered;
    }

    if (phase === "countdown") {
      // Update existing retry message with countdown (immutable so React.memo re-renders)
      const remaining = (event.data.remaining_seconds as number) || 0;
      const existingIdx = updated.findIndex((m) => m.role === "retry");
      if (existingIdx !== -1) {
        updated[existingIdx] = {
          ...updated[existingIdx],
          retry_info: { phase: "countdown", message: msg, attempt, max_attempts: maxAttempts, remaining_seconds: remaining },
        };
        return updated;
      }
      return updated;
    }

    // phase === "retrying" — initial announcement
    const delay = (event.data.delay_seconds as number) || 0;
    const filtered = updated.filter((m) => m.role !== "retry");
    filtered.push({
      id: `retry-${Date.now()}`,
      role: "retry",
      content: "",
      retry_info: { phase: "retrying", message: msg, attempt, max_attempts: maxAttempts, delay_seconds: delay, remaining_seconds: Math.ceil(delay) },
    });
    return filtered;
  }

  if (event.type === "tool_confirm_request") {
    const confirmId = event.data.confirm_id as string;
    if (confirmId && messages.some((m) => m.confirm_id === confirmId)) {
      return messages;
    }
    finalizeStreamingThinking(updated);
    updated.push({
      id: `cf-${confirmId || Date.now()}`,
      role: "tool_confirm",
      content: "",
      confirm_id: event.data.confirm_id as string,
      tool_name: event.data.tool_name as string,
      args_summary: event.data.args_summary as string,
      origin: asOrigin(event.data.origin),
    });
    return updated;
  }

  if (event.type === "user_input_request") {
    const inputId = event.data.input_id as string;
    if (inputId && messages.some((m) => m.confirm_id === inputId)) {
      return messages;
    }
    finalizeStreamingThinking(updated);
    const opts = event.data.options as string[] | undefined;
    const recommended = typeof event.data.recommended === "string" ? (event.data.recommended as string) : undefined;
    const header = typeof event.data.header === "string" ? (event.data.header as string) : undefined;
    updated.push({
      id: `in-${inputId || Date.now()}`,
      role: "user_input",
      content: (event.data.question as string) || "",
      confirm_id: event.data.input_id as string,
      options: opts && opts.length > 0 ? opts : undefined,
      input_multiple: event.data.multiple === true || undefined,
      input_recommended: recommended && (!opts || opts.includes(recommended)) ? recommended : undefined,
      input_header: header || undefined,
      origin: asOrigin(event.data.origin),
    });
    return updated;
  }

  // A pending request was decided on another surface (mobile console /
  // task-requests API). Clear the matching live card from this device.
  if (event.type === "request_resolved") {
    const key = (event.data.request_key || event.data.input_id) as string;
    if (!key) return messages;
    return messages.filter((m) => m.confirm_id !== key);
  }

  if (event.type === "compress_start") {
    updated.push({
      id: `compress-${Date.now()}`,
      role: "compress",
      content: "",
      isStreaming: true,
    });
    return updated;
  }

  if (event.type === "compress_delta") {
    const text = (event.data.text as string) || "";
    if (appendToLast(updated, (m) => m.role === "compress" && !!m.isStreaming, text)) {
      return updated;
    }
    return updated;
  }

  if (event.type === "context_compressed") {
    const orig = event.data.original_count as number;
    const comp = event.data.compressed_count as number;
    const failed = event.data.failed as boolean | undefined;
    // Find the streaming compress message and finalize it
    const idx = updated.findIndex((m) => m.role === "compress" && m.isStreaming);
    if (idx >= 0) {
      updated[idx] = {
        ...updated[idx],
        isStreaming: false,
        stats: {
          elapsed: 0,
          model: "",
          tokens: 0,
          iterations: 0,
        },
      };
    }
    // Replace the old "notice" with a compact summary line
    updated.push({
      id: `cc-${Date.now()}`,
      role: "notice",
      content: failed
        ? `Context compression failed (${orig} messages kept)`
        : `Context compressed: ${orig} → ${comp} messages`,
    });
    return updated;
  }

  if (event.type === "screenshot") {
    updated.push({
      id: `ss-${Date.now()}`,
      role: "screenshot",
      content: "",
      images: [(event.data.image as string) || ""],
    });
    return updated;
  }

  if (event.type === "sub_agent_start") {
    const subId = (event.data.sub_agent_id as string) || "";
    if (updated.some((m) => m.sub_agent_id === subId)) return updated;
    const name = (event.data.agent_name as string) || "";
    return [
      ...updated,
      {
        id: `sa-${subId}`,
        role: "sub_agent" as const,
        content: "",
        sub_agent_id: subId,
        sub_agent_name: name,
        sub_agent_display: (event.data.display_name as string) || name,
        sub_agent_task: (event.data.task as string) || "",
        sub_agent_model: (event.data.model as string) || "",
        sub_agent_pipeline_run_id: (event.data.pipeline_run_id as number | null) ?? null,
        sub_agent_pipeline_step_id: (event.data.pipeline_step_id as string | null) ?? null,
      },
    ];
  }

  if (event.type === "sub_agent_text_delta") {
    return messages;
  }

  if (event.type === "sub_agent_tool_call") {
    return messages;
  }

  if (event.type === "sub_agent_tool_result") {
    return messages;
  }

  if (event.type === "sub_agent_end") {
    const subId = (event.data.sub_agent_id as string) || "";
    const resultText = (event.data.result as string) || "";
    const idx = updated.findIndex(m => m.sub_agent_id === subId && m.role === "sub_agent");
    if (idx >= 0) {
      updated[idx] = {
        ...updated[idx],
        content: resultText || updated[idx].content || "(sub-agent produced no output)",
        sub_agent_elapsed: event.data.elapsed as number,
        sub_agent_tokens: event.data.tokens as number,
        sub_agent_iterations: event.data.iterations as number,
        sub_agent_task: (event.data.task as string) || updated[idx].sub_agent_task || "",
        sub_agent_model: (event.data.model as string) || updated[idx].sub_agent_model || "",
      };
      return updated;
    }
    return messages;
  }

  if (event.type === "sub_agent_error") {
    const idx = updated.findIndex(m => m.role === "sub_agent" && m.sub_agent_id === event.data.sub_agent_id);
    if (idx < 0) return messages;
    const error = String(event.data.error || "Unknown error");
    updated[idx] = {...updated[idx], sub_agent_error: error, content: error};
    return updated;
  }

  // Unhandled events (agent_start, iteration_start/end, doc_op_*, goal_*, etc.)
  // must return the original array reference so React skips unnecessary re-renders.
  return messages;
}

export function dbMessagesToChat(msgs: Message[]): ChatMessage[] {
  const result: ChatMessage[] = [];
  const pendingToolCalls: { id: string; name: string; args: unknown }[] = [];

  for (const m of msgs) {
    if (m.role === "tool_confirm" && m.tool_call_id) {
      let argsSummary = "";
      let confirmed: boolean | undefined;
      let origin: ChatMessage["origin"];
      try {
        const payload = JSON.parse(m.content || "{}");
        argsSummary = payload.args_summary || "";
        if (payload.status === "approved") confirmed = true;
        if (payload.status === "denied") confirmed = false;
        origin = asOrigin(payload.origin);
      } catch {
        argsSummary = m.content || "";
      }
      result.push({
        id: `db-${m.id}`,
        role: "tool_confirm",
        content: "",
        confirm_id: m.tool_call_id,
        tool_name: m.name || "",
        args_summary: argsSummary,
        confirmed,
        origin,
      });
      continue;
    }

    // Compress summary — render as compress card
    if (m.role === "compress") {
      result.push({
        id: `db-${m.id}`,
        role: "compress",
        content: m.content || "",
      });
      continue;
    }

    // Skip agent_switch messages that were re-persisted as user role
    // after context compression. Match both EN "[Agent Switch]" and
    // ZH "[Agent 切换]" prefixes for multi-locale safety.
    if (m.content && (m.content.startsWith("[Agent Switch]") || m.content.startsWith("[Agent 切换]"))) {
      continue;
    }

    // Screenshot messages persisted from image_generate tool.
    // Images are lazy-loaded via /messages/{id}/images endpoint.
    if (m.role === "screenshot" && m.content) {
      const images: string[] = [];
      // Prefer inline base64 from API response (only when strip_images=false)
      if (m.image_data) {
        images.push(m.image_data);
      }
      const screenshotMsg: ChatMessage = {
        id: `db-${m.id}`,
        role: "screenshot",
        content: "",
      };
      if (images.length > 0) {
        screenshotMsg.images = images;
      } else if (m.has_images) {
        // Mark for lazy loading
        screenshotMsg.lazy_images = true;
        screenshotMsg.db_message_id = m.id;
      } else {
        // Fallback: construct /files/image URL with token
        const token = localStorage.getItem("crab_token") || "";
        const apiUrl = `/api/files/image?path=${encodeURIComponent(m.content)}&absolute=true&token=${encodeURIComponent(token)}`;
        images.push(apiUrl);
        screenshotMsg.images = images;
      }
      result.push(screenshotMsg);
      continue;
    }

    if (m.role === "stats" && m.content) {
      try {
        const raw = JSON.parse(m.content);
        result.push({
          id: `db-${m.id}`,
          role: "stats",
          content: "",
          stats: {
            elapsed: raw.elapsed_seconds ?? raw.elapsed ?? 0,
            model: raw.model ?? "",
            tokens: raw.tokens ?? 0,
            iterations: raw.iterations ?? 0,
            totalPrompt: raw.total_prompt || undefined,
            totalCached: raw.total_cached || undefined,
            totalCompletion: raw.total_completion || undefined,
            totalConsumed: raw.total_consumed || undefined,
            lastPrompt: raw.last_prompt || undefined,
            lastCached: raw.last_cached ?? undefined,
            lastCompletion: raw.last_completion ?? undefined,
            changes: raw.molt_changes,
            toolCount: raw.tool_count,
          },
        });
      } catch {
        /* ignore */
      }
      continue;
    }

    if (m.role === "tool") {
      const tcId = m.tool_call_id as string | undefined;
      const matched = tcId ? pendingToolCalls.findIndex((tc) => tc.id === tcId) : -1;
      if (matched >= 0) {
        const tc = pendingToolCalls.splice(matched, 1)[0];
        result.push({
          id: `db-${m.id}-tc`,
          role: "tool_call",
          tool_call_id: tc.id,
          content: JSON.stringify({ name: tc.name, arguments: tc.args }),
        });
      }
      // v0.9 — tool results may carry list content (multimodal browser results)
      let toolContent = m.content || "";
      let toolImages: string[] | undefined;
      if (toolContent.startsWith("[")) {
        try {
          const blocks = JSON.parse(toolContent);
          if (Array.isArray(blocks)) {
            const textBlock = blocks.find((b: { type: string }) => b.type === "text");
            const imageBlocks = blocks.filter((b: { type: string }) => b.type === "image_url");
            if (textBlock) toolContent = textBlock.text || "";
            if (imageBlocks.length > 0)
              toolImages = imageBlocks.map(
                (b: { image_url?: { url?: string } }) => b.image_url?.url || "",
              );
          }
        } catch {
          /* keep original content */
        }
      }
      const toolResultMsg: ChatMessage = {
        id: `db-${m.id}`,
        role: "tool_result",
        tool_call_id: m.tool_call_id || undefined,
        content: toolContent,
        tool_name: m.name,
      };
      const validToolImages = toolImages?.filter(Boolean);
      if (validToolImages?.length) toolResultMsg.images = validToolImages;
      if (m.has_images && (!validToolImages || validToolImages.length < (toolImages?.length || 1))) {
        toolResultMsg.lazy_images = true;
        toolResultMsg.db_message_id = m.id;
      }
      result.push(toolResultMsg);
      continue;
    }

    if (m.role === "assistant" && m.tool_calls) {
      const tc = typeof m.tool_calls === "string" ? JSON.parse(m.tool_calls) : m.tool_calls;
      if (m.reasoning_content) {
        result.push({ id: `db-${m.id}-think`, role: "thinking", content: m.reasoning_content });
      }
      if (m.content) {
        result.push({ id: `db-${m.id}-text`, role: "assistant", content: m.content });
      }
      for (const tcItem of tc as { function: { name?: string; arguments?: unknown }; id: string }[]) {
        const fn = tcItem.function || {};
        let args = fn.arguments;
        if (typeof args === "string") {
          try {
            args = JSON.parse(args);
          } catch {
            /* keep string */
          }
        }
        pendingToolCalls.push({ id: tcItem.id, name: fn.name || "", args: args || {} });
      }
      continue;
    }

    if (m.role === "sub_agent" && m.content) {
      const subId = `db-sub-${m.id}`;
      try {
        const data = JSON.parse(m.content);
        if (typeof data.text === "string") {
          result.push({
            id: `db-${m.id}`,
            role: "sub_agent",
            content: data.detail || data.text,
            sub_agent_id: data.sub_agent_id || subId,
            sub_agent_error: data.error,
            sub_agent_name: data.agent_name || m.name || "",
            sub_agent_display: data.display_name || data.agent_name || m.name || "",
            sub_agent_elapsed: data.elapsed,
            sub_agent_tokens: data.tokens,
            sub_agent_iterations: data.iterations,
            sub_agent_task: data.task || "",
            sub_agent_model: data.model || "",
          });
        }
      } catch {
        result.push({
          id: `db-${m.id}`,
          role: "sub_agent",
          content: m.content,
          sub_agent_id: subId,
          sub_agent_name: m.name || "",
          sub_agent_display: m.name || "",
        });
      }
      continue;
    }

    if (m.role === "task_result") {
      // Persisted terminal result card (JSON payload written by the backend).
      let payload: unknown;
      try {
        payload = JSON.parse(m.content || "null");
      } catch {
        payload = null;
      }
      if (payload && typeof payload === "object" && (payload as { task_id?: number }).task_id) {
        result.push({
          id: `db-${m.id}`,
          role: "task_result",
          content: (payload as { title?: string }).title || "",
          task_result: payload as ChatMessage["task_result"],
        });
      } else {
        result.push({ id: `db-${m.id}`, role: m.role, content: m.content || "" });
      }
      continue;
    }

    if (m.reasoning_content && m.role === "assistant") {
      result.push({ id: `db-${m.id}-think`, role: "thinking", content: m.reasoning_content });
    }
    const base: ChatMessage = { id: `db-${m.id}`, role: m.role, content: m.content || "" };
    if (m.role === "user" && m.content && m.content.startsWith("[{")) {
      try {
        const blocks = JSON.parse(m.content);
        if (Array.isArray(blocks)) {
          const textBlock = blocks.find((b: { type: string }) => b.type === "text");
          const imageBlocks = blocks.filter((b: { type: string }) => b.type === "image_url");
          const visual = toolVisual(blocks);
          if (visual) {
            linkVisual(result, visual, m.has_images ? m.id : undefined);
            continue;
          }
          if (textBlock) base.content = textBlock.text || "";
          if (imageBlocks.length > 0) {
            const urls = imageBlocks.map((b: { image_url?: { url?: string } }) => b.image_url?.url || "");
            // If URLs were stripped by backend (lazy loading), mark for lazy fetch
            if (urls.every((u) => !u) && m.has_images) {
              base.lazy_images = true;
              base.db_message_id = m.id;
            } else {
              base.images = urls.filter((u) => u);
              if (base.images.length === 0 && m.has_images) {
                base.lazy_images = true;
                base.db_message_id = m.id;
              }
            }
          }
        }
      } catch {
        /* keep original content */
      }
    }
    // v0.9 — tool messages may carry list content (multimodal browser results).
    // Extract embedded images for inline rendering.
    if (m.role === "tool" && m.content && m.content.startsWith("[")) {
      try {
        const blocks = JSON.parse(m.content);
        if (Array.isArray(blocks)) {
          const textBlock = blocks.find((b: { type: string }) => b.type === "text");
          const imageBlocks = blocks.filter((b: { type: string }) => b.type === "image_url");
          if (textBlock) base.content = textBlock.text || "";
          if (imageBlocks.length > 0)
            base.images = imageBlocks.map((b: { image_url?: { url?: string } }) => b.image_url?.url || "");
        }
      } catch {
        /* keep original content */
      }
    }
    result.push(base);
    if (m.role === "user" && m.memory_references?.length) {
      result.push({
        id: `memory-references-${m.id}`, role: "memory_references", content: "",
        memory_references: m.memory_references.map(toMemoryReference),
      });
    }
  }

  return result;
}

function shallowStringArrayEqual(a?: string[], b?: string[]): boolean {
  if (a === b) return true;
  if (!a || !b || a.length !== b.length) return false;
  for (let i = 0; i < a.length; i += 1) {
    if (a[i] !== b[i]) return false;
  }
  return true;
}

function sameMessagePayload(a: ChatMessage, b: ChatMessage): boolean {
  if (a === b) return true;
  if (
    a.id !== b.id ||
    a.role !== b.role ||
    a.content !== b.content ||
    Boolean(a.isStreaming) !== Boolean(b.isStreaming) ||
    a.tool_call_id !== b.tool_call_id ||
    a.tool_name !== b.tool_name ||
    a.args_summary !== b.args_summary ||
    a.confirmed !== b.confirmed ||
    Boolean(a.lazy_images) !== Boolean(b.lazy_images) ||
    a.toolVisual?.messageId !== b.toolVisual?.messageId ||
    !shallowStringArrayEqual(a.toolVisual?.urls, b.toolVisual?.urls) ||
    a.db_message_id !== b.db_message_id ||
    a.sub_agent_id !== b.sub_agent_id ||
    a.sub_agent_error !== b.sub_agent_error ||
    a.sub_agent_elapsed !== b.sub_agent_elapsed ||
    a.sub_agent_tokens !== b.sub_agent_tokens ||
    a.sub_agent_iterations !== b.sub_agent_iterations ||
    a.sub_agent_task !== b.sub_agent_task ||
    a.sub_agent_model !== b.sub_agent_model ||
    !shallowStringArrayEqual(a.images, b.images)
  ) {
    return false;
  }
  if (a.stats || b.stats) {
    if (JSON.stringify(a.stats) !== JSON.stringify(b.stats)) return false;
  }
  if (a.memory_references || b.memory_references) {
    if (JSON.stringify(a.memory_references) !== JSON.stringify(b.memory_references)) return false;
  }
  if (a.task_result || b.task_result) {
    if (JSON.stringify(a.task_result) !== JSON.stringify(b.task_result)) return false;
  }
  if (a.origin || b.origin) {
    if (JSON.stringify(a.origin) !== JSON.stringify(b.origin)) return false;
  }
  return true;
}

/**
 * True only for a live SSE confirmation/question card that is still awaiting a
 * user decision. Historical `db-*` rows (which may roll off the top of the
 * 1000-row window) and already-resolved cards must never be re-appended to the
 * bottom of the conversation during a DB reload.
 */
export function isPendingLiveInteraction(m: ChatMessage): boolean {
  if (m.id.startsWith("db-")) return false;
  if (m.role === "tool_confirm") return m.confirmed === undefined;
  if (m.role === "user_input") return m.input_answer === undefined;
  return false;
}

/**
 * Reconcile authoritative DB messages against the current live message list
 * after a run ends (via `agent_end` or the background monitor).
 *
 * `dbMsgs` is always the ordered source of truth for persisted messages
 * (including when a >1000-row session slides its window forward and drops old
 * rows from the top). Never append stale `prev` items that fell off the window
 * or live-streamed duplicates whose persisted copies already exist in `dbMsgs`.
 */
export function reconcileMessagesAfterReload(
  dbMsgs: ChatMessage[],
  prev: ChatMessage[],
): ChatMessage[] {
  if (dbMsgs.length === 0 && prev.length > 0) {
    return prev.map((m) => (m.isStreaming ? { ...m, isStreaming: false } : m));
  }

  const prevById = new Map<string, ChatMessage>();
  for (const m of prev) {
    prevById.set(m.id, m);
  }

  // Reuse unchanged historical ChatMessage object references so React.memo
  // skips re-rendering past turns and preserves already lazy-loaded images.
  const stabilizedDb = dbMsgs.map((m) => {
    const existing = prevById.get(m.id);
    if (!existing) return m;
    const hydrated =
      m.lazy_images && !existing.lazy_images && existing.images?.length
        ? { ...m, images: existing.images, lazy_images: false }
        : m;
    return sameMessagePayload(existing, hydrated) ? existing : hydrated;
  });

  // Only inspect the tail after the last user turn for live-only ephemeral cards
  // (browser screenshots, errors, goal notices, in-flight task cards/results)
  // that are not persisted to the messages table.
  let prevLastUser = -1;
  for (let i = prev.length - 1; i >= 0; i -= 1) {
    if (prev[i].role === "user") {
      prevLastUser = i;
      break;
    }
  }
  const prevTail = prevLastUser >= 0 ? prev.slice(prevLastUser + 1) : prev;

  let dbLastUser = -1;
  for (let i = stabilizedDb.length - 1; i >= 0; i -= 1) {
    if (stabilizedDb[i].role === "user") {
      dbLastUser = i;
      break;
    }
  }
  const dbTail = dbLastUser >= 0 ? stabilizedDb.slice(dbLastUser + 1) : stabilizedDb;

  const dbConfirmIds = new Set(
    stabilizedDb.map((m) => m.confirm_id).filter((id): id is string => Boolean(id)),
  );
  const dbTailHasScreenshot = dbTail.some((m) => m.role === "screenshot");
  const dbTailHasCompress = dbTail.some((m) => m.role === "compress");
  const dbTaskResultKeys = new Set(
    stabilizedDb
      .filter((m) => m.role === "task_result" && m.task_result)
      .map((m) => `${m.task_result!.task_id}:${m.task_result!.run_id ?? ""}`),
  );

  const liveExtras: ChatMessage[] = [];
  const addedIds = new Set(stabilizedDb.map((m) => m.id));

  for (const m of prev) {
    if (
      isPendingLiveInteraction(m) &&
      (!m.confirm_id || !dbConfirmIds.has(m.confirm_id)) &&
      !addedIds.has(m.id)
    ) {
      liveExtras.push(m);
      addedIds.add(m.id);
    }
  }

  for (const m of prevTail) {
    if (m.id.startsWith("db-") || addedIds.has(m.id)) continue;
    if (m.role === "error") {
      const dup = dbTail.some((d) => d.role === "error" && d.content === m.content);
      if (!dup) {
        liveExtras.push(m);
        addedIds.add(m.id);
      }
      continue;
    }
    if (m.role === "screenshot" && m.id.startsWith("ss-") && m.images?.length && !dbTailHasScreenshot) {
      liveExtras.push(m);
      addedIds.add(m.id);
      continue;
    }
    if (m.role === "task_result" && m.task_result) {
      const key = `${m.task_result.task_id}:${m.task_result.run_id ?? ""}`;
      if (!dbTaskResultKeys.has(key)) {
        liveExtras.push(m);
        addedIds.add(m.id);
      }
      continue;
    }
    if (m.role === "task_card") {
      liveExtras.push(m);
      addedIds.add(m.id);
      continue;
    }
    if (m.role === "notice") {
      if (m.id.startsWith("cc-") && dbTailHasCompress) continue;
      liveExtras.push(m);
      addedIds.add(m.id);
    }
  }

  const next = liveExtras.length > 0 ? [...stabilizedDb, ...liveExtras] : stabilizedDb;
  if (next.length === prev.length && next.every((m, idx) => m === prev[idx])) {
    return prev;
  }
  return next;
}
