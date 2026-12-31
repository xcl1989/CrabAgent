import Foundation

/// One page returned by `GET /api/sessions/{session_id}/message-page`.
public struct DesktopMessagePage: Codable, Equatable, Sendable {
    public let messages: [DesktopMessage]
    public let hasMore: Bool
    public let branch: String

    enum CodingKeys: String, CodingKey {
        case messages, branch
        case hasMore = "has_more"
    }

    public init(messages: [DesktopMessage], hasMore: Bool, branch: String = "main") {
        self.messages = messages
        self.hasMore = hasMore
        self.branch = branch
    }
}

/// Cursor-paginated history state for one desktop session, mirroring the
/// desktop frontend's `ChatHistory` (`frontend/src/lib/chatHistory.ts`):
/// initial load fetches only the latest page, scrolling up prepends older
/// pages via `before`, and refreshes incrementally catch up the tail via
/// `after` without discarding previously loaded older pages.
@MainActor
@Observable
public final class DesktopMessageHistory {
    public private(set) var rows: [DesktopMessage] = []
    public private(set) var branch: String = ""
    public private(set) var hasMore: Bool = false
    public private(set) var legacyFallback: Bool = false
    private var syncRevision: Int = 0

    public init() {}

    /// Load the latest page (on first load) or incrementally catch up the tail
    /// while keeping already-loaded older pages intact. Falls back gracefully
    /// to `/messages` against older desktop servers that lack `/message-page`.
    public func syncLatest(
        using link: DesktopLink,
        sessionID: String,
        limit: Int = 100
    ) async throws {
        syncRevision &+= 1
        let revision = syncRevision

        if legacyFallback {
            let loaded = try await link.messages(sessionID: sessionID)
            guard revision == syncRevision else { return }
            rows = loaded
            hasMore = false
            return
        }

        if !rows.isEmpty {
            let anchorIndex = max(0, rows.count - 9)
            let anchor = rows[anchorIndex]
            if let anchorSeq = anchor.sequence {
                let inclusive = rows.count <= 8
                var afterCursor = inclusive ? "\(anchorSeq):\(anchor.id - 1)" : "\(anchorSeq):\(anchor.id)"
                var tail: [DesktopMessage] = []
                do {
                    while true {
                        let page = try await link.messagePage(
                            sessionID: sessionID,
                            limit: limit,
                            after: afterCursor,
                            branch: branch.isEmpty ? nil : branch
                        )
                        guard revision == syncRevision else { return }
                        tail.append(contentsOf: page.messages)
                        if !page.hasMore { break }
                        guard let last = page.messages.last, let lastCursor = last.cursor else { break }
                        afterCursor = lastCursor
                    }
                    if let at = rows.firstIndex(where: { $0.id == anchor.id }) {
                        let start = inclusive ? at : at + 1
                        if tail.first?.id == rows[safe: start]?.id || start >= rows.count {
                            rows = Array(rows.prefix(start)) + tail
                            return
                        }
                    }
                } catch DesktopLinkError.http(404, _) {
                    guard revision == syncRevision else { return }
                    legacyFallback = true
                    rows = try await link.messages(sessionID: sessionID)
                    hasMore = false
                    return
                }
            }
        }

        do {
            let page = try await link.messagePage(
                sessionID: sessionID,
                limit: limit,
                branch: branch.isEmpty ? nil : branch
            )
            guard revision == syncRevision else { return }
            rows = page.messages
            branch = page.branch
            hasMore = page.hasMore
        } catch DesktopLinkError.http(404, _) {
            guard revision == syncRevision else { return }
            legacyFallback = true
            rows = try await link.messages(sessionID: sessionID)
            hasMore = false
        }
    }

    /// Prepend the next older page using `before=<sequence>:<id>`.
    /// Returns `true` when new older rows were prepended.
    @discardableResult
    public func loadOlder(
        using link: DesktopLink,
        sessionID: String,
        limit: Int = 100
    ) async throws -> Bool {
        guard hasMore, !legacyFallback, let first = rows.first, let before = first.cursor else {
            return false
        }
        let page = try await link.messagePage(
            sessionID: sessionID,
            limit: limit,
            before: before,
            branch: branch.isEmpty ? nil : branch
        )
        // Guard against concurrent resets replacing the head row.
        guard rows.first?.id == first.id else { return false }
        let existingIDs = Set(rows.map(\.id))
        let fresh = page.messages.filter { !existingIDs.contains($0.id) }
        rows = fresh + rows
        hasMore = page.hasMore
        return !fresh.isEmpty
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

/// One message in a desktop conversation (what the phone reads back).
public struct DesktopMessage: Codable, Equatable, Sendable, Identifiable {
    public let id: Int
    public let sequence: Int?
    public let role: String
    public let content: String
    public let createdAt: String?
    public let reasoningContent: String?
    public let name: String?
    public let hasImages: Bool?

    enum CodingKeys: String, CodingKey {
        case id, sequence, role, content, name
        case createdAt = "created_at"
        case reasoningContent = "reasoning_content"
        case hasImages = "has_images"
    }

    public init(
        id: Int,
        sequence: Int? = nil,
        role: String,
        content: String,
        createdAt: String? = nil,
        reasoningContent: String? = nil,
        name: String? = nil,
        hasImages: Bool? = nil
    ) {
        self.id = id
        self.sequence = sequence
        self.role = role
        self.content = content
        self.createdAt = createdAt
        self.reasoningContent = reasoningContent
        self.name = name
        self.hasImages = hasImages
    }

    /// Exclusive pagination cursor matching backend `/message-page`.
    public var cursor: String? {
        sequence.map { "\($0):\(id)" }
    }

    /// Agent replies are the ones worth showing on the phone.
    public var isAssistant: Bool { role == "assistant" }

    /// 0.22.3 visual tool output envelope (`role == "user"` carrying
    /// `Visual output returned by tool \`<name>\`. Inspect it directly.` + image block).
    public var visualToolName: String? {
        guard role == "user" else { return nil }
        let text = displayContent.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "Visual output returned by tool `"
        let suffix = "`. Inspect it directly."
        guard text.hasPrefix(prefix), text.hasSuffix(suffix) else { return nil }
        let start = text.index(text.startIndex, offsetBy: prefix.count)
        let end = text.index(text.endIndex, offsetBy: -suffix.count)
        guard start < end else { return nil }
        let tool = String(text[start..<end])
        return tool.contains("\n") ? nil : tool
    }

    public var isVisualToolOutput: Bool { visualToolName != nil }

    /// Parsed status for persisted `role == "tool_confirm"` audit rows.
    public var toolConfirmStatus: String? {
        guard role == "tool_confirm",
              let data = content.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json["status"] as? String
    }

    public var toolConfirmSummary: String? {
        guard role == "tool_confirm",
              let data = content.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json["args_summary"] as? String
    }

    /// Multimodal messages persisted with `images` come back from `/messages` with
    /// `content` serialised as a JSON array of `{"type":"text","text":...}` and
    /// `{"type":"image_url",...}` blocks. Extract the plain text for rendering.
    public var displayContent: String {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("["),
              let data = trimmed.data(using: .utf8),
              let blocks = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              !blocks.isEmpty,
              blocks.allSatisfy({
                  let t = $0["type"] as? String
                  return t == "text" || t == "image_url"
              })
        else {
            return content
        }
        let texts = blocks.compactMap { block -> String? in
            guard (block["type"] as? String) == "text",
                  let t = block["text"] as? String,
                  !t.isEmpty else { return nil }
            return t
        }
        return texts.joined(separator: "\n")
    }
}
