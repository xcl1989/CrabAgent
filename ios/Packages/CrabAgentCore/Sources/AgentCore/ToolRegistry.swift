import ContextLayer
import Foundation
import ProviderKit
import WorkStore

/// A document the user explicitly imported into a conversation. The record
/// lives in `WorkStore` so it is persisted with the conversation; the
/// model only ever sees `id`, never a path (design §4.2).
public typealias ImportedDocument = WorkStore.ImportedDocument

/// Resolves an imported id to its extracted text. The platform layer
/// implements extraction (PDFKit / Vision / plain text); the registry never touches
/// paths itself.
public protocol DocumentSource: Sendable {
    func text(of document: ImportedDocument) async throws -> String
}

/// In-memory source for tests.
public struct InMemoryDocumentSource: DocumentSource {
    private let texts: [String: String]
    public init(_ texts: [String: String]) { self.texts = texts }
    public func text(of document: ImportedDocument) async throws -> String {
        guard let t = texts[document.id] else { throw ToolError.notFound(document.id) }
        return t
    }
}

public enum ToolError: Error, Equatable {
    case notFound(String)
    case invalidArguments(String)
    case tooLarge
    case extractionFailed(String)
}

/// Static registry. Only tools registered here are callable; there is no
/// dynamic or script tool, and the model cannot register one.
public struct ToolRegistry: Sendable {
    public struct Definition: Sendable {
        public let name: String
        public let description: String
        /// JSON Schema for the arguments object.
        public let parameters: JSONValue
        /// L2 approval (design §7): the coordinator must obtain the user's
        /// decision before executing. Read-only tools are L1 and run
        /// directly.
        public let requiresApproval: Bool
        let validateArguments: @Sendable ([String: JSONValue]) -> String?
        public let handler: @Sendable ([String: JSONValue]) async -> ToolReceipt

        public init(
            name: String, description: String, parameters: JSONValue,
            requiresApproval: Bool = false,
            validateArguments: @escaping @Sendable ([String: JSONValue]) -> String? = { _ in nil },
            handler: @escaping @Sendable ([String: JSONValue]) async -> ToolReceipt
        ) {
            self.name = name
            self.description = description
            self.parameters = parameters
            self.requiresApproval = requiresApproval
            self.validateArguments = validateArguments
            self.handler = handler
        }
    }

    private var byName: [String: Definition] = [:]

    public init() {}

    public mutating func register(_ definition: Definition) {
        byName[definition.name] = definition
    }

    /// Tools whose execution must be approved by the user first.
    public func requiresApproval(name: String) -> Bool {
        byName[name]?.requiresApproval ?? false
    }

    public var names: [String] { Array(byName.keys).sorted() }

    public func wireSchemas() -> [JSONValue] {
        byName.values.sorted { $0.name < $1.name }.map { def in
            .object(["type": .string("function"), "function": .object([
                "name": .string(def.name),
                "description": .string(def.description),
                "parameters": def.parameters,
            ])])
        }
    }

    /// Returns nil when valid, else a safe reason string.
    public func validate(name: String, argumentsJSON: String) -> String? {
        guard let definition = byName[name] else { return "unknown tool: \(name)" }
        guard let arguments = Self.decodeArguments(argumentsJSON) else { return "arguments must be a JSON object" }
        guard case .object(let schema) = definition.parameters else { return "invalid tool schema" }
        let required = schema["required"]?.anyValue as? [String] ?? []
        for key in required where arguments[key] == nil { return "missing required argument: \(key)" }
        let properties = schema["properties"]?.anyValue as? [String: Any] ?? [:]
        if let unexpected = arguments.keys.sorted().first(where: { properties[$0] == nil }) {
            return "unexpected argument: \(unexpected)"
        }
        return definition.validateArguments(arguments)
    }

    public func execute(name: String, argumentsJSON: String) async -> ToolReceipt {
        if let reason = validate(name: name, argumentsJSON: argumentsJSON) {
            return ToolReceipt(ok: false, output: "", error: reason)
        }
        guard let definition = byName[name], let arguments = Self.decodeArguments(argumentsJSON) else {
            return ToolReceipt(ok: false, output: "", error: "invalid tool arguments")
        }
        return await definition.handler(arguments)
    }

    private static func decodeArguments(_ json: String) -> [String: JSONValue]? {
        guard let parsed = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { return nil }
        return parsed.mapValues(Self.convertJSON)
    }

    /// Recursively converts Foundation JSON objects into `JSONValue` so tools
    /// can accept nested arrays and dictionaries (upgrade design Phase 3.3).
    public static func convertJSON(_ value: Any) -> JSONValue {
        if value is NSNull { return .null }
        if let s = value as? String { return .string(s) }
        // Check NSNumber boolean before numeric cases because `NSNumber(value: true) as? Int` succeeds on Darwin.
        if let num = value as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() { return .bool(num.boolValue) }
            let d = num.doubleValue
            if d.rounded(.towardZero) == d && d >= Double(Int.min) && d <= Double(Int.max) {
                return .int(num.intValue)
            }
            return .double(d)
        }
        if let arr = value as? [Any] { return .array(arr.map(convertJSON)) }
        if let dict = value as? [String: Any] { return .object(dict.mapValues(convertJSON)) }
        return .null
    }

    // MARK: - Built-in tools

    /// Read-only document tools scoped to one conversation's imports.
    public static func documentTools(conversationID: String, documents: [ImportedDocument], source: any DocumentSource, maxChars: Int = 16_384) -> ToolRegistry {
        var registry = ToolRegistry()
        let scoped = documents.filter { $0.conversationID == conversationID }

        // Only offer `list_documents` when there is something to list. An
        // always-empty tool invites the model to call it instead of handing
        // off to the desktop when the user asks about files on their Mac.
        if !scoped.isEmpty {
        registry.register(Definition(
            name: "list_documents",
            description: "列出用户在本对话中导入的文档。只返回 id、名称和大小，不返回路径。",
            parameters: .object(["type": .string("object"), "properties": .object([:])])
        ) { _ in
            let lines = scoped.map { "\($0.id)\t\($0.displayName)\t\($0.byteCount) bytes" }
            return ToolReceipt(ok: true, output: lines.isEmpty ? "（没有导入文档）" : lines.joined(separator: "\n"))
        })
        }

        registry.register(Definition(
            name: "read_document",
            description: "读取一份导入文档的文本内容。可指定起始字符偏移和最大长度。包括本机 OCR 提取的图片和扫描件文字。",
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "document_id": .object(["type": .string("string"), "description": .string("list_documents 返回的 id")]),
                    "offset": .object(["type": .string("integer"), "description": .string("起始字符偏移，默认 0")]),
                    "limit": .object(["type": .string("integer"), "description": .string("最多返回字符数")]),
                ]),
                "required": .array([.string("document_id")]),
            ])
        ) { args in
            guard case .string(let id) = args["document_id"] else {
                return ToolReceipt(ok: false, output: "", error: "document_id must be a string")
            }
            guard let doc = scoped.first(where: { $0.id == id }) else {
                return ToolReceipt(ok: false, output: "", error: "document not found in this conversation")
            }
            do {
                let full = try await source.text(of: doc)
                if full.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return ToolReceipt(ok: true, output: "没有提取或识别到可读文字。请告知用户无法读取。")
                }
                let offset = max(0, min(full.count, (args["offset"]?.anyValue as? Int) ?? 0))
                let limit = min(maxChars, max(1, (args["limit"]?.anyValue as? Int) ?? maxChars))
                let start = full.index(full.startIndex, offsetBy: offset)
                let end = full.index(start, offsetBy: min(limit, full.count - offset))
                let slice = String(full[start..<end])
                let truncated = offset + slice.count < full.count
                var out = slice
                if truncated { out += "\n\n[已截断，共 \(full.count) 字符，当前显示 \(offset)–\(offset + slice.count)]" }
                return ToolReceipt(ok: true, output: out)
            } catch {
                return ToolReceipt(ok: false, output: "", error: "could not read document: \(error)")
            }
        })

        registry.register(Definition(
            name: "search_document",
            description: "在一份导入文档中做本地关键词检索，返回命中片段及其字符偏移。不上传全文。",
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "document_id": .object(["type": .string("string")]),
                    "query": .object(["type": .string("string"), "description": .string("关键词或短语")]),
                    "max_results": .object(["type": .string("integer"), "description": .string("最多返回条数，默认 5")]),
                ]),
                "required": .array([.string("document_id"), .string("query")]),
            ])
        ) { args in
            guard case .string(let id) = args["document_id"], case .string(let query) = args["query"], !query.isEmpty else {
                return ToolReceipt(ok: false, output: "", error: "document_id and non-empty query are required")
            }
            guard let doc = scoped.first(where: { $0.id == id }) else {
                return ToolReceipt(ok: false, output: "", error: "document not found in this conversation")
            }
            do {
                let text = try await source.text(of: doc)
                let maxResults = min(20, max(1, (args["max_results"]?.anyValue as? Int) ?? 5))
                var hits: [String] = []
                var searchStart = text.startIndex
                while hits.count < maxResults, let r = text.range(of: query, range: searchStart..<text.endIndex) {
                    let offset = text.distance(from: text.startIndex, to: r.lowerBound)
                    let ctxStart = text.index(r.lowerBound, offsetBy: -min(60, offset))
                    let ctxEnd = text.index(r.upperBound, offsetBy: min(60, text.distance(from: r.upperBound, to: text.endIndex)))
                    let snippet = text[ctxStart..<ctxEnd].replacingOccurrences(of: "\n", with: " ")
                    hits.append("@\(offset): …\(snippet)…")
                    searchStart = r.upperBound
                }
                return ToolReceipt(ok: true, output: hits.isEmpty ? "（无命中）" : hits.joined(separator: "\n"))
            } catch {
                return ToolReceipt(ok: false, output: "", error: "could not read document: \(error)")
            }
        })

        return registry
    }

    /// `create_artifact` (roadmap §2.3). Writes a Markdown or JSON file into
    /// the conversation's artifact directory with an incrementing version.
    /// L2: requires approval. The model passes a slug `filename`, a
    /// `format` and `content`; it never sees or chooses a path.
    public static func createArtifactTool(
        conversationID: String, taskID: String, store: ArtifactStore
    ) -> Definition {
        Definition(
            name: "create_artifact",
            description: "把一段内容保存为成果文件（Markdown 或 JSON），用户可以在成果面板预览并导出。同名文件会生成新版本，不覆盖旧版。",
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "filename": .object(["type": .string("string"), "description": .string("文件名（小写字母、数字、-、_），不含扩展名和路径")]),
                    "format": .object(["type": .string("string"), "enum": .array([.string("md"), .string("json")]), "description": .string("md 或 json")]),
                    "content": .object(["type": .string("string"), "description": .string("完整内容；json 必须是合法 JSON")]),
                ]),
                "required": .array([.string("filename"), .string("format"), .string("content")]),
            ]),
            requiresApproval: true
        ) { args in
            guard case .string(let filename) = args["filename"],
                  case .string(let format) = args["format"],
                  case .string(let content) = args["content"] else {
                return ToolReceipt(ok: false, output: "", error: "filename, format and content must be strings")
            }
            do {
                let artifact = try store.write(
                    conversationID: conversationID, taskID: taskID, executionID: "",
                    filename: filename, format: format, content: content
                )
                return ToolReceipt(
                    ok: true,
                    output: "已保存 \(artifact.relativePath.split(separator: "/").last.map(String.init) ?? artifact.relativePath)（v\(artifact.version)，\(artifact.byteCount) 字节）。用户已确认写入。",
                    artifacts: [artifact]
                )
            } catch let failure as ArtifactStore.Failure {
                return ToolReceipt(ok: false, output: "", error: Self.describe(failure))
            } catch {
                return ToolReceipt(ok: false, output: "", error: "could not write artifact")
            }
        }
    }

    static func describe(_ failure: ArtifactStore.Failure) -> String {
        switch failure {
        case .invalidFilename(let raw): return "invalid filename: \(raw) (use a-z, 0-9, - or _; no path)"
        case .unsupportedFormat(let f): return "unsupported format: \(f)"
        case .emptyContent: return "content must not be empty"
        case .tooLarge(let n): return "content too large (\(n) bytes; limit \(ArtifactStore.maxBytes))"
        case .writeFailed: return "could not write the file"
        }
    }
}

// MARK: - Desktop handoff (roadmap F1)

extension ToolRegistry {
    /// Let the assistant hand a piece of work to a paired desktop.
    ///
    /// Registered only when at least one desktop is paired, so the model
    /// never sees a tool it cannot use. Execution goes through the L2 approval
    /// gate: the user picks *which* desktop (and confirms) before anything is
    /// sent, so a mistaken handoff never runs unattended.
    public static func desktopHandoffTool(
        conversationID: String,
        taskID: String,
        desktops: [PairedDesktop],
        handoff: @escaping @Sendable (PairedDesktop, String, String, String) async throws -> HandoffResult
    ) -> Definition {
        Definition(
            name: "handoff_to_desktop",
            description: """
            在用户的 Mac 上执行任务。只要用户提到"电脑上/我电脑/Mac 上"的东西就用它，例如：查找电脑里某些文件、查看某个目录、统计文件、读写文件、运行命令、改代码、整理文件夹、生成文档。手机上看不到电脑的文件系统，任何涉及电脑的操作都必须通过这个工具。调用后会先让用户选择交给哪台电脑并确认，确认后任务在桌面执行，进度和结果会回到这个对话里。
            """,
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "message": .object([
                        "type": .string("string"),
                        "description": .string("要交办给桌面的完整任务描述，写给桌面 Agent 看，包含所有必要上下文"),
                    ]),
                    "title": .object([
                        "type": .string("string"),
                        "description": .string("一句话标题，显示在手机的任务列表里"),
                    ]),
                ]),
                "required": .array([.string("message")]),
            ]),
            requiresApproval: true
        ) { args in
            guard case .string(let message) = args["message"], !message.isEmpty else {
                return ToolReceipt(ok: false, output: "", error: "message must be a non-empty string")
            }
            let title = if case .string(let t)? = args["title"] { t } else { "" }
            let candidates = desktops
            guard !candidates.isEmpty else {
                return ToolReceipt(ok: false, output: "", error: "没有已配对的桌面。请先在「桌面」里扫码配对。")
            }
            // The approval gate already made the user pick a desktop; the
            // chosen id travels back through the approval's decision payload.
            guard let chosen = DesktopHandoffChoice.take() else {
                return ToolReceipt(ok: false, output: "", error: "用户取消了这次转交")
            }
            guard let target = candidates.first(where: { $0.id == chosen }) else {
                return ToolReceipt(ok: false, output: "", error: "所选的桌面已不存在")
            }
            do {
                let result = try await handoff(target, title, message, conversationID)
                return ToolReceipt(
                    ok: true,
                    output: "已交给「\(target.name)」。任务编号 \(result.taskID)，状态：\(result.status)。完成后结果会出现在手机的「桌面」里。"
                )
            } catch let error as DesktopLinkError {
                return ToolReceipt(ok: false, output: "", error: error.message)
            } catch {
                return ToolReceipt(ok: false, output: "", error: error.localizedDescription)
            }
        }
    }
}

/// One-shot handoff between the approval sheet (which picks the desktop) and
/// the tool handler (which executes). Static because the approval gate's
/// `decide` has no return channel for structured data.
public enum DesktopHandoffChoice: Sendable {
    /// The desktop the user just picked in the approval sheet. One slot is
    /// enough because approval and execution are strictly sequential: the
    /// coordinator runs the tool only after the gate returns true.
    nonisolated(unsafe) private static var pending: UUID?

    public static func set(_ desktop: UUID) { pending = desktop }
    public static func take() -> UUID? {
        defer { pending = nil }
        return pending
    }
}

// MARK: - Phase 3 extended local & proxy tools

extension ToolRegistry {
    /// Rejects non-HTTP(S) schemes and private/loopback hostnames to prevent
    /// SSRF when the model calls `web_fetch` (upgrade design Phase 3.3).
    public static func isAllowedPublicURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        guard let host = url.host?.lowercased(), !host.isEmpty else { return false }
        if host == "localhost" || host.hasSuffix(".local") || host.hasSuffix(".internal") || host == "::1" || host == "[::1]" {
            return false
        }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        if parts.count == 4 {
            if parts[0] == 127 || parts[0] == 10 || parts[0] == 0 { return false }
            if parts[0] == 169 && parts[1] == 254 { return false }
            if parts[0] == 192 && parts[1] == 168 { return false }
            if parts[0] == 172 && (16...31).contains(parts[1]) { return false }
            if parts[0] == 100 && (64...127).contains(parts[1]) { return false } // Tailscale CGNAT
        }
        return true
    }

    public static func webFetchTool(
        fetcher: WebPageFetcher = WebPageFetcher(),
        maxChars: Int = 10_000,
        fallbackFetch: (@Sendable (URL) async throws -> WebPage)? = nil
    ) -> Definition {
        Definition(
            name: "web_fetch",
            description: "抓取指定公开网页（http/https）的正文文本，用于阅读用户提到的文章或参考链接。不可访问本机或内网地址。",
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "url": .object(["type": .string("string"), "description": .string("完整 http 或 https 链接")]),
                ]),
                "required": .array([.string("url")]),
            ])
        ) { args in
            guard case .string(let raw) = args["url"], let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                return ToolReceipt(ok: false, output: "", error: "url 必须是有效的链接")
            }
            guard Self.isAllowedPublicURL(url) else {
                return ToolReceipt(ok: false, output: "", error: "出于安全限制，不允许抓取内网或本机地址。")
            }
            let page: WebPage
            do {
                page = try await fetcher.fetch(url)
            } catch let primaryError {
                if let fallbackFetch, let fallbackPage = try? await fallbackFetch(url) {
                    page = fallbackPage
                } else {
                    return ToolReceipt(ok: false, output: "", error: "抓取网页失败：\(primaryError.localizedDescription)")
                }
            }
            let body = String(page.text.prefix(maxChars))
            let suffix = page.text.count > maxChars ? "\n\n[已截断，原文共 \(page.text.count) 字]" : ""
            return ToolReceipt(ok: true, output: "# \(page.title)\n来源：\(page.url)\n\n\(body)\(suffix)")
        }
    }

    public static func webSearchTool(
        search: @escaping @Sendable (String, Int) async throws -> [DesktopWebSearchHit]
    ) -> Definition {
        Definition(
            name: "web_search",
            description: "联网搜索实时信息，返回标题、链接和摘要。查询新闻、天气、最新资料或不确定事实时优先使用。",
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "query": .object(["type": .string("string"), "description": .string("搜索关键词")]),
                    "limit": .object(["type": .string("integer"), "description": .string("最多返回条数，默认 5")]),
                ]),
                "required": .array([.string("query")]),
            ])
        ) { args in
            guard case .string(let query) = args["query"], !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return ToolReceipt(ok: false, output: "", error: "query 不能为空")
            }
            let limit = min(8, max(1, (args["limit"]?.anyValue as? Int) ?? 5))
            do {
                let hits = try await search(query, limit)
                if hits.isEmpty { return ToolReceipt(ok: true, output: "（无搜索结果）") }
                let lines = hits.enumerated().map { idx, h in
                    "\(idx + 1). \(h.title)\n   \(h.url)\n   \(h.snippet)"
                }
                return ToolReceipt(ok: true, output: lines.joined(separator: "\n"))
            } catch {
                return ToolReceipt(ok: false, output: "", error: "联网搜索失败：\(error)")
            }
        }
    }

    public static func localKnowledgeTool(
        store: any WorkStoreProtocol, memories: MemoryStore
    ) -> Definition {
        Definition(
            name: "search_local_knowledge",
            description: "在本机历史对话摘要、笔记、文档、成果和已允许发送的个人记忆中搜索相关记录。",
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "query": .object(["type": .string("string"), "description": .string("搜索关键词")]),
                ]),
                "required": .array([.string("query")]),
            ])
        ) { args in
            guard case .string(let query) = args["query"], !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return ToolReceipt(ok: false, output: "", error: "query 不能为空")
            }
            guard let state = try? await store.read({ $0 }) else {
                return ToolReceipt(ok: false, output: "", error: "无法读取本地存储")
            }
            let safeMemories = await memories.all().filter {
                !$0.archived && $0.confidence == .asserted && ContextRenderer.maySend($0)
            }
            let hits = GlobalSearch().search(query, in: state, memories: safeMemories, limit: 8)
            if hits.isEmpty { return ToolReceipt(ok: true, output: "（未找到相关本地记录）") }
            let lines = hits.map { h -> String in
                let snippet = h.snippet.map { " — \($0)" } ?? ""
                return "[\(h.kind.title)] id=\(h.id) \(h.title)\(snippet)"
            }
            return ToolReceipt(ok: true, output: lines.joined(separator: "\n"))
        }
    }

    public static func readNoteTool(store: any WorkStoreProtocol) -> Definition {
        Definition(
            name: "read_note",
            description: "按 note_id 读取一条本机笔记的完整正文。",
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "note_id": .object(["type": .string("string"), "description": .string("search_local_knowledge 返回的笔记 id")]),
                ]),
                "required": .array([.string("note_id")]),
            ])
        ) { args in
            guard case .string(let id) = args["note_id"] else {
                return ToolReceipt(ok: false, output: "", error: "note_id 必须是字符串")
            }
            guard let note = try? await store.read({ $0.notes[id] }) else {
                return ToolReceipt(ok: false, output: "", error: "找不到该笔记")
            }
            var lines = ["# \(note.title)", note.body]
            if !note.openQuestions.isEmpty {
                lines.append("待确认：\n" + note.openQuestions.map { "- \($0)" }.joined(separator: "\n"))
            }
            return ToolReceipt(ok: true, output: lines.joined(separator: "\n\n"))
        }
    }

    public static func todoTools(
        store: any WorkStoreProtocol,
        onMutated: (@MainActor @Sendable () async -> Void)? = nil
    ) -> [Definition] {
        let listTool = Definition(
            name: "list_todos",
            description: "列出用户当前未完成的个人待办事项（含 id、标题、截止时间）。",
            parameters: .object(["type": .string("object"), "properties": .object([:])])
        ) { _ in
            let todos = (try? await store.read { $0.openTodos() }) ?? []
            if todos.isEmpty { return ToolReceipt(ok: true, output: "（当前没有未完成待办）") }
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd HH:mm"
            let lines = todos.prefix(20).map { t -> String in
                let due = t.dueAt.map { " · 截止 \(df.string(from: $0))" } ?? ""
                return "- \(t.id)\t\(t.title)\(due)"
            }
            return ToolReceipt(ok: true, output: lines.joined(separator: "\n"))
        }

        let createTool = Definition(
            name: "create_todo",
            description: "为用户新增一条个人待办事项（需要用户确认）。",
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "title": .object(["type": .string("string"), "description": .string("待办标题")]),
                    "due_at": .object(["type": .string("string"), "description": .string("可选 ISO-8601 截止时间")]),
                    "notes": .object(["type": .string("string"), "description": .string("可选备注")]),
                ]),
                "required": .array([.string("title")]),
            ]),
            requiresApproval: true
        ) { args in
            guard case .string(let title) = args["title"], !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return ToolReceipt(ok: false, output: "", error: "title 不能为空")
            }
            let dueAt: Date? = {
                if case .string(let raw)? = args["due_at"], !raw.isEmpty {
                    return ISO8601DateFormatter().date(from: raw)
                }
                return nil
            }()
            let notes = { if case .string(let n)? = args["notes"] { return n }; return "" }()
            let todo = Todo(title: title, notes: notes, dueAt: dueAt, source: .chat)
            guard let created = try? await store.commit(TodoMutations.create(todo)) else {
                return ToolReceipt(ok: false, output: "", error: "保存待办失败")
            }
            if let onMutated { await onMutated() }
            return ToolReceipt(ok: true, output: "已添加待办「\(created.title)」（id: \(created.id)）。")
        }

        let completeTool = Definition(
            name: "complete_todo",
            description: "把一条待办标记为已完成（需要用户确认）。",
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "todo_id": .object(["type": .string("string"), "description": .string("list_todos 返回的待办 id")]),
                ]),
                "required": .array([.string("todo_id")]),
            ]),
            requiresApproval: true
        ) { args in
            guard case .string(let id) = args["todo_id"] else {
                return ToolReceipt(ok: false, output: "", error: "todo_id 必须是字符串")
            }
            guard (try? await store.commit(TodoMutations.complete(id: id, done: true, now: Date()))) != nil else {
                return ToolReceipt(ok: false, output: "", error: "找不到该待办")
            }
            if let onMutated { await onMutated() }
            return ToolReceipt(ok: true, output: "已将待办 \(id) 标记完成。")
        }

        return [listTool, createTool, completeTool]
    }
}

// MARK: - Skills (read & create SKILL.md)

extension ToolRegistry {
    /// Read-only `skill` tool matching desktop `register_skill_tool`.
    /// Lists all available skills in its description and loads the full
    /// `SKILL.md` instructions on demand (L1, no approval).
    public static func skillTool(skills: [Skill], store: SkillStore) -> Definition {
        let sorted = skills.sorted { $0.name < $1.name }
        let catalog = sorted.map { "  - **\($0.name)**: \($0.description)" }.joined(separator: "\n")
        let description = """
        加载一个专业技能（Skill）以获取特定领域的工作流和详细指令。当你识别到当前任务匹配以下某个技能时，先调用此工具读取完整指令再按要求执行。

        可用技能：
        \(catalog)
        """
        return Definition(
            name: "skill",
            description: description,
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "name": .object([
                        "type": .string("string"),
                        "description": .string("要加载的技能名称（从可用技能列表中选择）"),
                    ]),
                ]),
                "required": .array([.string("name")]),
            ])
        ) { args in
            guard case .string(let rawName) = args["name"] else {
                return ToolReceipt(ok: false, output: "", error: "name 必须是字符串")
            }
            let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            if let live = store.load(name: name) {
                return ToolReceipt(ok: true, output: SkillStore.formatForPrompt(live))
            }
            if let fallback = sorted.first(where: { $0.name == name }) {
                return ToolReceipt(ok: true, output: SkillStore.formatForPrompt(fallback))
            }
            let names = sorted.map(\.name).joined(separator: ", ")
            return ToolReceipt(ok: false, output: "", error: "未找到技能 '\(name)'。可用技能：\(names)")
        }
    }

    /// `run_skill_script` (L2, requires user approval): runs one of a skill's
    /// own Python entry points inside the embedded interpreter on this device.
    ///
    /// The model can only choose from entry points discovered on disk; it
    /// never supplies a path or a shell command. Arguments are passed as a
    /// JSON array straight to `sys.argv`, with no shell involved.
    public static func runSkillScriptTool(
        packages: SkillPackageStore,
        runner: (any ScriptRunner)?,
        allowedSkills: Set<String>? = nil
    ) -> Definition {
        let installed = packages.installedSkills().filter { name in
            allowedSkills == nil || allowedSkills!.contains(name)
        }
        let catalog = installed.flatMap { packages.entryPoints(skill: $0) }
        let listing = catalog.isEmpty
            ? "（还没有可运行的脚本。请先在「技能」页从 Mac 同步技能包。）"
            : catalog.map { "  - \($0.id)：\($0.summary)\($0.arguments.isEmpty ? "" : "  参数：\($0.arguments)")" }
                .joined(separator: "\n")
        return Definition(
            name: "run_skill_script",
            description: """
            在本机运行一个技能自带的 Python 脚本，并返回它打印的内容。技能说明要求执行 `python3 scripts/xxx.py` 时用这个工具，它不需要连接电脑。只传技能说明或下方参数列表中明确声明的参数，不要自行猜测未列出的标志（如 `--check`）；无需参数时传空数组。运行前会让用户确认。

            可运行脚本：
            \(listing)
            """,
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "script": .object([
                        "type": .string("string"),
                        "description": .string("要运行的脚本 id，从上面列表中选择"),
                    ]),
                    "arguments": .object([
                        "type": .string("array"),
                        "items": .object(["type": .string("string")]),
                        "description": .string("按顺序传给脚本的命令行参数（不含脚本名），原样传递、不做 shell 解析。只传技能说明或上方参数列表中声明的参数，无参数时传 []"),
                    ]),
                ]),
                "required": .array([.string("script")]),
            ]),
            requiresApproval: true
        ) { args in
            guard case .string(let id) = args["script"], !id.isEmpty else {
                return ToolReceipt(ok: false, output: "", error: "script 必须是非空字符串")
            }
            guard let runner else {
                return ToolReceipt(ok: false, output: "", error: ScriptRunnerError.runtimeUnavailable.localizedDescription)
            }
            guard let entry = catalog.first(where: { $0.id == id }) else {
                let known = catalog.map(\.id).joined(separator: ", ")
                return ToolReceipt(ok: false, output: "", error: "未知脚本 '\(id)'。可运行：\(known)")
            }
            guard let url = packages.scriptURL(skill: entry.skillName, relativePath: entry.relativePath),
                  FileManager.default.fileExists(atPath: url.path) else {
                return ToolReceipt(ok: false, output: "", error: "脚本文件不存在，请重新同步技能包")
            }
            var arguments: [String] = []
            if case .array(let raw)? = args["arguments"] {
                for item in raw {
                    switch item {
                    case .string(let s): arguments.append(s)
                    case .int(let n): arguments.append(String(n))
                    case .double(let d): arguments.append(String(d))
                    case .bool(let b): arguments.append(b ? "true" : "false")
                    default:
                        return ToolReceipt(ok: false, output: "", error: "arguments 数组中只能包含字符串或标量参数")
                    }
                }
            }
            do {
                let result = try await runner.run(
                    scriptPath: url.path,
                    arguments: arguments,
                    workingDirectory: packages.directory(for: entry.skillName).path,
                    environment: [:],
                    timeout: 120
                )
                return ToolReceipt(
                    ok: result.exitCode == 0,
                    output: Self.trimScriptOutput(result.stdout, label: "输出")
                        + (result.stderr.isEmpty ? "" : "\n\n[stderr]\n" + Self.trimScriptOutput(result.stderr, label: "")),
                    error: result.exitCode == 0 ? nil : "脚本以状态 \(result.exitCode) 退出"
                )
            } catch let error as ScriptRunnerError {
                return ToolReceipt(ok: false, output: "", error: error.localizedDescription)
            } catch {
                return ToolReceipt(ok: false, output: "", error: error.localizedDescription)
            }
        }
    }

    /// Caps script output so a chatty or runaway script cannot flood the
    /// context window; keeps the tail, which is usually the result.
    static func trimScriptOutput(_ text: String, label: String, limit: Int = 8_000) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        let dropped = trimmed.count - limit
        return "（\(label.count > 0 ? label : "内容")过长，省略前 \(dropped) 字）\n" + String(trimmed.suffix(limit))
    }

    /// Write `create_skill` tool (L2, requires user approval). Saves or updates
    /// a `SKILL.md` inside the local `SkillStore` so future turns can load it.
    public static func createSkillTool(
        store: SkillStore,
        onMutated: (@Sendable () async -> Void)? = nil
    ) -> Definition {
        Definition(
            name: "create_skill",
            description: "创建或更新一个可复用的技能（SKILL.md），保存后可在后续对话中通过 skill 工具随时加载。写入前会请求用户确认。",
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "name": .object([
                        "type": .string("string"),
                        "description": .string("技能唯一标识（小写字母、数字和连字符，例如 weekly-report）"),
                    ]),
                    "description": .object([
                        "type": .string("string"),
                        "description": .string("简短说明该技能的用途和适用场景，用于后续自动匹配"),
                    ]),
                    "content": .object([
                        "type": .string("string"),
                        "description": .string("完整的 Markdown 技能指令、步骤和输出规范（不含 YAML frontmatter）"),
                    ]),
                ]),
                "required": .array([.string("name"), .string("description"), .string("content")]),
            ]),
            requiresApproval: true,
            validateArguments: { args in
                guard case .string(let rawName) = args["name"], SkillStore.normalizeName(rawName) != nil else {
                    return "name 无效：请使用小写字母、数字和连字符（如 weekly-report）"
                }
                guard case .string(let desc) = args["description"], !desc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return "description 不能为空"
                }
                guard case .string(let content) = args["content"], !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return "content 不能为空"
                }
                return nil
            }
        ) { args in
            guard case .string(let name) = args["name"],
                  case .string(let description) = args["description"],
                  case .string(let content) = args["content"] else {
                return ToolReceipt(ok: false, output: "", error: "name, description and content must be strings")
            }
            do {
                let existed = SkillStore.normalizeName(name).flatMap { store.load(name: $0) } != nil
                let saved = try store.save(name: name, description: description, content: content, source: .local)
                if let onMutated { await onMutated() }
                let verb = existed ? "已更新" : "已创建"
                return ToolReceipt(
                    ok: true,
                    output: "\(verb)技能「\(saved.name)」（\(saved.content.count) 字）。用户已确认保存，后续对话可通过 skill 工具调用。"
                )
            } catch let failure as SkillStore.Failure {
                return ToolReceipt(ok: false, output: "", error: failure.errorDescription ?? String(describing: failure))
            } catch {
                return ToolReceipt(ok: false, output: "", error: "保存技能失败：\(error.localizedDescription)")
            }
        }
    }
}
