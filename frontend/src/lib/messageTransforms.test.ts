import { describe, expect, it } from "vitest";
import { SSEEvent } from "../api/events";
import { ChatMessage } from "../types/ChatMessage";
import { dbMessagesToChat, reconcileMessagesAfterReload, sseEventToMessages } from "./messageTransforms";

function resultCard(runId: number): ChatMessage {
  return {
    id: `result-${runId}`,
    role: "task_result",
    content: "生成报告",
    task_result: {
      task_id: 9,
      title: "生成报告",
      status: "done",
      run_id: runId,
    },
  };
}

function taskEvent(runId: number, summary: string): SSEEvent {
  return {
    type: "task_updated",
    timestamp: Date.now(),
    data: {
      task_id: 9,
      title: "生成报告",
      status: "done",
      run_id: runId,
      result_summary: summary,
    },
  } as SSEEvent;
}

describe("task result cards", () => {
  it("adds one card for each completion run", () => {
    const messages = [resultCard(101)];
    const updated = sseEventToMessages(taskEvent(202, "V2"), messages);

    expect(updated).toHaveLength(2);
    expect(updated[1].task_result?.run_id).toBe(202);
  });

  it("updates the matching run instead of duplicating it", () => {
    const messages = [resultCard(101), resultCard(202)];
    const updated = sseEventToMessages(taskEvent(202, "V2 verified"), messages);

    expect(updated).toHaveLength(2);
    expect(updated[1].task_result?.result_summary).toBe("V2 verified");
  });
});

describe("bash stream correlation", () => {
  const calls: ChatMessage[] = ["one", "two"].map((id) => ({
    id: `tc-${id}`, role: "tool_call", tool_call_id: id,
    content: JSON.stringify({ name: "bash", arguments: {} }),
  }));
  it("routes chunks to the matching call instead of the most recent bash", () => {
    const updated = sseEventToMessages({ type: "bash_output", timestamp: 0, data: { text: "first", tool_call_id: "one" } }, calls);
    expect(updated[0].bashStream).toBe("first");
    expect(updated[1].bashStream).toBeUndefined();
    expect(calls[0].bashStream).toBeUndefined();
  });
  it("does not route an unknown call to a different terminal", () => {
    const updated = sseEventToMessages({ type: "bash_output", timestamp: 0, data: { text: "lost", tool_call_id: "missing" } }, calls);
    expect(updated.every((call) => !call.bashStream)).toBe(true);
  });
});

describe("memory reference cards", () => {
  it("shows only nonempty receipts and deduplicates by user anchor", () => {
    const event = (keys: string[]): SSEEvent => ({
      type: "memory_references", timestamp: 0, data: { anchor_id: 42, keys },
    });
    expect(sseEventToMessages(event([]), [])).toEqual([]);
    const turn: ChatMessage[] = [{ id: "db-42", role: "user", content: "fix backend" }];
    const cards = sseEventToMessages(event(["python-backend"]), turn);
    expect(cards.slice(1)).toMatchObject([{
      id: "memory-references-42", role: "memory_references",
      // Bare keys from the SSE payload are normalised to reference objects.
      memory_references: [{ key: "python-backend" }],
    }]);
    expect(sseEventToMessages(event(["python-backend"]), cards)).toBe(cards);
  });

  it("inserts a late receipt after its user turn, not inside streaming thinking", () => {
    const event: SSEEvent = {
      type: "memory_references", timestamp: 0, data: { anchor_id: 42, keys: ["python-backend"] },
    };
    const streaming: ChatMessage[] = [
      { id: "db-42", role: "user", content: "fix backend" },
      { id: "t-1", role: "thinking", content: "The" },
    ];
    const result = sseEventToMessages(event, streaming);
    expect(result.map((m) => m.role)).toEqual(["user", "memory_references", "thinking"]);
    expect(result[2]).toBe(streaming[1]);
  });

  it("attaches a receipt to the optimistic user turn while streaming", () => {
    // During streaming the user turn has a local `u-<ts>` id, so the DB anchor
    // cannot be matched by id. The card must still appear instead of waiting
    // for the post-run reload.
    const event: SSEEvent = {
      type: "memory_references", timestamp: 0, data: { anchor_id: 42, keys: ["python-backend"] },
    };
    const streaming: ChatMessage[] = [
      { id: "u-1732000000000", role: "user", content: "fix backend" },
      { id: "s-1", role: "assistant", content: "thinking…", isStreaming: true },
    ];
    const result = sseEventToMessages(event, streaming);
    expect(result.map((m) => m.role)).toEqual(["user", "memory_references", "assistant"]);
    expect(result[1]).toMatchObject({
      id: "memory-references-42", memory_references: [{ key: "python-backend" }],
    });
  });

  it("drops a receipt whose user turn is no longer in view", () => {
    const event: SSEEvent = {
      type: "memory_references", timestamp: 0, data: { anchor_id: 99, keys: ["python-backend"] },
    };
    const messages: ChatMessage[] = [{ id: "db-42", role: "user", content: "fix backend" }];
    expect(sseEventToMessages(event, messages)).toBe(messages);
  });
});


it("restores a memory card immediately after its user turn", () => {
  const messages = dbMessagesToChat([
    { id: 42, sequence: 1, role: "user", content: "fix backend", created_at: null, memory_references: ["backend"] },
    { id: 43, sequence: 2, role: "assistant", content: "ok", created_at: null },
  ]);
  expect(messages.map((m) => m.role)).toEqual(["user", "memory_references", "assistant"]);
  expect(messages[1]).toMatchObject({
    id: "memory-references-42", memory_references: [{ key: "backend" }],
  });
});

describe("interactive card origin & recommended", () => {
  const origin = { agent_name: "coder", display_name: "代码专家", sub_agent_id: "coder_abc" };

  it("labels a confirm card bubbled from a sub-agent", () => {
    const ev: SSEEvent = {
      type: "tool_confirm_request",
      timestamp: Date.now(),
      data: { confirm_id: "c1", tool_name: "bash", args_summary: "{\"command\":\"ls\"}", origin },
    };
    const out = sseEventToMessages(ev, []);
    expect(out).toHaveLength(1);
    expect(out[0]).toMatchObject({ role: "tool_confirm", confirm_id: "c1", origin });
  });

  it("omits origin for main-agent cards", () => {
    const ev: SSEEvent = {
      type: "tool_confirm_request",
      timestamp: Date.now(),
      data: { confirm_id: "c2", tool_name: "bash", args_summary: "{}" },
    };
    const out = sseEventToMessages(ev, []);
    expect(out[0].origin).toBeUndefined();
  });

  it("forwards recommended and header on question cards", () => {
    const ev: SSEEvent = {
      type: "user_input_request",
      timestamp: Date.now(),
      data: { input_id: "i1", question: "Which?", options: ["A", "B"], recommended: "B", header: "策略", origin },
    };
    const out = sseEventToMessages(ev, []);
    expect(out[0]).toMatchObject({
      role: "user_input",
      input_recommended: "B",
      input_header: "策略",
      origin,
    });
  });

  it("drops a recommended value that is not among the options", () => {
    const ev: SSEEvent = {
      type: "user_input_request",
      timestamp: Date.now(),
      data: { input_id: "i2", question: "Which?", options: ["A", "B"], recommended: "Z" },
    };
    const out = sseEventToMessages(ev, []);
    expect(out[0].input_recommended).toBeUndefined();
  });

  it("restores origin from a persisted tool_confirm row", () => {
    const out = dbMessagesToChat([
      {
        id: 7,
        role: "tool_confirm",
        content: JSON.stringify({ args_summary: "{}", status: "approved", origin }),
        name: "write",
        tool_call_id: "c9",
        sequence: 1,
        created_at: "",
        branch_id: "main",
      } as never,
    ]);
    expect(out[0]).toMatchObject({ role: "tool_confirm", confirmed: true, origin });
  });
});

describe("text_done finalises one bubble per segment", () => {
  const delta = (text: string): SSEEvent => ({ type: "text_delta", timestamp: Date.now(), data: { text } }) as SSEEvent;
  const toolCall = (id: string): SSEEvent =>
    ({ type: "tool_call", timestamp: Date.now(), data: { id: id, name: "generate_image", arguments: {} } }) as SSEEvent;
  const done = (text: string): SSEEvent => ({ type: "text_done", timestamp: Date.now(), data: { text } }) as SSEEvent;

  it("finalises only the last streaming bubble, with its own text", () => {
    // ACP turn: text → tool card → text, then one text_done per segment.
    let msgs = sseEventToMessages(delta("正在调用图像生成子 Agent"), []);
    msgs = sseEventToMessages(toolCall("t1"), msgs);
    msgs = sseEventToMessages(delta("地球图片已生成"), msgs);
    msgs = sseEventToMessages(done("地球图片已生成"), msgs);

    const assistant = msgs.filter((m) => m.role === "assistant");
    expect(assistant.map((m) => m.content)).toEqual(["正在调用图像生成子 Agent", "地球图片已生成"]);
    // Each bubble is closed by *its own* text_done; this one only closed the last.
    expect(assistant[0].isStreaming).toBe(true);
    expect(assistant[1].isStreaming).toBe(false);
  });

  it("does not overwrite an earlier bubble with a later segment's text", () => {
    // Regression: the whole-turn text_done used to be applied to *every* open
    // bubble, so a reply split by a tool card rendered the full text twice.
    let msgs = sseEventToMessages(delta("A"), []);
    msgs = sseEventToMessages(toolCall("t1"), msgs);
    msgs = sseEventToMessages(delta("B"), msgs);
    msgs = sseEventToMessages(done("A\n\nB"), msgs);

    const assistant = msgs.filter((m) => m.role === "assistant");
    expect(assistant[0].content).toBe("A");
    expect(assistant[1].content).toBe("A\n\nB");
  });

  it("keeps streamed content when text_done is empty", () => {
    let msgs = sseEventToMessages(delta("hello"), []);
    msgs = sseEventToMessages(done(""), msgs);
    expect(msgs[0].content).toBe("hello");
    expect(msgs[0].isStreaming).toBe(false);
  });

  it("is a no-op without an open bubble", () => {
    const msgs = sseEventToMessages(done("x"), []);
    expect(msgs).toEqual([]);
  });
});

describe("ACP bridge rows reload into tool cards", () => {
  // Rows exactly as core/acp/conversation.py persists a turn: one assistant row per
  // text segment (declaring the call(s) made right after it), then one role=tool row
  // per call. Regression for "tool calls visible while streaming, gone after reload".
  const rows = [
    { id: 1, role: "assistant", content: "Subscription endpoints are deprecated.", tool_calls: JSON.stringify([{ id: "c1", type: "function", function: { name: "read:File", arguments: "{\"AbsolutePath\":\"/x/SKILL.md\"}" } }]), sequence: 1, created_at: "", branch_id: "main" },
    { id: 2, role: "tool", content: "guide body", tool_call_id: "c1", name: "read:File", sequence: 2, created_at: "", branch_id: "main" },
    { id: 3, role: "assistant", content: "", tool_calls: JSON.stringify([{ id: "c2", type: "function", function: { name: "search:search", arguments: "{\"query\":\"quota\"}" } }]), sequence: 3, created_at: "", branch_id: "main" },
    { id: 4, role: "assistant", content: "", tool_calls: JSON.stringify([{ id: "c3", type: "function", function: { name: "search:search", arguments: "{\"query\":\"limit\"}" } }]), sequence: 4, created_at: "", branch_id: "main" },
    { id: 5, role: "tool", content: "3 images / hour", tool_call_id: "c2", name: "search:search", sequence: 5, created_at: "", branch_id: "main" },
    { id: 6, role: "tool", content: "nothing found", tool_call_id: "c3", name: "search:search", sequence: 6, created_at: "", branch_id: "main" },
    { id: 7, role: "assistant", content: "每小时 3 张。", sequence: 7, created_at: "", branch_id: "main" },
  ];
  const shape = (ms: ChatMessage[]) =>
    ms
      .filter((m) => ["assistant", "tool_call", "tool_result"].includes(m.role))
      .map((m) => `${m.role}${m.tool_call_id ? `:${m.tool_call_id}` : ""}`);

  it("rebuilds every tool card and result, without empty assistant bubbles", () => {
    const out = dbMessagesToChat(rows as never);
    expect(shape(out)).toEqual([
      "assistant",
      "tool_call:c1", "tool_result:c1",
      // Concurrent calls pair card+result on reload (the live stream shows both
      // cards first) — same as run_agent's rows; every card and result survives.
      "tool_call:c2", "tool_result:c2",
      "tool_call:c3", "tool_result:c3",
      "assistant",
    ]);
    const c2 = out.find((m) => m.role === "tool_call" && m.tool_call_id === "c2")!;
    expect(JSON.parse(c2.content!)).toMatchObject({ name: "search:search", arguments: { query: "quota" } });
    expect(out.find((m) => m.role === "tool_result" && m.tool_call_id === "c2")!.content).toBe("3 images / hour");
    expect(out.filter((m) => m.role === "assistant").every((m) => m.content)).toBe(true);
  });

  it("returns the original messages reference for unhandled SSE events", () => {
    const initial: ChatMessage[] = [{ id: "u-1", role: "user", content: "hi" }];
    for (const type of ["agent_start", "iteration_start", "iteration_end", "doc_op_delta", "goal_updated"]) {
      const next = sseEventToMessages({ type, data: {}, timestamp: 1 }, initial);
      expect(next).toBe(initial);
    }
  });
});

describe("thinking_delta streaming lifecycle", () => {
  it("marks thinking as streaming while receiving deltas and finalizes it on text or tool_call", () => {
    let msgs = sseEventToMessages({ type: "thinking_delta", data: { text: "Step 1 " }, timestamp: 1 }, []);
    expect(msgs[0].role).toBe("thinking");
    expect(msgs[0].isStreaming).toBe(true);

    msgs = sseEventToMessages({ type: "thinking_delta", data: { text: "Step 2" }, timestamp: 2 }, msgs);
    expect(msgs).toHaveLength(1);
    expect(msgs[0].content).toBe("Step 1 Step 2");
    expect(msgs[0].isStreaming).toBe(true);

    // text_done without text_delta must finalize thinking without overwriting its content
    const afterDone = sseEventToMessages({ type: "text_done", data: { text: "answer" }, timestamp: 3 }, msgs);
    expect(afterDone[0].content).toBe("Step 1 Step 2");
    expect(afterDone[0].isStreaming).toBe(false);

    // text_delta also finalizes thinking
    const afterText = sseEventToMessages({ type: "text_delta", data: { text: "Hi" }, timestamp: 3 }, msgs);
    expect(afterText[0].isStreaming).toBe(false);
    expect(afterText[1].role).toBe("assistant");
    expect(afterText[1].isStreaming).toBe(true);

    // tool_call also finalizes thinking
    const afterTool = sseEventToMessages(
      { type: "tool_call", data: { id: "c1", name: "read", arguments: {} }, timestamp: 3 },
      msgs,
    );
    expect(afterTool[0].isStreaming).toBe(false);
  });
});

describe("reconcileMessagesAfterReload", () => {
  it("does not splice evicted sliding-window history or live duplicates onto the bottom", () => {
    // Regression: when a >1000-row session finishes a turn, older rows roll off
    // the top of GET /messages?limit=1000 so dbTotal < prevTotal. Previously the
    // fallback appended every prev message whose id was missing from dbMsgs —
    // teleporting ancient dropped rows + headless live duplicates to the end.
    const keptOldUser: ChatMessage = { id: "db-104", role: "user", content: "earlier turn" };
    const keptOldStats: ChatMessage = {
      id: "db-105", role: "stats", content: "",
      stats: { elapsed: 133, model: "glm-5.3-flash", tokens: 322195, iterations: 2 },
    };
    const currentUser: ChatMessage = { id: "db-106", role: "user", content: "重新pipinstall-e构建打包" };

    const prev: ChatMessage[] = [
      // Ancient rows that will fall off the top of the 1000-row window
      { id: "db-100", role: "stats", content: "", stats: { elapsed: 2397.9, model: "glm-5.3-flash", tokens: 154716, iterations: 18 } },
      { id: "db-101", role: "user", content: "你可以用7897端口进行下载安装" },
      { id: "db-102-text", role: "assistant", content: "好的，使用本地代理重新打包：" },
      { id: "db-103", role: "tool_result", tool_call_id: "old-c1", content: "x".repeat(5000) },
      keptOldUser,
      keptOldStats,
      currentUser,
      // Live SSE items from the just-finished turn
      { id: "s-1", role: "assistant", content: "收到，执行完整流程：" },
      { id: "tc-new1", role: "tool_call", tool_call_id: "new1", content: JSON.stringify({ name: "bash", arguments: { command: "build" } }) },
      { id: "tr-new1", role: "tool_result", tool_call_id: "new1", content: "ok" },
      { id: "s-2", role: "assistant", content: "✅ 完整流程一次通过" },
      { id: "stats-1", role: "stats", content: "", stats: { elapsed: 128.6, model: "glm-5.3-flash", tokens: 324147, iterations: 2 } },
    ];

    const dbMsgs: ChatMessage[] = [
      { ...keptOldUser },
      { ...keptOldStats, stats: { ...keptOldStats.stats! } },
      { ...currentUser },
      { id: "db-107-think", role: "thinking", content: "思考过程 19 字" },
      { id: "db-107-text", role: "assistant", content: "收到，执行完整流程：" },
      { id: "db-108-tc", role: "tool_call", tool_call_id: "new1", content: JSON.stringify({ name: "bash", arguments: { command: "build" } }) },
      { id: "db-108", role: "tool_result", tool_call_id: "new1", content: "ok" },
      { id: "db-109-think", role: "thinking", content: "思考过程 19 字" },
      { id: "db-109-text", role: "assistant", content: "✅ 完整流程一次通过" },
      { id: "db-110", role: "stats", content: "", stats: { elapsed: 128.6, model: "glm-5.3-flash", tokens: 324147, iterations: 2 } },
    ];

    const merged = reconcileMessagesAfterReload(dbMsgs, prev);
    expect(merged.map((m) => m.id)).toEqual(dbMsgs.map((m) => m.id));
    // Unchanged historical messages reuse their exact object references for React.memo
    expect(merged[0]).toBe(keptOldUser);
    expect(merged[1]).toBe(keptOldStats);
    expect(merged[2]).toBe(currentUser);
  });

  it("returns the exact prev array reference when nothing changed", () => {
    const prev: ChatMessage[] = [
      { id: "db-1", role: "user", content: "hi" },
      { id: "db-2", role: "assistant", content: "hello" },
    ];
    const dbMsgs: ChatMessage[] = [
      { id: "db-1", role: "user", content: "hi" },
      { id: "db-2", role: "assistant", content: "hello" },
    ];
    expect(reconcileMessagesAfterReload(dbMsgs, prev)).toBe(prev);
  });

  it("hydrates stripped lazy images from already-loaded prev messages", () => {
    const prev: ChatMessage[] = [
      { id: "db-10", role: "user", content: "look", images: ["data:image/png;base64,AAA"], lazy_images: false, db_message_id: 10 },
      { id: "s-1", role: "assistant", content: "nice" },
    ];
    const dbMsgs: ChatMessage[] = [
      { id: "db-10", role: "user", content: "look", lazy_images: true, db_message_id: 10 },
      { id: "db-11", role: "assistant", content: "nice" },
    ];
    const merged = reconcileMessagesAfterReload(dbMsgs, prev);
    expect(merged[0]).toBe(prev[0]);
    expect(merged[0].images).toEqual(["data:image/png;base64,AAA"]);
    expect(merged[0].lazy_images).toBe(false);
  });

  it("preserves live-only error and browser screenshot from the latest turn only", () => {
    const prev: ChatMessage[] = [
      { id: "db-1", role: "user", content: "turn 1" },
      { id: "e-old", role: "error", content: "stale error from turn 1" },
      { id: "db-2", role: "user", content: "turn 2" },
      { id: "ss-live", role: "screenshot", content: "", images: ["data:image/png;base64,BBB"] },
      { id: "e-new", role: "error", content: "provider timeout" },
      { id: "retry-1", role: "retry", content: "" },
    ];
    const dbMsgs: ChatMessage[] = [
      { id: "db-1", role: "user", content: "turn 1" },
      { id: "db-2", role: "user", content: "turn 2" },
    ];
    const merged = reconcileMessagesAfterReload(dbMsgs, prev);
    expect(merged.map((m) => m.id)).toEqual(["db-1", "db-2", "ss-live", "e-new"]);
  });

  it("does not duplicate live screenshot when DB already persisted one for the latest turn", () => {
    const prev: ChatMessage[] = [
      { id: "db-2", role: "user", content: "draw a cat" },
      { id: "ss-live", role: "screenshot", content: "", images: ["data:image/png;base64,CAT"] },
    ];
    const dbMsgs: ChatMessage[] = [
      { id: "db-2", role: "user", content: "draw a cat" },
      { id: "db-3", role: "screenshot", content: "", lazy_images: true, db_message_id: 3 },
    ];
    const merged = reconcileMessagesAfterReload(dbMsgs, prev);
    expect(merged.map((m) => m.id)).toEqual(["db-2", "db-3"]);
  });

  it("preserves pending interactive cards and unpersisted task results without duplicating persisted ones", () => {
    const prev: ChatMessage[] = [
      { id: "db-1", role: "user", content: "run task" },
      { id: "cf-1", role: "tool_confirm", content: "", confirm_id: "c1", tool_name: "bash" },
      { id: "tr-card", role: "task_result", content: "done", task_result: { task_id: 7, title: "t", status: "done", run_id: 99 } },
    ];
    const dbMsgs: ChatMessage[] = [
      { id: "db-1", role: "user", content: "run task" },
    ];
    const merged = reconcileMessagesAfterReload(dbMsgs, prev);
    expect(merged.map((m) => m.id)).toEqual(["db-1", "cf-1", "tr-card"]);

    const dbWithBoth: ChatMessage[] = [
      { id: "db-1", role: "user", content: "run task" },
      { id: "db-2", role: "tool_confirm", content: "", confirm_id: "c1", tool_name: "bash", confirmed: true },
      { id: "db-3", role: "task_result", content: "done", task_result: { task_id: 7, title: "t", status: "done", run_id: 99 } },
    ];
    const merged2 = reconcileMessagesAfterReload(dbWithBoth, prev);
    expect(merged2.map((m) => m.id)).toEqual(["db-1", "db-2", "db-3"]);
  });

  it("never resurrects evicted historical db-* tool_confirm or resolved confirmation cards at the bottom", () => {
    const prev: ChatMessage[] = [
      // Historical tool_confirm rows that rolled off the top of the 1000-row window
      { id: "db-50", role: "tool_confirm", content: "", confirm_id: "old-c1", tool_name: "bash", confirmed: true },
      { id: "db-51", role: "tool_confirm", content: "", confirm_id: "old-c2", tool_name: "bash" },
      { id: "db-100", role: "user", content: "重新pipinstall-e构建打包" },
      // Already-resolved live confirmation from this turn whose row was not returned
      { id: "cf-resolved", role: "tool_confirm", content: "", confirm_id: "c-res", tool_name: "bash", confirmed: true },
      { id: "in-answered", role: "user_input", content: "q?", confirm_id: "i-res", input_answer: "yes" },
      { id: "s-1", role: "assistant", content: "完成" },
    ];
    const dbMsgs: ChatMessage[] = [
      { id: "db-100", role: "user", content: "重新pipinstall-e构建打包" },
      { id: "db-101", role: "assistant", content: "完成" },
      { id: "db-102", role: "stats", content: "", stats: { elapsed: 130.1, model: "glm-5.3-flash", tokens: 326988, iterations: 2 } },
    ];
    const merged = reconcileMessagesAfterReload(dbMsgs, prev);
    expect(merged.map((m) => m.id)).toEqual(["db-100", "db-101", "db-102"]);
  });

  it("keeps finalized prev messages if DB reload returns unexpectedly empty", () => {
    const prev: ChatMessage[] = [
      { id: "u-1", role: "user", content: "hi" },
      { id: "s-1", role: "assistant", content: "partial", isStreaming: true },
    ];
    const merged = reconcileMessagesAfterReload([], prev);
    expect(merged).toHaveLength(2);
    expect(merged[1].isStreaming).toBe(false);
  });
});

it("hides only legacy tool-image envelopes, keeping real user attachments", () => {
  const marker = "Visual output returned by tool `macos_capture`. Inspect it directly.";
  const row = (id: number, text: string) => ({
    id, sequence: id, created_at: null, role: "user", has_images: true,
    content: JSON.stringify([{ type: "text", text }, { type: "image_url", image_url: { url: "" } }]),
  });
  const messages = dbMessagesToChat([row(1, marker), row(2, "看看截图"), { ...row(3, marker), content: marker }]);
  expect(messages.map(m => m.content)).toEqual(["看看截图", marker]);
  expect(messages[0].lazy_images).toBe(true);
});

it("links a read image to its exact call live and after reload, never to a text read", () => {
  const content = [
    { type: "text", text: "Visual output returned by tool `read`. Inspect it directly.", visual_call_id: "img" },
    { type: "image_url", image_url: { url: "data:image/png;base64,AAAA" } },
  ];
  const rows = ["img", "text"].map((id, i) => ({ id: i + 1, sequence: i + 1, created_at: null,
    role: "tool", name: "read", content: "ok", tool_call_id: id }));
  const live = sseEventToMessages({type: "message_created", timestamp: 1,
    data: { message: { internal: true, role: "user", content } } }, dbMessagesToChat(rows));
  expect(live[0].toolVisual?.urls).toEqual(["data:image/png;base64,AAAA"]);
  expect(live[1].toolVisual).toBeUndefined();
  const history = dbMessagesToChat([...rows, { id: 3, sequence: 3, created_at: null, role: "user",
    content: JSON.stringify([content[0], { type: "image_url", image_url: { url: "" } }]), has_images: true }]);
  expect(history).toHaveLength(2);
  expect(history[0].toolVisual).toEqual({ messageId: 3 });
  expect(history[1].toolVisual).toBeUndefined();
});
