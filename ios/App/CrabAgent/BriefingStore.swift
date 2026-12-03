import AgentCore
import ContextLayer
import Foundation
import Observation

/// State for one opened reminder → briefing card. The local half is built
/// synchronously from data already on the device; the model half is best
/// effort and clearly labelled when unavailable.
@MainActor
@Observable
final class BriefingStore {
    enum Phase: Equatable {
        case idle
        case generating
        case ready
        case noProvider
        case failed(String)
    }

    struct Opened: Identifiable, Equatable {
        let id: String
        var local: Briefing.LocalBrief
        static func == (l: Opened, r: Opened) -> Bool { l.id == r.id && l.local == r.local }
    }

    private(set) var opened: Opened?
    private(set) var phase: Phase = .idle
    private(set) var suggestions: [Briefing.Suggestion] = []
    private(set) var feedback: [UUID: Briefing.Feedback] = [:]
    /// Set when the user asked for a reminder from a suggestion; the Today
    /// view presents the editor pre-filled and consumes it.
    private(set) var pendingReminder: ReminderDraft?

    /// Wiring set by the app at startup (keeps the store free of UI deps).
    var modelConfigured: Bool = false
    var service: BriefingService = BriefingService(transport: nil)
    var memoryProvider: () async -> [Memory] = { [] }

    func open(_ local: Briefing.LocalBrief, id: String) {
        opened = .init(id: id, local: local)
        suggestions = []
        phase = .idle
        Task { await generate() }
    }

    func close() { opened = nil }

    func generate() async {
        guard let current = opened else { return }
        guard case .idle = phase else { return }
        guard modelConfigured else { phase = .noProvider; return }
        phase = .generating
        let memories = await memoryProvider()
        let outcome = await service.generate(local: current.local, memories: memories)
        guard opened?.id == current.id else { return }
        switch outcome {
        case .suggestions(let list): suggestions = list; phase = .ready
        case .noProvider: phase = .noProvider
        case .failed(let reason): phase = .failed(reason)
        }
    }

    func retry() { phase = .idle; Task { await generate() } }

    func mark(_ id: UUID, _ f: Briefing.Feedback) { feedback[id] = f }

    func requestReminder(_ draft: ReminderDraft) { pendingReminder = draft }
    func consumeReminder() -> ReminderDraft? { defer { pendingReminder = nil }; return pendingReminder }
}
