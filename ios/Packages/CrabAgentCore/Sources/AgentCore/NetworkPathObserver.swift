import Foundation
import Network
import Observation

/// Lightweight `NWPathMonitor` wrapper that notifies desktop-link views when
/// the device switches networks (e.g. Wi-Fi ↔ 5G / Tailscale VPN) so the app
/// can immediately probe candidate URLs and reconnect SSE instead of waiting
/// for dead sockets to time out.
@MainActor
@Observable
public final class NetworkPathObserver {
    public enum InterfaceKind: String, Equatable, Sendable {
        case wifi
        case cellular
        case wired
        case other
        case offline

        public var label: String {
            switch self {
            case .wifi: return "Wi-Fi"
            case .cellular: return "蜂窝网络"
            case .wired: return "有线网络"
            case .other: return "网络"
            case .offline: return "无网络"
            }
        }
    }

    public static let shared = NetworkPathObserver()

    public private(set) var isSatisfied: Bool = true
    public private(set) var interface: InterfaceKind = .other
    public private(set) var hasTunnel: Bool = false
    /// Incremented (debounced) whenever network reachability, primary interface,
    /// or VPN/Tailscale tunnel presence actually changes.
    public private(set) var pathRevision: Int = 0

    private var monitor: NWPathMonitor?
    private let queue = DispatchQueue(label: "com.crabagent.ios.network-path", qos: .utility)
    private var started = false
    private var hasInitialSnapshot = false
    private var debounceTask: _Concurrency.Task<Void, Never>?

    public init() {}

    public func start() {
        guard !started else { return }
        started = true
        let mon = NWPathMonitor()
        mon.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            let iface: InterfaceKind
            if !satisfied {
                iface = .offline
            } else if path.usesInterfaceType(.wifi) {
                iface = .wifi
            } else if path.usesInterfaceType(.cellular) {
                iface = .cellular
            } else if path.usesInterfaceType(.wiredEthernet) {
                iface = .wired
            } else {
                iface = .other
            }
            let tunnel = satisfied && path.availableInterfaces.contains { iface in
                iface.type == .other && (iface.name.hasPrefix("utun") || iface.name.hasPrefix("ipsec"))
            }
            _Concurrency.Task { @MainActor [weak self] in
                self?.applySnapshot(satisfied: satisfied, interface: iface, hasTunnel: tunnel)
            }
        }
        mon.start(queue: queue)
        monitor = mon
    }

    public func stop() {
        debounceTask?.cancel()
        debounceTask = nil
        monitor?.cancel()
        monitor = nil
        started = false
    }

    /// Exposed for unit tests to simulate Wi-Fi ↔ 5G / VPN transitions.
    public func applySnapshot(satisfied: Bool, interface: InterfaceKind, hasTunnel: Bool, debounceMs: Int = 400) {
        let changed = !hasInitialSnapshot
            || self.isSatisfied != satisfied
            || self.interface != interface
            || self.hasTunnel != hasTunnel
        let wasInitial = !hasInitialSnapshot
        hasInitialSnapshot = true
        self.isSatisfied = satisfied
        self.interface = interface
        self.hasTunnel = hasTunnel
        guard changed, !wasInitial else { return }

        debounceTask?.cancel()
        if debounceMs <= 0 {
            pathRevision &+= 1
            return
        }
        debounceTask = _Concurrency.Task { @MainActor [weak self] in
            try? await _Concurrency.Task.sleep(for: .milliseconds(debounceMs))
            guard !_Concurrency.Task.isCancelled else { return }
            self?.pathRevision &+= 1
        }
    }
}
