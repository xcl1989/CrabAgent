import CoreSpotlight
import Foundation
import UniformTypeIdentifiers
import WorkStore

/// Incremental CoreSpotlight indexer for Notes and archived Conversation
/// summaries (upgrade design Phase 3.4).
///
/// Privacy rule: NEVER indexes personal memories, calendar details, or
/// unarchived raw chat transcripts.
enum SpotlightIndexer {
    static let noteDomain = "com.crabagent.ios.note"
    static let conversationDomain = "com.crabagent.ios.conversation"

    static func index(note: Note) {
        let attrs = CSSearchableItemAttributeSet(contentType: .text)
        attrs.title = note.title
        attrs.contentDescription = String(note.body.prefix(300))
        attrs.keywords = note.tags + note.people
        let item = CSSearchableItem(
            uniqueIdentifier: "note:\(note.id)",
            domainIdentifier: noteDomain,
            attributeSet: attrs
        )
        CSSearchableIndex.default().indexSearchableItems([item])
    }

    static func removeNote(id: String) {
        CSSearchableIndex.default().deleteSearchableItems(withIdentifiers: ["note:\(id)"])
    }

    static func index(conversation: Conversation) {
        guard let summary = conversation.summary, !summary.isEmpty else { return }
        let attrs = CSSearchableItemAttributeSet(contentType: .text)
        attrs.title = conversation.title
        attrs.contentDescription = summary
        attrs.keywords = conversation.tags
        let item = CSSearchableItem(
            uniqueIdentifier: "conv:\(conversation.id)",
            domainIdentifier: conversationDomain,
            attributeSet: attrs
        )
        CSSearchableIndex.default().indexSearchableItems([item])
    }

    static func reindexAll(notes: [Note], conversations: [Conversation]) {
        CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: [noteDomain, conversationDomain]) { _ in
            var items: [CSSearchableItem] = []
            for note in notes {
                let attrs = CSSearchableItemAttributeSet(contentType: .text)
                attrs.title = note.title
                attrs.contentDescription = String(note.body.prefix(300))
                attrs.keywords = note.tags + note.people
                items.append(CSSearchableItem(uniqueIdentifier: "note:\(note.id)", domainIdentifier: noteDomain, attributeSet: attrs))
            }
            for conv in conversations where conv.summary?.isEmpty == false {
                let attrs = CSSearchableItemAttributeSet(contentType: .text)
                attrs.title = conv.title
                attrs.contentDescription = conv.summary
                attrs.keywords = conv.tags
                items.append(CSSearchableItem(uniqueIdentifier: "conv:\(conv.id)", domainIdentifier: conversationDomain, attributeSet: attrs))
            }
            if !items.isEmpty {
                CSSearchableIndex.default().indexSearchableItems(items)
            }
        }
    }

    enum Target: Equatable {
        case note(String)
        case conversation(String)
    }

    static func parse(activity: NSUserActivity) -> Target? {
        guard activity.activityType == CSSearchableItemActionType,
              let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return nil }
        if id.hasPrefix("note:") { return .note(String(id.dropFirst(5))) }
        if id.hasPrefix("conv:") { return .conversation(String(id.dropFirst(5))) }
        return nil
    }
}
