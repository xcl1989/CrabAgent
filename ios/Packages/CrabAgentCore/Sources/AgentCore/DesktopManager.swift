import Foundation

// MARK: - Multiple desktops

public enum DesktopPlatform: String, Equatable, Sendable {
    case mac
    case windows
    case linux
    case unknown

    public var iconName: String {
        switch self {
        case .mac: return "laptopcomputer"
        case .windows: return "pc"
        case .linux: return "server.rack"
        case .unknown: return "desktopcomputer"
        }
    }

    public var label: String {
        switch self {
        case .mac: return "Mac"
        case .windows: return "Windows"
        case .linux: return "Linux"
        case .unknown: return "电脑"
        }
    }
}

/// Pending approval or input request tagged with its originating desktop so
/// multi-desktop views can display and resolve requests across all paired computers.
public struct AggregatedDesktopRequest: Identifiable, Sendable {
    public let desktopID: UUID
    public let desktopName: String
    public let desktopShortName: String
    public let platformIcon: String
    public let request: DesktopRequest
    public var id: String { "\(desktopID.uuidString)-\(request.requestKey)" }

    public init(
        desktopID: UUID,
        desktopName: String,
        desktopShortName: String,
        platformIcon: String,
        request: DesktopRequest
    ) {
        self.desktopID = desktopID
        self.desktopName = desktopName
        self.desktopShortName = desktopShortName
        self.platformIcon = platformIcon
        self.request = request
    }
}

/// One paired desktop. The phone may know several (home PC, office Mac) and
/// the assistant asks which one when it hands work off.
public struct PairedDesktop: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public var name: String
    public var link: DesktopLinkConfig

    public init(id: UUID = UUID(), name: String, link: DesktopLinkConfig) {
        self.id = id
        self.name = name
        self.link = link
    }

    /// Best-effort OS inference from workspace path and device name so Windows
    /// and Linux hosts get accurate icons and labels instead of hardcoded "Mac".
    public var inferredPlatform: DesktopPlatform {
        let ws = link.defaultWorkspace.trimmingCharacters(in: .whitespacesAndNewlines)
        if ws.contains("\\") { return .windows }
        if ws.count >= 2 {
            let chars = Array(ws)
            if chars[0].isLetter && chars[1] == ":" { return .windows }
        }
        if ws.hasPrefix("/Users/") { return .mac }
        if ws.hasPrefix("/home/") || ws.hasPrefix("/root/") { return .linux }
        let lower = name.lowercased()
        if lower.contains("mac") || lower.contains("mbp") || lower.contains("imac") { return .mac }
        if lower.contains("win") || lower.contains("pc") { return .windows }
        if lower.contains("linux") || lower.contains("ubuntu") || lower.contains("debian") { return .linux }
        return .unknown
    }

    public var platformIconName: String { inferredPlatform.iconName }
    public var platformLabel: String { inferredPlatform.label }

    /// Concise display name for switcher chips: strips Tailscale MagicDNS suffixes
    /// (`host.tailxxxx.ts.net` -> `host`) while keeping custom user names intact.
    public var shortDisplayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return link.serverURL.host ?? "电脑" }
        let lower = trimmed.lowercased()
        if lower.hasSuffix(".ts.net"), let dot = trimmed.firstIndex(of: "."), dot > trimmed.startIndex {
            return String(trimmed[..<dot])
        }
        return trimmed
    }
}

/// Owns every desktop the phone is paired with. The active one is what the
/// "桌面" tab and notifications default to; the assistant's handoff tool
/// presents the whole list so the user can pick.
@MainActor
@Observable
public final class DesktopManager {
    public private(set) var desktops: [PairedDesktop] = []
    public private(set) var activeID: UUID?
    /// Per-desktop link objects, keyed by desktop id. Created lazily.
    @ObservationIgnored private var links: [UUID: DesktopLink] = [:]
    @ObservationIgnored private var lastInactiveRefreshAt: Date?
    private let transport: any DesktopTransport
    private let store: any DesktopManagerStore
    private let deviceName: String

    public init(
        transport: any DesktopTransport = URLSessionDesktopTransport(),
        store: any DesktopManagerStore = KeychainDesktopManagerStore(),
        deviceName: String = "iPhone"
    ) {
        self.transport = transport
        self.store = store
        self.deviceName = deviceName
        desktops = store.load()
        activeID = store.loadActive() ?? desktops.first?.id
    }

    public var active: PairedDesktop? { desktops.first { $0.id == activeID } }

    public var hasDesktop: Bool { !desktops.isEmpty }

    public func link(for desktop: PairedDesktop) -> DesktopLink {
        if let existing = links[desktop.id] { return existing }
        let backing = ManagedDesktopLinkStore(desktopID: desktop.id, initial: desktop.link, managerStore: store)
        let created = DesktopLink(transport: transport, store: backing, deviceName: deviceName)
        let desktopID = desktop.id
        created.onConfigChanged = { [weak self] updated in
            self?.updateConfig(desktopID, updated)
        }
        links[desktop.id] = created
        return created
    }

    public var activeLink: DesktopLink? { active.map(link(for:)) }

    public func link(for id: UUID) -> DesktopLink? {
        guard let desktop = desktops.first(where: { $0.id == id }) else { return nil }
        return link(for: desktop)
    }

    public var allLinks: [(desktop: PairedDesktop, link: DesktopLink)] {
        desktops.map { ($0, link(for: $0)) }
    }

    /// Combined pending approval/input requests across every paired desktop.
    public var totalPendingApprovals: Int {
        desktops.reduce(0) { $0 + link(for: $1).requests.count }
    }

    /// Combined active agents currently running across every paired desktop.
    public var totalRunningAgents: Int {
        desktops.reduce(0) { $0 + link(for: $1).runningAgents.count }
    }

    /// Count of paired desktops currently confirmed reachable.
    public var onlineDesktopCount: Int {
        desktops.reduce(0) { count, d in
            if case .reachable = link(for: d).reachability, link(for: d).config != nil {
                return count + 1
            }
            return count
        }
    }

    /// Pending requests across all paired desktops, active desktop first.
    public var allPendingRequests: [AggregatedDesktopRequest] {
        let ordered = desktops.sorted { lhs, rhs in
            if lhs.id == activeID { return true }
            if rhs.id == activeID { return false }
            return false
        }
        var out: [AggregatedDesktopRequest] = []
        for d in ordered {
            let dLink = link(for: d)
            for req in dLink.requests {
                out.append(AggregatedDesktopRequest(
                    desktopID: d.id,
                    desktopName: d.name,
                    desktopShortName: d.shortDisplayName,
                    platformIcon: d.platformIconName,
                    request: req
                ))
            }
        }
        return out
    }

    /// Pending requests belonging to paired desktops other than the currently active one.
    public var otherDesktopPendingRequests: [AggregatedDesktopRequest] {
        allPendingRequests.filter { $0.desktopID != activeID }
    }

    /// Probe every paired desktop concurrently.
    public func probeAll(timeout: TimeInterval = 6.0) async {
        let targets = allLinks.filter { $0.link.config != nil }
        guard !targets.isEmpty else { return }
        await withTaskGroup(of: Void.self) { group in
            for (_, dLink) in targets {
                group.addTask {
                    await dLink.probe(timeout: timeout, silent: true)
                }
            }
        }
    }

    /// Probe (when offline/checking) and refresh every paired desktop concurrently
    /// so badges, multi-device status dots, and cross-desktop approvals stay live.
    public func refreshAll(force: Bool = false) async {
        let targets = allLinks.filter { $0.link.config != nil }
        guard !targets.isEmpty else { return }
        await withTaskGroup(of: Void.self) { group in
            for (_, dLink) in targets {
                group.addTask {
                    let needsProbe = await MainActor.run {
                        if case .reachable = dLink.reachability { return false }
                        return true
                    }
                    if needsProbe {
                        await dLink.probe(timeout: 6.0, silent: true)
                    }
                    let isReachable = await MainActor.run {
                        if case .reachable = dLink.reachability { return true }
                        return false
                    }
                    if isReachable {
                        await dLink.refresh(force: force)
                    }
                }
            }
        }
    }

    /// Concurrently probe & refresh all non-active desktops without blocking the active one.
    /// Applies a short cooldown (`minInterval`) when `force == false` so rapid
    /// back-and-forth switching never hammers offline or recently checked hosts.
    public func refreshInactiveDesktops(force: Bool = false, minInterval: TimeInterval = 15) async {
        let now = Date()
        if !force, let last = lastInactiveRefreshAt, now.timeIntervalSince(last) < minInterval {
            return
        }
        let currentActive = activeID
        let targets = allLinks.filter { $0.desktop.id != currentActive && $0.link.config != nil }
        guard !targets.isEmpty else { return }
        lastInactiveRefreshAt = now
        await withTaskGroup(of: Void.self) { group in
            for (_, dLink) in targets {
                group.addTask {
                    let skipProbe = await MainActor.run {
                        guard !force, case .reachable = dLink.reachability,
                              let probedAt = dLink.lastProbedAt else { return false }
                        return Date().timeIntervalSince(probedAt) < minInterval
                    }
                    if !skipProbe {
                        await dLink.probe(timeout: 6.0, silent: true)
                    }
                    let isReachable = await MainActor.run {
                        if case .reachable = dLink.reachability { return true }
                        return false
                    }
                    if isReachable {
                        await dLink.refresh(force: force)
                    }
                }
            }
        }
    }

    public func desktop(matchingHost host: String) -> PairedDesktop? {
        let target = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !target.isEmpty else { return nil }
        return desktops.first {
            $0.link.serverURL.host?.lowercased() == target
                || $0.link.candidateURLs.contains { $0.host?.lowercased() == target }
                || $0.name.lowercased() == target
                || $0.shortDisplayName.lowercased() == target
        }
    }

    /// Add (or replace) a desktop after a successful pairing. The paired
    /// address is the one that answered during probing. Returns the stored
    /// entry so callers can refer to its id.
    @discardableResult
    public func add(name: String, config: DesktopLinkConfig) -> PairedDesktop {
        let desktop = PairedDesktop(name: name.isEmpty ? "桌面端" : name, link: config)
        desktops.removeAll { $0.link.serverURL == config.serverURL }
        desktops.append(desktop)
        if activeID == nil { activeID = desktop.id }
        persist()
        return desktop
    }

    public func remove(_ id: UUID) {
        desktops.removeAll { $0.id == id }
        links[id] = nil
        if activeID == id { activeID = desktops.first?.id }
        persist()
    }

    public func rename(_ id: UUID, to name: String) {
        guard let index = desktops.firstIndex(where: { $0.id == id }) else { return }
        desktops[index].name = name
        persist()
    }

    public func setActive(_ id: UUID) {
        guard desktops.contains(where: { $0.id == id }) else { return }
        activeID = id
        store.saveActive(id)
    }

    public func updateConfig(_ id: UUID, _ config: DesktopLinkConfig) {
        guard let index = desktops.firstIndex(where: { $0.id == id }) else { return }
        desktops[index].link = config
        persist()
    }

    public func updateAddresses(_ id: UUID, primary: URL, alternates: [URL] = []) {
        guard let index = desktops.firstIndex(where: { $0.id == id }) else { return }
        var updated = desktops[index].link
        var merged = [primary]
        for u in alternates where !merged.contains(u) { merged.append(u) }
        updated.serverURL = primary
        updated.serverURLs = merged
        desktops[index].link = updated
        if let existingLink = links[id] {
            existingLink.updateAddresses(primary: primary, alternates: alternates)
        } else {
            persist()
        }
    }

    private func persist() {
        store.save(desktops)
        if let activeID { store.saveActive(activeID) }
    }
}

// MARK: - Storage for multiple desktops

public protocol DesktopManagerStore: Sendable {
    func load() -> [PairedDesktop]
    func save(_ desktops: [PairedDesktop])
    func loadActive() -> UUID?
    func saveActive(_ id: UUID)
}

/// Stores multiple paired desktops with their device tokens isolated in the
/// Keychain (one item per desktop id) and only non-secret metadata in
/// `UserDefaults`. Falls back to in-process memory when the Keychain is
/// unavailable (unsigned simulator builds). Automatically migrates any
/// legacy `DefaultsDesktopManagerStore` entries that carried plaintext tokens.
public final class KeychainDesktopManagerStore: DesktopManagerStore, @unchecked Sendable {
    private let service: String
    private let key: String
    private let activeKey: String
    private let defaults: UserDefaults
    private let lock = NSLock()
    private var fallbackTokens: [UUID: String] = [:]

    public init(
        service: String = "com.crabagent.ios.desktop-link",
        defaults: UserDefaults = .standard,
        key: String = "com.crabagent.ios.desktops"
    ) {
        self.service = service
        self.defaults = defaults
        self.key = key
        self.activeKey = key + ".active"
    }

    public func load() -> [PairedDesktop] {
        guard let data = defaults.data(forKey: key),
              var decoded = try? JSONDecoder().decode([PairedDesktop].self, from: data) else { return [] }
        var migrated = false
        for i in decoded.indices {
            let legacyToken = decoded[i].link.token
            if !legacyToken.isEmpty {
                _ = writeToken(legacyToken, for: decoded[i].id)
                migrated = true
            } else if let token = readToken(for: decoded[i].id) {
                decoded[i].link.token = token
            }
        }
        if migrated {
            // Strip plaintext tokens from UserDefaults immediately.
            persistMetadataOnly(decoded)
        }
        return decoded
    }

    public func save(_ desktops: [PairedDesktop]) {
        let oldIDs: Set<UUID> = {
            guard let data = defaults.data(forKey: key),
                  let old = try? JSONDecoder().decode([PairedDesktop].self, from: data) else { return [] }
            return Set(old.map(\.id))
        }()
        let newIDs = Set(desktops.map(\.id))
        for removed in oldIDs.subtracting(newIDs) {
            deleteToken(for: removed)
        }
        for desktop in desktops where !desktop.link.token.isEmpty {
            _ = writeToken(desktop.link.token, for: desktop.id)
        }
        persistMetadataOnly(desktops)
    }

    public func loadActive() -> UUID? {
        defaults.string(forKey: activeKey).flatMap(UUID.init(uuidString:))
    }

    public func saveActive(_ id: UUID) {
        defaults.set(id.uuidString, forKey: activeKey)
    }

    private func persistMetadataOnly(_ desktops: [PairedDesktop]) {
        let sanitized = desktops.map { d -> PairedDesktop in
            var copy = d
            copy.link.token = ""
            return copy
        }
        if let data = try? JSONEncoder().encode(sanitized) {
            defaults.set(data, forKey: key)
        }
    }

    private func account(for id: UUID) -> String { "desktop.\(id.uuidString.lowercased())" }

    private func readToken(for id: UUID) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account(for: id),
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data {
            // Migrate existing items from WhenUnlocked to AfterFirstUnlock in-place.
            let target: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account(for: id),
            ]
            let attrs: [String: Any] = [kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
            SecItemUpdate(target as CFDictionary, attrs as CFDictionary)
            return String(data: data, encoding: .utf8)
        }
        lock.lock(); defer { lock.unlock() }
        return fallbackTokens[id]
    }

    private func writeToken(_ token: String, for id: UUID) -> Bool {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account(for: id),
        ]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = Data(token.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecSuccess { return true }
        lock.lock(); fallbackTokens[id] = token; lock.unlock()
        return true
    }

    private func deleteToken(for id: UUID) {
        lock.lock(); fallbackTokens[id] = nil; lock.unlock()
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account(for: id),
        ]
        SecItemDelete(query as CFDictionary)
    }
}

/// ``UserDefaults``-backed store for UI tests and unsigned simulator builds.
public final class DefaultsDesktopManagerStore: DesktopManagerStore, @unchecked Sendable {
    private let key: String
    private let activeKey: String
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard, key: String = "com.crabagent.ios.desktops") {
        self.defaults = defaults
        self.key = key
        self.activeKey = key + ".active"
    }

    public func load() -> [PairedDesktop] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([PairedDesktop].self, from: data)) ?? []
    }

    public func save(_ desktops: [PairedDesktop]) {
        guard let data = try? JSONEncoder().encode(desktops) else { return }
        defaults.set(data, forKey: key)
    }

    public func loadActive() -> UUID? {
        defaults.string(forKey: activeKey).flatMap(UUID.init(uuidString:))
    }

    public func saveActive(_ id: UUID) {
        defaults.set(id.uuidString, forKey: activeKey)
    }
}

/// Presents one desktop's config to its `DesktopLink` and recovers the Keychain
/// token from `DesktopManagerStore` if the app was prewarmed while locked.
final class ManagedDesktopLinkStore: DesktopLinkStore, @unchecked Sendable {
    private let lock = NSLock()
    private let desktopID: UUID
    private let managerStore: any DesktopManagerStore
    private var cfg: DesktopLinkConfig?

    init(desktopID: UUID, initial: DesktopLinkConfig, managerStore: any DesktopManagerStore) {
        self.desktopID = desktopID
        self.managerStore = managerStore
        self.cfg = initial
    }

    func load() -> DesktopLinkConfig? {
        lock.lock()
        let current = cfg
        lock.unlock()
        if let current, !current.token.isEmpty {
            return current
        }
        if let fresh = managerStore.load().first(where: { $0.id == desktopID }), !fresh.link.token.isEmpty {
            lock.lock()
            var merged = current ?? fresh.link
            merged.token = fresh.link.token
            cfg = merged
            lock.unlock()
            return merged
        }
        return current
    }

    func save(_ config: DesktopLinkConfig) -> Bool {
        lock.lock()
        cfg = config
        lock.unlock()
        return true
    }

    func clear() -> Bool {
        lock.lock()
        cfg = nil
        lock.unlock()
        return true
    }
}
