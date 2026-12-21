import AgentCore
import Contacts
import Foundation
import Observation

/// On-demand, query-scoped Contacts lookup.
///
/// Privacy invariant: never triggers TCC prompts from the model path, never
/// exports the full address book, and caps every query to at most 5 matches.
@MainActor
@Observable
final class SystemContacts: ContactSearching {
    enum AccessState: Equatable {
        case notDetermined
        case authorized
        case limited
        case denied

        var title: String {
            switch self {
            case .notDetermined: "未开启"
            case .authorized: "已开启"
            case .limited: "仅部分联系人"
            case .denied: "已在系统关闭"
            }
        }
    }

    enum Failure: LocalizedError {
        case notAuthorized
        case queryFailed

        var errorDescription: String? {
            switch self {
            case .notAuthorized:
                "尚未开启通讯录权限。请前往「设置 → 系统能力」开启后再试。"
            case .queryFailed:
                "暂时无法查询通讯录，请稍后再试。"
            }
        }
    }

    private(set) var accessState: AccessState = .notDetermined

    var isAuthorizedForContacts: Bool {
        accessState == .authorized || accessState == .limited
    }

    init() {
        refreshAuthorization()
    }

    func refreshAuthorization() {
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized:
            accessState = .authorized
        case .limited:
            accessState = .limited
        case .denied, .restricted:
            accessState = .denied
        default:
            accessState = .notDetermined
        }
    }

    func requestAccess() async -> Bool {
        let granted = await Self.requestContactsAccessOffMain()
        refreshAuthorization()
        return granted || isAuthorizedForContacts
    }

    /// `nonisolated` on purpose: TCC invokes `CNContactStore.requestAccess`'s
    /// completion handler on a background queue.
    private nonisolated static func requestContactsAccessOffMain() async -> Bool {
        let store = CNContactStore()
        return await withCheckedContinuation { continuation in
            store.requestAccess(for: .contacts) { ok, _ in
                continuation.resume(returning: ok)
            }
        }
    }

    func searchContacts(query: String, limit: Int) async throws -> [ContactMatch] {
        refreshAuthorization()
        guard isAuthorizedForContacts else { throw Failure.notAuthorized }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let cap = min(5, max(1, limit))

        return try await _Concurrency.Task.detached(priority: .userInitiated) {
            let store = CNContactStore()
            let keys: [CNKeyDescriptor] = [
                CNContactIdentifierKey as CNKeyDescriptor,
                CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
                CNContactOrganizationNameKey as CNKeyDescriptor,
                CNContactNicknameKey as CNKeyDescriptor,
                CNContactPhoneNumbersKey as CNKeyDescriptor,
                CNContactEmailAddressesKey as CNKeyDescriptor,
                CNContactBirthdayKey as CNKeyDescriptor,
            ]
            var results: [CNContact] = []
            var seen = Set<String>()

            // 1. Primary: system name predicate (fast, indexed).
            let byName = try store.unifiedContacts(
                matching: CNContact.predicateForContacts(matchingName: trimmed),
                keysToFetch: keys
            )
            for c in byName where seen.insert(c.identifier).inserted {
                results.append(c)
                if results.count >= cap { break }
            }

            // 2. Fallback: organization / nickname substring match (bounded scan).
            if results.count < cap {
                let lower = trimmed.lowercased()
                let request = CNContactFetchRequest(keysToFetch: keys)
                try store.enumerateContacts(with: request) { contact, stop in
                    guard seen.insert(contact.identifier).inserted else { return }
                    let orgMatch = contact.organizationName.lowercased().contains(lower)
                    let nickMatch = contact.nickname.lowercased().contains(lower)
                    let emailMatch = contact.emailAddresses.contains { ($0.value as String).lowercased().contains(lower) }
                    if orgMatch || nickMatch || emailMatch {
                        results.append(contact)
                        if results.count >= cap { stop.pointee = true }
                    }
                }
            }

            let formatter = CNContactFormatter()
            formatter.style = .fullName
            return results.prefix(cap).map { c in
                let fullName = formatter.string(from: c)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let displayName = (fullName?.isEmpty == false)
                    ? fullName!
                    : (!c.nickname.isEmpty ? c.nickname : (!c.organizationName.isEmpty ? c.organizationName : "未命名联系人"))
                let bday: String? = c.birthday.flatMap { comps -> String? in
                    guard let m = comps.month, let d = comps.day else { return nil }
                    if let y = comps.year, y > 1900 { return "\(y)-\(String(format: "%02d", m))-\(String(format: "%02d", d))" }
                    return "\(m)月\(d)日"
                }
                return ContactMatch(
                    id: c.identifier,
                    fullName: displayName,
                    organization: c.organizationName.isEmpty ? nil : c.organizationName,
                    phones: c.phoneNumbers.map { $0.value.stringValue },
                    emails: c.emailAddresses.map { $0.value as String },
                    birthday: bday
                )
            }
        }.value
    }
}
