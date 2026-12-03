import Foundation

/// Incremental SSE parser. Feed raw bytes; receive complete events. Handles
/// UTF-8 split across chunks, multi-line `data:`, comments, and `event:`
/// fields. Never treats EOF as a terminal event — the adapter decides
/// whether the stream completed based on protocol semantics.
public struct SSEParser: Sendable {
    private var buffer = Data()
    private var pendingEvent: String?
    private var pendingData: [String] = []
    private var decoder = UTF8Decoder()

    public init() {}

    public struct Event: Sendable, Equatable {
        public let event: String?
        public let data: String
        public init(event: String?, data: String) {
            self.event = event
            self.data = data
        }
    }

    /// Returns zero or more complete events. Bytes that form a partial
    /// line or a partial code point are retained for the next call.
    public mutating func feed(_ chunk: Data) -> [Event] {
        buffer.append(chunk)
        var events: [Event] = []
        while let lineEnd = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer[buffer.startIndex..<lineEnd]
            buffer.removeSubrange(buffer.startIndex...lineEnd)
            var line = decoder.decode(lineData)
            if line.hasSuffix("\r") { line.removeLast() }
            if line.isEmpty {
                if let event = flushPending() { events.append(event) }
                continue
            }
            if line.hasPrefix(":") { continue }
            let (field, value) = splitField(line)
            switch field {
            case "event": pendingEvent = value
            case "data": pendingData.append(value)
            default: break
            }
        }
        return events
    }

    /// Call at stream end. A trailing block without a blank line is not a
    /// complete SSE event and is **dropped**: the adapter then sees no
    /// terminal frame and the turn is treated as interrupted rather than
    /// completed (design §4.1: EOF is never a completion boundary).
    public mutating func finish() -> [Event] {
        buffer.removeAll()
        pendingData = []
        pendingEvent = nil
        return []
    }

    private mutating func flushPending() -> Event? {
        guard !pendingData.isEmpty else {
            pendingEvent = nil
            return nil
        }
        let data = pendingData.joined(separator: "\n")
        let event = Event(event: pendingEvent, data: data)
        pendingData = []
        pendingEvent = nil
        return event
    }

    private func splitField(_ line: String) -> (String, String) {
        guard let colon = line.firstIndex(of: ":") else { return (line, "") }
        let field = String(line[line.startIndex..<colon])
        var value = String(line[line.index(after: colon)...])
        if value.hasPrefix(" ") { value.removeFirst() }
        return (field, value)
    }
}

/// Decodes UTF-8 incrementally so a multi-byte character split across two
/// network chunks is not corrupted into replacement characters.
struct UTF8Decoder: Sendable {
    private var pending = Data()

    mutating func decode(_ data: Data) -> String {
        pending.append(data)
        // Find the longest prefix that decodes cleanly.
        var cut = pending.endIndex
        while cut > pending.startIndex {
            if let s = String(data: pending[pending.startIndex..<cut], encoding: .utf8) {
                let rest = pending[cut...]
                pending = Data(rest)
                return s
            }
            cut = pending.index(before: cut)
        }
        // Nothing decodable yet; it is a partial code point. Keep pending.
        return ""
    }
}
