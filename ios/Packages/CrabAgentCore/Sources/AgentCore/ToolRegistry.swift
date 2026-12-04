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
        return parsed.mapValues { value in
            switch value {
            case let s as String: .string(s)
            case let i as Int: .int(i)
            case let b as Bool: .bool(b)
            case let d as Double: .double(d)
            default: .null
            }
        }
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
