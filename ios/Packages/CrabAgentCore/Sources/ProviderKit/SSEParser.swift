import Foundation

/// Incremental SSE parser. Feed raw bytes; receive complete events. Handles
/// UTF-8 split across chunks, multi-line `data:`, comments, and `event:`
/// fields. Never treats EOF as a terminal event — the adapter decides
/// whether the stream completed based on protocol semantics.
public struct SSEParser: Sendable {
    private var buffer = Data()
    private var pendingEvent: String?
    private var pendingData: [String] = []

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
    /// line are retained for the next call. Because `0x0A` never appears
    /// inside any multi-byte UTF-8 sequence, each `\n`-delimited slice is
    /// decoded directly without a stateful decoder that could wedge on an
    /// invalid byte.
    public mutating func feed(_ chunk: Data) -> [Event] {
        guard !chunk.isEmpty else { return [] }
        let searchStart = buffer.endIndex
        buffer.append(chunk)
        var events: [Event] = []
        var scanFrom = searchStart
        while scanFrom < buffer.endIndex,
              let lineEnd = buffer[scanFrom...].firstIndex(of: 0x0A) {
            let lineData = buffer[buffer.startIndex..<lineEnd]
            buffer.removeSubrange(buffer.startIndex...lineEnd)
            scanFrom = buffer.startIndex
            var line = String(decoding: lineData, as: UTF8.self)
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

    /// Reads `URLSession.AsyncBytes` into a reusable line buffer and yields
    /// complete SSE events without per-byte `Data` allocations or O(L^2) scans.
    public static func streamEvents(
        from bytes: URLSession.AsyncBytes,
        onEvent: (Event) -> Void
    ) async throws {
        var parser = SSEParser()
        var chunk: [UInt8] = []
        chunk.reserveCapacity(512)
        for try await byte in bytes {
            if Task.isCancelled { break }
            chunk.append(byte)
            if byte == 0x0A || chunk.count >= 4096 {
                for event in parser.feed(Data(chunk)) {
                    onEvent(event)
                }
                chunk.removeAll(keepingCapacity: true)
            }
        }
        if !chunk.isEmpty {
            for event in parser.feed(Data(chunk)) {
                onEvent(event)
            }
        }
        _ = parser.finish()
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
