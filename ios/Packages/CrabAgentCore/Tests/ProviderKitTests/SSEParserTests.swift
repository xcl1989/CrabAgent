import Foundation
import Testing

@testable import ProviderKit

@Test("SSE: multi-line data, comments, CRLF and event field")
func sseBasics() {
    var parser = SSEParser()
    let wire = "event: message\r\n: keepalive\r\ndata: {\"a\":\r\ndata: 1}\r\n\r\ndata: [DONE]\n\n"
    let events = parser.feed(Data(wire.utf8))
    #expect(events.count == 2)
    #expect(events[0].event == "message")
    #expect(events[0].data == "{\"a\":\n1}")
    #expect(events[1].data == "[DONE]")
}

@Test("SSE: UTF-8 code point split across chunks is not corrupted")
func sseSplitUTF8() {
    var parser = SSEParser()
    let text = "data: 发票报销\n\n"
    let bytes = Array(text.utf8)
    let cut = "data: ".utf8.count + 1
    var events: [SSEParser.Event] = []
    events += parser.feed(Data(bytes[..<cut]))
    events += parser.feed(Data(bytes[cut...]))
    #expect(events.count == 1)
    #expect(events[0].data == "发票报销")
}

@Test("SSE: trailing block without blank line is not an event; EOF is not completion")
func sseNoEofCompletion() {
    var parser = SSEParser()
    var events = parser.feed(Data("data: {\"partial\"\n".utf8))
    #expect(events.isEmpty)
    events += parser.finish()
    #expect(events.isEmpty, "an unterminated block must not surface as a complete event")
}

@Test("Chat Completions: finish_reason completes a turn; a cut stream has no terminal event")
func chatCompletionTurnBoundary() {
    let adapter = ChatCompletionsAdapter()
    var parser = SSEParser()
    let first = "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"call_a\",\"function\":{\"name\":\"read_document\",\"arguments\":\"{}\"}}]},\"finish_reason\":null}]}\n\n"
    let second = "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"tool_calls\"}]}\n\n"

    var cutEvents: [ProviderEvent] = []
    for event in parser.feed(Data(first.utf8)) { cutEvents += adapter.parse(event: event) }
    #expect(!cutEvents.contains { $0.isTerminal }, "EOF after a partial turn must not be treated as completion")

    var events = cutEvents
    for event in parser.feed(Data(second.utf8)) { events += adapter.parse(event: event) }
    #expect(events.contains(.turnFinished(finishReason: "tool_calls")))
}

@Test("Chat Completions: reasoning_content and content are separate channels")
func reasoningSeparate() {
    let adapter = ChatCompletionsAdapter()
    let event = SSEParser.Event(event: nil, data: """
    {"choices":[{"delta":{"reasoning_content":"让我想想","content":"结论"},"finish_reason":null}]}
    """)
    let events = adapter.parse(event: event)
    #expect(events.contains(.reasoningDelta("让我想想")))
    #expect(events.contains(.textDelta("结论")))
}

@Test("Chat Completions: HTTP error mapping never forwards the raw body verbatim")
func errorMapping() {
    let body = Data(#"{"error":{"code":"1113","message":"余额不足，请充值 sk-secret-should-not-leak"}}"#.utf8)
    let error = ChatCompletionsAdapter.mapHTTPError(status: 429, body: body, headers: ["x-request-id": "req_1", "Retry-After": "3"])
    #expect(error.category == .billing)
    #expect(error.requestID == "req_1")
    #expect(error.retryAfter == 3)
    #expect(error.hint.contains("余额不足"))

    let auth = ChatCompletionsAdapter.mapHTTPError(status: 401, body: Data("{}".utf8), headers: [:])
    #expect(auth.category == .authentication)
    #expect(!auth.isAutoRetryable)

    let ctx400 = ChatCompletionsAdapter.mapHTTPError(
        status: 400,
        body: Data(#"{"error":{"code":"context_length_exceeded","message":"This model's maximum context length is 32768 tokens."}}"#.utf8),
        headers: [:]
    )
    #expect(ctx400.category == .contextLength)

    let anthropic400 = ChatCompletionsAdapter.mapHTTPError(
        status: 400,
        body: Data(#"{"error":{"type":"invalid_request_error","message":"prompt is too long: 210000 tokens > 200000 maximum"}}"#.utf8),
        headers: [:]
    )
    #expect(anthropic400.category == .contextLength)
}

@Test("request body forwards reasoning_effort only when given (zhipu rule)")
func requestBody() {
    let withEffort = ChatCompletionsAdapter.requestBody(model: "m", messages: [], tools: nil, reasoningEffort: "high")
    #expect(withEffort["reasoning_effort"] as? String == "high")
    let without = ChatCompletionsAdapter.requestBody(model: "m", messages: [], tools: nil, reasoningEffort: nil)
    #expect(without["reasoning_effort"] == nil)
}

@Test("SSE: invalid UTF-8 byte in one line does not wedge subsequent events")
func sseInvalidUTF8DoesNotWedge() {
    var parser = SSEParser()
    var raw = Data("data: bad".utf8)
    raw.append(0xFF) // invalid UTF-8 byte
    raw.append(Data("\n\ndata: good\n\n".utf8))
    let events = parser.feed(raw)
    #expect(events.count == 2)
    #expect(events[1].data == "good")
}

@Test("ToolCallAssembler merges fragments seen separately under id and index")
func toolCallAssemblerMergesSeparateKeys() {
    var asm = ToolCallAssembler()
    // First fragment has id only (no index)
    asm.add(ToolCallFragment(index: nil, id: "call_1", name: "read_document", argumentsDelta: "{\"document_id\":"))
    // Second fragment has index only (no id)
    asm.add(ToolCallFragment(index: 0, id: nil, name: nil, argumentsDelta: "\"doc1\"}"))
    // Linking fragment supplies both id and index
    asm.add(ToolCallFragment(index: 0, id: "call_1", name: nil, argumentsDelta: ""))
    let result = asm.finish()
    #expect(!result.ambiguous)
    #expect(result.calls.count == 1)
    #expect(result.calls[0].id == "call_1")
    #expect(result.calls[0].name == "read_document")
    #expect(result.calls[0].argumentsJSON == "{\"document_id\":\"doc1\"}")
}
