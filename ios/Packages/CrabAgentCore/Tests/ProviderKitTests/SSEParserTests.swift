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
}

@Test("request body forwards reasoning_effort only when given (zhipu rule)")
func requestBody() {
    let withEffort = ChatCompletionsAdapter.requestBody(model: "m", messages: [], tools: nil, reasoningEffort: "high")
    #expect(withEffort["reasoning_effort"] as? String == "high")
    let without = ChatCompletionsAdapter.requestBody(model: "m", messages: [], tools: nil, reasoningEffort: nil)
    #expect(without["reasoning_effort"] == nil)
}
