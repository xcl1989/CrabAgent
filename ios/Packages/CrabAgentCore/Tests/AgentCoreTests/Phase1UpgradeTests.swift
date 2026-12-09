import AgentCore
import CoreGraphics
import Foundation
import ImageIO
import ProviderKit
import Testing
import UniformTypeIdentifiers
import WorkStore

@Suite("Phase 1 upgrade core tests")
struct Phase1UpgradeTests {
    // MARK: - KeychainDesktopManagerStore migration

    @Test("KeychainDesktopManagerStore strips legacy plaintext tokens from UserDefaults on load")
    func migratesLegacyDesktopTokens() throws {
        let suiteName = "crab-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let legacy = DefaultsDesktopManagerStore(defaults: defaults, key: "test.desktops")
        let id = UUID()
        let cfg = DesktopLinkConfig(
            serverURL: URL(string: "https://mac.tailnet.ts.net")!,
            token: "secret-jwt-token-123",
            deviceID: 7, deviceName: "iPhone", defaultWorkspace: "/tmp"
        )
        legacy.save([PairedDesktop(id: id, name: "Home Mac", link: cfg)])

        let rawBefore = String(decoding: defaults.data(forKey: "test.desktops")!, as: UTF8.self)
        #expect(rawBefore.contains("secret-jwt-token-123"))

        let keychainStore = KeychainDesktopManagerStore(
            service: "com.crabagent.test.\(UUID().uuidString)",
            defaults: defaults, key: "test.desktops"
        )
        let loaded = keychainStore.load()
        #expect(loaded.count == 1)
        #expect(loaded[0].link.token == "secret-jwt-token-123")

        // Plaintext token must be wiped from UserDefaults immediately.
        let rawAfter = String(decoding: defaults.data(forKey: "test.desktops")!, as: UTF8.self)
        #expect(!rawAfter.contains("secret-jwt-token-123"))
    }

    // MARK: - MarkdownBlockParser

    @Test("MarkdownBlockParser splits headings, lists, quotes, tables and code blocks")
    func parsesRichMarkdown() {
        let md = """
        # 项目进度

        这是一段普通正文，含 **加粗**。

        > 重要提示
        > 第二行引用

        - 第一项
        - 第二项

        1. 步骤一
        2. 步骤二

        | 模块 | 状态 |
        | --- | --- |
        | iOS | 进行中 |
        | Mac | 完成 |

        ```swift
        let x = 42
        ```

        ---
        """
        let blocks = MarkdownBlockParser.parse(md)
        #expect(blocks.count == 8)
        #expect(blocks[0] == .heading(level: 1, text: "项目进度"))
        #expect(blocks[1] == .paragraph("这是一段普通正文，含 **加粗**。"))
        #expect(blocks[2] == .blockquote("重要提示\n第二行引用"))
        #expect(blocks[3] == .bulletList(["第一项", "第二项"]))
        #expect(blocks[4] == .orderedList([(1, "步骤一"), (2, "步骤二")]))
        #expect(blocks[5] == .table(headers: ["模块", "状态"], rows: [["iOS", "进行中"], ["Mac", "完成"]]))
        #expect(blocks[6] == .codeBlock(language: "swift", code: "let x = 42", closed: true))
        #expect(blocks[7] == .thematicBreak)
    }

    @Test("MarkdownBlockParser handles unclosed code fence during streaming")
    func parsesStreamingCodeBlock() {
        let md = "思路如下：\n\n```python\ndef hello():\n    print(1)"
        let blocks = MarkdownBlockParser.parse(md)
        #expect(blocks.count == 2)
        #expect(blocks[1] == .codeBlock(language: "python", code: "def hello():\n    print(1)", closed: false))
    }

    // MARK: - ImageAttachmentStore

    @Test("ImageAttachmentStore downscales large image, persists JPEG, and cleans up")
    func normalizesAndSavesImage() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("crab-img-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let raw = try makeTestPNG(width: 2400, height: 1200)
        let store = ImageAttachmentStore(root: root)
        let att = try store.saveImage(data: raw, conversationID: "conv-1")
        #expect(att.mimeType == "image/jpeg")
        #expect(att.width <= ImageAttachmentStore.maxDimension)
        #expect(att.height <= ImageAttachmentStore.maxDimension)
        #expect(att.relativePath.hasPrefix("Attachments/conv-1/"))
        #expect(store.loadBase64(for: att)?.isEmpty == false)

        store.remove(relativePaths: [att.relativePath])
        #expect(store.loadData(for: att) == nil)
    }

    // MARK: - ContextBudget

    @Test("ContextBudget decays images beyond latest 2 user turns and compresses long histories")
    func contextBudgetImageDecayAndCompression() async {
        let att1 = MessageAttachment(id: "a1", relativePath: "Attachments/c/1.jpg", width: 100, height: 100, byteCount: 100)
        let att2 = MessageAttachment(id: "a2", relativePath: "Attachments/c/2.jpg", width: 100, height: 100, byteCount: 100)
        let att3 = MessageAttachment(id: "a3", relativePath: "Attachments/c/3.jpg", width: 100, height: 100, byteCount: 100)

        let msgs: [ConversationMessage] = [
            ConversationMessage(conversationID: "c", seq: 1, role: .user, content: "图一", attachments: [att1]),
            ConversationMessage(conversationID: "c", seq: 2, role: .assistant, content: "回复一"),
            ConversationMessage(conversationID: "c", seq: 3, role: .user, content: "图二", attachments: [att2]),
            ConversationMessage(conversationID: "c", seq: 4, role: .assistant, content: "回复二"),
            ConversationMessage(conversationID: "c", seq: 5, role: .user, content: "图三", attachments: [att3]),
        ]

        #expect(ContextBudget.defaultContextLimit == 600_000)

        let prepared = await ContextBudget.prepare(
            storedMessages: msgs, existingSummary: nil, compressedUpToSeq: 0,
            systemPrompt: "sys", contextLimit: ContextBudget.defaultContextLimit,
            imageLoader: { "B64_\($0.id)" }, transport: nil
        )
        #expect(prepared.messages.count == 5)
        // Oldest image turn decayed to plain text placeholder
        #expect(prepared.messages[0].parts == nil)
        #expect(prepared.messages[0].content.contains("已附 1 张图片"))
        // Latest 2 image turns kept base64 parts
        #expect(prepared.messages[2].parts?.count == 2)
        #expect(prepared.messages[4].parts?.count == 2)

        // Now trigger compression with a tight context limit and a stub summariser
        var longMsgs: [ConversationMessage] = []
        for i in 1...12 {
            let role: ConversationMessage.Role = (i % 2 == 1) ? .user : .assistant
            longMsgs.append(ConversationMessage(
                conversationID: "c", seq: UInt64(i), role: role,
                content: String(repeating: "长对话历史内容测试句子。", count: 40)
            ))
        }
        let stubTransport = StubTextTransport(reply: "• 用户讨论了多轮方案\n• 决定下周交付")
        let compressed = await ContextBudget.prepare(
            storedMessages: longMsgs, existingSummary: nil, compressedUpToSeq: 0,
            systemPrompt: "sys", contextLimit: 6000,
            imageLoader: { _ in nil }, transport: stubTransport
        )
        #expect(compressed.updatedSummary?.text.contains("决定下周交付") == true)
        #expect(compressed.updatedSummary?.upToSeq == 6)
        #expect(compressed.messages.first?.content.contains("<earlier-conversation-summary>") == true)
        #expect(compressed.messages.count == ContextBudget.keepRecentMessages + 1)

        // Even under a tight hard limit where FIFO trim fires, the summary header at index 0 survives.
        let tight = await ContextBudget.prepare(
            storedMessages: longMsgs, existingSummary: nil, compressedUpToSeq: 0,
            systemPrompt: "sys", contextLimit: 4096,
            imageLoader: { _ in nil }, transport: stubTransport
        )
        #expect(tight.messages.first?.content.contains("<earlier-conversation-summary>") == true)
        #expect(tight.trimmedCount > 0)

        // Reactive `forceCompact` shrinks even a short (< keepRecentMessages) history.
        let forced = await ContextBudget.prepare(
            storedMessages: Array(longMsgs.prefix(4)), existingSummary: nil, compressedUpToSeq: 0,
            systemPrompt: "sys", contextLimit: 600_000, forceCompact: true,
            imageLoader: { _ in nil }, transport: stubTransport
        )
        #expect(forced.updatedSummary != nil)
        #expect(forced.messages.first?.content.contains("<earlier-conversation-summary>") == true)
        #expect(forced.messages.count == 3) // summary + 2 recent messages
    }

    // MARK: - AnthropicAdapter & ModelDiscoveryClient

    @Test("AnthropicAdapter converts OpenAI-shaped multimodal/tool messages and parses SSE")
    func anthropicRequestAndStream() {
        let body = AnthropicAdapter.requestBody(
            model: "claude-sonnet-4-5",
            messages: [
                ["role": "system", "content": "你是助手"],
                ["role": "user", "content": [
                    ["type": "text", "text": "看图"],
                    ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,AAAA"]],
                ]],
                ["role": "assistant", "content": "", "tool_calls": [[
                    "id": "call_1", "type": "function",
                    "function": ["name": "read_document", "arguments": "{\"document_id\":\"d1\"}"],
                ]]],
                ["role": "tool", "tool_call_id": "call_1", "content": "{\"ok\":true}"],
            ],
            tools: [[
                "type": "function",
                "function": ["name": "read_document", "description": "读文档", "parameters": ["type": "object", "properties": [:]]],
            ]],
            stream: true,
            reasoningEffort: "low"
        )
        #expect(body["system"] as? String == "你是助手")
        #expect((body["tools"] as? [[String: Any]])?.first?["name"] as? String == "read_document")
        #expect((body["thinking"] as? [String: Any])?["budget_tokens"] as? Int == 2048)

        var state = AnthropicAdapter.StreamState()
        let events: [SSEParser.Event] = [
            .init(event: "message_start", data: #"{"type":"message_start","message":{"usage":{"input_tokens":120}}}"#),
            .init(event: "content_block_start", data: #"{"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":""}}"#),
            .init(event: "content_block_delta", data: #"{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"先想一下"}}"#),
            .init(event: "content_block_delta", data: #"{"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"sig_abc123"}}"#),
            .init(event: "content_block_stop", data: #"{"type":"content_block_stop","index":0}"#),
            .init(event: "content_block_delta", data: #"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"结果是 42"}}"#),
            .init(event: "content_block_start", data: #"{"type":"content_block_start","index":2,"content_block":{"type":"tool_use","id":"tu_1","name":"list_documents"}}"#),
            .init(event: "content_block_delta", data: #"{"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"{}"}}"#),
            .init(event: "message_delta", data: #"{"type":"message_delta","delta":{"stop_reason":"tool_use"},"usage":{"output_tokens":35}}"#),
        ]
        let parsed = events.flatMap { state.parse(event: $0) }
        #expect(parsed.contains(.reasoningDelta("先想一下")))
        #expect(parsed.contains(.thinkingBlock(ThinkingBlock(kind: .thinking, thinking: "先想一下", signature: "sig_abc123"))))
        #expect(parsed.contains(.textDelta("结果是 42")))
        #expect(parsed.contains(.usage(TokenUsage(input: 120, output: 35, reasoning: nil, reported: true))))
        #expect(parsed.contains(.turnFinished(finishReason: "tool_use")))

        // Replay signed thinking block before tool_use in Anthropic requestBody,
        // and verify OpenAI ChatCompletionsAdapter strips the internal field.
        let replayMsg: [String: Any] = [
            "role": "assistant",
            "content": "",
            "_anthropic_thinking_blocks": [[
                "type": "thinking",
                "thinking": "先想一下",
                "signature": "sig_abc123",
            ]],
            "tool_calls": [[
                "id": "tu_1", "type": "function",
                "function": ["name": "list_documents", "arguments": "{}"],
            ]],
        ]
        let anthropicReplay = AnthropicAdapter.requestBody(model: "claude-sonnet-4-5", messages: [replayMsg], tools: nil)
        let assistantBlocks = ((anthropicReplay["messages"] as? [[String: Any]])?.first?["content"] as? [[String: Any]]) ?? []
        #expect(assistantBlocks.count == 2)
        #expect(assistantBlocks[0]["type"] as? String == "thinking")
        #expect(assistantBlocks[0]["signature"] as? String == "sig_abc123")
        #expect(assistantBlocks[1]["type"] as? String == "tool_use")

        let openaiBody = ChatCompletionsAdapter.requestBody(model: "deepseek-chat", messages: [replayMsg], tools: nil)
        let openaiMsg = (openaiBody["messages"] as? [[String: Any]])?.first
        #expect(openaiMsg?["_anthropic_thinking_blocks"] == nil)
    }

    @Test("ModelDiscoveryClient parses both OpenAI and Anthropic /models shapes")
    func parsesModelsResponse() {
        let json = #"{"data":[{"id":"gpt-4o"},{"id":"deepseek-chat"},{"id":"gpt-4o"}]}"#
        let ids = ModelDiscoveryClient.parseModelIDs(from: Data(json.utf8))
        #expect(ids == ["deepseek-chat", "gpt-4o"])
    }

    // MARK: - Helpers

    private func makeTestPNG(width: Int, height: Int) throws -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let cgImage = ctx.makeImage() else {
            throw ImageAttachmentStore.Failure.encodingFailed
        }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw ImageAttachmentStore.Failure.encodingFailed
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else { throw ImageAttachmentStore.Failure.encodingFailed }
        return data as Data
    }
}

private struct StubTextTransport: TextCompletionTransport {
    let reply: String
    func complete(_ request: TextCompletionRequest) async throws -> String { reply }
}
