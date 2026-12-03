import Foundation

/// Selection = resident set + relevance recall, under a token budget.
///
/// Deliberately simpler than `SessionMemory._ranked()` on desktop for the
/// first cut: term overlap with corpus-level generic filtering plus exact
/// entity/time hits. The *rules* are what matter and are pinned by tests:
///   - `pending` never selected; `inferred` ranks below `asserted`
///   - `allowsModelSend == false` never leaves the device, regardless of rank
///   - archived / expired never auto-recalled
///   - budget is applied by cost, resident set first
/// Vector fusion (RRF) and jieba segmentation plug in behind the same
/// interface later without changing callers.
public struct ContextSelector: Sendable {
    public struct Selection: Sendable, Equatable {
        public let resident: [Memory]
        public let recalled: [Memory]
        public var all: [Memory] { resident + recalled }
        public init(resident: [Memory], recalled: [Memory]) {
            self.resident = resident
            self.recalled = recalled
        }
    }

    public struct Limits: Sendable {
        public var residentPinned: Int
        public var residentPreferences: Int
        public var recalledCount: Int
        /// Conservative multilingual estimate: ~1 token per CJK char, ~4 chars
        /// per Latin token. Calibrate against the target model later.
        public var recalledTokenBudget: Int
        public var perEntryTokenCap: Int
        public init(
            residentPinned: Int = 6, residentPreferences: Int = 3, recalledCount: Int = 8,
            recalledTokenBudget: Int = 600, perEntryTokenCap: Int = 180
        ) {
            self.residentPinned = residentPinned
            self.residentPreferences = residentPreferences
            self.recalledCount = recalledCount
            self.recalledTokenBudget = recalledTokenBudget
            self.perEntryTokenCap = perEntryTokenCap
        }
    }

    public let limits: Limits

    public init(limits: Limits = Limits()) {
        self.limits = limits
    }

    public func select(query: String, from memories: [Memory], now: Date) -> Selection {
        let eligible = memories.filter { $0.isRecallable(now: now) }

        let pinnedProfiles = eligible
            .filter { $0.layer == .profile && $0.pinned }
            .sorted(by: residentOrder)
            .prefix(limits.residentPinned)
        let communicationPrefs = eligible
            .filter { $0.layer == .preference && $0.confidence == .asserted }
            .sorted(by: residentOrder)
            .prefix(limits.residentPreferences)
        let resident = Array(pinnedProfiles) + Array(communicationPrefs)

        let residentIDs = Set(resident.map(\.id))
        let queryTerms = Terms.of(query).subtracting(Terms.stops)
        let corpus = eligible.map { Terms.of($0.key + " " + $0.content) }
        let generic = Terms.genericTerms(in: corpus).union(Terms.stops)

        var scored: [(Memory, Double)] = []
        for memory in eligible where !residentIDs.contains(memory.id) {
            let memoryTerms = Terms.of(memory.key + " " + memory.content)
            let topical = queryTerms.subtracting(generic)
            let hits = memoryTerms.intersection(topical)
            guard !hits.isEmpty || isTimeRelevant(memory, now: now) || isEntityHit(memory, query: query) else { continue }
            var score = Double(hits.count)
            if hits.contains(where: { $0.count >= 2 && Terms.isLatin($0) }) { score += 0.5 }
            if isEntityHit(memory, query: query) { score += 1 }
            if isTimeRelevant(memory, now: now) { score += 0.5 }
            switch memory.confidence {
            case .asserted: score += 1
            case .inferred: score += 0
            case .pending: continue
            }
            switch memory.layer {
            case .state: score += 0.3
            case .episode: score += 0
            case .profile, .preference: score += 0.2
            }
            score += recencyBoost(memory, now: now)
            scored.append((memory, score))
        }

        var budget = limits.recalledTokenBudget
        var picked: [Memory] = []
        for (memory, _) in scored.sorted(by: { $0.1 > $1.1 }) {
            let cost = Terms.estimateTokens(memory.content, cap: limits.perEntryTokenCap)
            guard cost <= budget else { continue }
            picked.append(memory)
            budget -= cost
            if picked.count >= limits.recalledCount { break }
        }
        return Selection(resident: Array(resident), recalled: picked)
    }

    private func residentOrder(_ a: Memory, _ b: Memory) -> Bool {
        if a.layer != b.layer { return a.layer == .profile }
        return (a.lastConfirmedAt ?? .distantPast) > (b.lastConfirmedAt ?? .distantPast)
    }

    private func isTimeRelevant(_ m: Memory, now: Date) -> Bool {
        guard m.layer == .state, let until = m.validUntil else { return false }
        let horizon = now.addingTimeInterval(3 * 86_400)
        return until <= horizon
    }

    private func isEntityHit(_ m: Memory, query: String) -> Bool {
        let lowered = query.lowercased()
        return m.key.split(separator: "/").last.map { lowered.contains($0.lowercased()) } ?? false
    }

    private func recencyBoost(_ m: Memory, now: Date) -> Double {
        guard m.layer == .episode, let confirmed = m.lastConfirmedAt else { return 0 }
        let days = now.timeIntervalSince(confirmed) / 86_400
        return max(0, 0.4 - days * 0.01)
    }
}

/// Lightweight tokenizer for selection. Chinese runs become overlapping
/// bigrams (same granularity desktop's jieba fallback produces for short
/// phrases); Latin words are kept whole and lowercased. Generic-term
/// filtering is corpus-derived like desktop's `_bigram_df`.
public enum Terms {
    public static func of(_ text: String) -> Set<String> {
        var out = Set<String>()
        var latin = ""
        var cjk: [Character] = []
        func flushLatin() {
            if latin.count >= 2 { out.insert(latin.lowercased()) }
            latin = ""
        }
        func flushCJK() {
            if cjk.count == 1 { out.insert(String(cjk[0])) }
            for i in 0..<max(0, cjk.count - 1) {
                out.insert(String(cjk[i...i + 1]))
            }
            cjk = []
        }
        for ch in text.lowercased() {
            if let v = ch.unicodeScalars.first?.value, v >= 0x4E00 && v <= 0x9FFF {
                flushLatin()
                cjk.append(ch)
            } else if ch.isLetter || ch.isNumber || ch == "_" {
                if !cjk.isEmpty { flushCJK() }
                latin.append(ch)
            } else {
                flushLatin()
                flushCJK()
            }
        }
        flushLatin()
        flushCJK()
        return out
    }

    /// A term present in ≥ 25% of the corpus is generic ("项目", "开会") and
    /// cannot carry a hit on its own. Small corpora use a floor of 2 docs.
    public static func genericTerms(in corpus: [Set<String>]) -> Set<String> {
        guard corpus.count >= 4 else { return [] }
        var df: [String: Int] = [:]
        for doc in corpus { for t in doc { df[t, default: 0] += 1 } }
        let threshold = max(2, Int(Double(corpus.count) * 0.25))
        return Set(df.filter { $0.value >= threshold }.keys)
    }

    /// Bigrams that never carry a topic on their own (mirrors desktop
    /// `_STOP_BIGRAMS` in spirit; kept small because corpus-level df
    /// filtering handles the long tail).
    public static let stops: Set<String> = [
        "一个", "这个", "那个", "问题", "需要", "可以", "应该", "我们", "你们", "他们", "一下", "一些",
        "什么", "怎么", "为什么", "是否", "不要", "没有", "就是", "还是", "但是", "因为", "所以",
        "如果", "然后", "现在", "之后", "之前", "时候", "开始", "进行", "使用", "提供", "支持",
        "帮我", "看看", "有没", "没有", "不用", "好的", "行吧", "好吧", "可以", "那行", "谢谢",
        "继续", "知道", "明白", "懂了", "等等", "等一下", "等下", "先不", "算了", "后续", "接着",
        "随后", "后面", "前面", "刚才", "刚刚", "接下来", "以后", "当时", "原来", "本来",
    ]

    public static func isLatin(_ s: String) -> Bool {
        s.unicodeScalars.allSatisfy { $0.value < 0x80 }
    }

    public static func estimateTokens(_ text: String, cap: Int) -> Int {
        var tokens = 0
        for scalar in text.unicodeScalars {
            tokens += (scalar.value >= 0x4E00 && scalar.value <= 0x9FFF) ? 1 : 0
        }
        let latinChars = text.unicodeScalars.filter { $0.value < 0x80 && $0.value != 0x20 }.count
        tokens += latinChars / 4
        return min(tokens, cap)
    }
}
