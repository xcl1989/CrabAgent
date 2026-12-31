import Foundation
import ProviderKit

/// Structured extraction for "拍一拍整理" (upgrade design Phase 3.2):
/// business cards, meeting whiteboards, and invoices/receipts.
///
/// Works offline-first: on-device Vision OCR extracts text from the captured
/// photo, then `TextCompletionTransport` (cloud or Apple on-device
/// FoundationModels) extracts strict JSON for user review before persistence.
public enum PhotoCaptureStructure: Sendable {
    public enum Template: String, CaseIterable, Identifiable, Sendable {
        case businessCard
        case whiteboard
        case receipt

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .businessCard: return "名片"
            case .whiteboard: return "会议白板"
            case .receipt: return "发票票据"
            }
        }

        public var subtitle: String {
            switch self {
            case .businessCard: return "提取姓名、公司职位与联系方式，存入笔记或记忆"
            case .whiteboard: return "提炼白板要点与行动项，一键存为待办和笔记"
            case .receipt: return "识别商户、日期、金额与明细，导出结构化 JSON 成果"
            }
        }

        public var systemImage: String {
            switch self {
            case .businessCard: return "person.text.rectangle"
            case .whiteboard: return "rectangle.on.rectangle.angled"
            case .receipt: return "doc.plaintext"
            }
        }
    }

    public struct BusinessCard: Equatable, Sendable {
        public var name: String
        public var company: String
        public var title: String
        public var phone: String
        public var email: String
        public var wechat: String
        public var notes: String

        public init(
            name: String = "", company: String = "", title: String = "",
            phone: String = "", email: String = "", wechat: String = "", notes: String = ""
        ) {
            self.name = name
            self.company = company
            self.title = title
            self.phone = phone
            self.email = email
            self.wechat = wechat
            self.notes = notes
        }

        public func markdownSummary() -> String {
            var lines: [String] = []
            if !name.isEmpty { lines.append("- **姓名**：\(name)") }
            if !company.isEmpty { lines.append("- **公司/机构**：\(company)") }
            if !title.isEmpty { lines.append("- **职位**：\(title)") }
            if !phone.isEmpty { lines.append("- **电话**：\(phone)") }
            if !email.isEmpty { lines.append("- **邮箱**：\(email)") }
            if !wechat.isEmpty { lines.append("- **微信**：\(wechat)") }
            if !notes.isEmpty { lines.append("\n\(notes)") }
            return lines.joined(separator: "\n")
        }
    }

    public struct WhiteboardItem: Equatable, Sendable, Identifiable {
        public let id: UUID
        public var title: String
        public var owner: String
        public var keep: Bool

        public init(id: UUID = UUID(), title: String, owner: String = "", keep: Bool = true) {
            self.id = id
            self.title = title
            self.owner = owner
            self.keep = keep
        }
    }

    public struct Whiteboard: Equatable, Sendable {
        public var topic: String
        public var summary: String
        public var keyPoints: [String]
        public var todos: [WhiteboardItem]

        public init(topic: String = "", summary: String = "", keyPoints: [String] = [], todos: [WhiteboardItem] = []) {
            self.topic = topic
            self.summary = summary
            self.keyPoints = keyPoints
            self.todos = todos
        }

        public func markdownBody() -> String {
            var parts: [String] = []
            if !summary.isEmpty { parts.append(summary) }
            if !keyPoints.isEmpty {
                parts.append("## 关键要点\n" + keyPoints.map { "- \($0)" }.joined(separator: "\n"))
            }
            return parts.joined(separator: "\n\n")
        }
    }

    public struct Receipt: Equatable, Sendable {
        public var merchant: String
        public var date: String
        public var totalAmount: String
        public var currency: String
        public var category: String
        public var invoiceNumber: String
        public var items: [String]
        public var notes: String

        public init(
            merchant: String = "", date: String = "", totalAmount: String = "",
            currency: String = "CNY", category: String = "", invoiceNumber: String = "",
            items: [String] = [], notes: String = ""
        ) {
            self.merchant = merchant
            self.date = date
            self.totalAmount = totalAmount
            self.currency = currency
            self.category = category
            self.invoiceNumber = invoiceNumber
            self.items = items
            self.notes = notes
        }

        public func jsonString() -> String {
            let dict: [String: Any] = [
                "merchant": merchant,
                "date": date,
                "total_amount": totalAmount,
                "currency": currency,
                "category": category,
                "invoice_number": invoiceNumber,
                "items": items,
                "notes": notes,
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys]),
                  let str = String(data: data, encoding: .utf8) else {
                return "{}"
            }
            return str
        }
    }

    public enum Output: Equatable, Sendable {
        case businessCard(BusinessCard)
        case whiteboard(Whiteboard)
        case receipt(Receipt)
    }

    public static func systemPrompt(for template: Template) -> String {
        switch template {
        case .businessCard:
            return """
            你是一个精准的名片信息提取器。只输出一个合法 JSON 对象，不要任何额外解释：
            {"name":"","company":"","title":"","phone":"","email":"","wechat":"","notes":""}
            未识别到的字段留空字符串，绝不编造。
            """
        case .whiteboard:
            return """
            你是一个会议白板整理助手。从 OCR 识别文字中提炼结构化信息，只输出一个合法 JSON 对象：
            {"topic":"","summary":"","key_points":[""],"todos":[{"title":"","owner":""}]}
            待办标题用动词开头，未提及负责人则 owner 留空，绝不编造。
            """
        case .receipt:
            return """
            你是一个财务票据/发票信息提取器。从 OCR 文本中提取结构化数据，只输出一个合法 JSON 对象：
            {"merchant":"","date":"YYYY-MM-DD","total_amount":"","currency":"CNY","category":"","invoice_number":"","items":[""],"notes":""}
            金额只保留数字和小数点，未识别字段留空，绝不编造。
            """
        }
    }

    public static func parse(_ raw: String, template: Template) -> Output? {
        guard let dict = extractJSONObject(raw) else { return nil }
        func str(_ key: String) -> String {
            (dict[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        func strList(_ key: String) -> [String] {
            (dict[key] as? [Any])?.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty } ?? []
        }

        switch template {
        case .businessCard:
            let card = BusinessCard(
                name: str("name"),
                company: str("company"),
                title: str("title"),
                phone: str("phone"),
                email: str("email"),
                wechat: str("wechat"),
                notes: str("notes")
            )
            return .businessCard(card)

        case .whiteboard:
            var todos: [WhiteboardItem] = []
            if let rawTodos = dict["todos"] as? [Any] {
                for item in rawTodos {
                    if let t = item as? String, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        todos.append(WhiteboardItem(title: t.trimmingCharacters(in: .whitespacesAndNewlines)))
                    } else if let obj = item as? [String: Any],
                              let t = (obj["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                              !t.isEmpty {
                        let owner = (obj["owner"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        todos.append(WhiteboardItem(title: t, owner: owner))
                    }
                }
            }
            let board = Whiteboard(
                topic: str("topic"),
                summary: str("summary"),
                keyPoints: strList("key_points"),
                todos: todos
            )
            return .whiteboard(board)

        case .receipt:
            let amount: String = {
                if let s = dict["total_amount"] as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
                if let n = dict["total_amount"] as? NSNumber { return n.stringValue }
                return ""
            }()
            let rec = Receipt(
                merchant: str("merchant"),
                date: str("date"),
                totalAmount: amount,
                currency: str("currency").isEmpty ? "CNY" : str("currency"),
                category: str("category"),
                invoiceNumber: str("invoice_number"),
                items: strList("items"),
                notes: str("notes")
            )
            return .receipt(rec)
        }
    }

    public static func structure(
        ocrText: String,
        template: Template,
        transport: (any TextCompletionTransport)?
    ) async -> Output? {
        let trimmed = ocrText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let transport else { return nil }
        let req = TextCompletionRequest(
            systemPrompt: systemPrompt(for: template),
            userPrompt: String(trimmed.prefix(4000)),
            maxTokens: 700
        )
        guard let raw = try? await transport.complete(req) else { return nil }
        return parse(raw, template: template)
    }

    private static func extractJSONObject(_ raw: String) -> [String: Any]? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = cleaned.firstIndex(of: "{"), let end = cleaned.lastIndex(of: "}") {
            cleaned = String(cleaned[start...end])
        }
        guard let data = cleaned.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return obj
    }
}
