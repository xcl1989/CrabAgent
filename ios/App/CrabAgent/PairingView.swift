import AgentCore
import AVFoundation
import SwiftUI

/// Scan the desktop's pairing QR. The QR carries a one-time code and (usually)
/// the server address; the phone redeems it for a device token and never sees
/// the user's password.
struct PairingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let initialCode: String?
    let initialServers: [URL]
    @State private var scannedCode: String?
    @State private var serverText = ""
    @State private var serversFromQR: [URL] = []
    @State private var cameraState: QRScanner.CameraState = .idle
    @State private var working = false
    @State private var error: String?

    init(initialCode: String? = nil, initialServers: [URL] = []) {
        self.initialCode = initialCode
        self.initialServers = initialServers
    }

    var body: some View {
        NavigationStack {
            Form {
                if let scannedCode {
                    Section("已识别配对码") {
                        Text(scannedCode).font(.system(.body, design: .monospaced))
                        if !serversFromQR.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("自动检测以下地址：").font(.caption).foregroundStyle(.secondary)
                                ForEach(serversFromQR, id: \.absoluteString) { url in
                                    HStack(spacing: 6) {
                                        Text(Self.addressTag(url))
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 6).padding(.vertical, 2)
                                            .background(Color.teal.opacity(0.14), in: Capsule())
                                            .foregroundStyle(.teal)
                                        Text(url.absoluteString)
                                            .font(.caption.monospaced())
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        TextField("手动指定地址（可选，留空自动匹配）", text: $serverText)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .keyboardType(.URL)
                        Button {
                            Task { await redeem() }
                        } label: {
                            HStack(spacing: 8) {
                                if working {
                                    ProgressView()
                                    Text("正在自动匹配并连接…")
                                } else {
                                    Text("连接这台电脑")
                                }
                            }
                        }
                        .disabled(working || serverCandidates.isEmpty)
                        Button("重新扫码") {
                            self.scannedCode = nil
                            serversFromQR = []
                            error = nil
                        }
                        .disabled(working)
                        if let error { Text(error).foregroundStyle(.red).font(.footnote) }
                    }
                } else {
                    Section {
                        ZStack {
                            QRScanner(
                                onScan: { code, servers in
                                    scannedCode = code
                                    serversFromQR = servers
                                },
                                onState: { cameraState = $0 }
                            )
                            cameraOverlay
                        }
                        .frame(height: 260)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .listRowInsets(EdgeInsets())
                    } header: { Text("扫码配对") } footer: {
                        Text("在电脑上打开 CrabAgent → 设置 →「手机联动」→「生成二维码」，然后用这里扫描。二维码里已带服务器地址，不用手输。")
                    }
                    if cameraState == .denied {
                        Section {
                            Button("相机权限被拒绝，去系统设置里允许") { openCameraSettings() }
                        }
                    }
                    Section("手动输入") {
                        TextField("配对码", text: $manualCode).font(.system(.body, design: .monospaced))
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        TextField("桌面地址（如 https://…ts.net 或 http://<主机>:5210）", text: $serverText)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .keyboardType(.URL)
                        Button {
                            Task { await redeem(codeOverride: manualCode) }
                        } label: {
                            HStack(spacing: 8) {
                                if working {
                                    ProgressView()
                                    Text("正在连接…")
                                } else {
                                    Text("连接")
                                }
                            }
                        }
                        .disabled(working || manualCode.trimmingCharacters(in: .whitespaces).isEmpty || serverCandidates.isEmpty)
                        if let error { Text(error).foregroundStyle(.red).font(.footnote) }
                    }
                }
            }
            .navigationTitle("连接桌面")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .interactiveDismissDisabled(working)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.disabled(working)
                }
            }
            .onAppear {
                if scannedCode == nil, let initialCode, !initialCode.isEmpty {
                    serversFromQR = initialServers
                    scannedCode = initialCode
                }
            }
            .onChange(of: scannedCode) { _, code in
                guard code != nil, error == nil else { return }
                if !serversFromQR.isEmpty {
                    // The QR carried addresses: probe them and redeem on the
                    // first that answers. The user never picks one.
                    Task { await redeem() }
                } else {
                    // Desktop generated the code before saving an address.
                    // Say so instead of leaving an empty field to guess at.
                    error = "这个二维码没有带桌面地址。请在桌面端的 设置 →「手机联动」里填好服务器地址并重新生成，或在下方手动输入地址。"
                }
            }
        }
    }

    @State private var manualCode = ""

    /// Mirrors the scanner's state so a black preview never appears silent.
    @ViewBuilder private var cameraOverlay: some View {
        switch cameraState {
        case .requestingPermission:
            Text("正在请求相机权限…").font(.footnote).foregroundStyle(.white).padding(8)
                .background(.black.opacity(0.6), in: Capsule())
        case .denied:
            VStack(spacing: 6) {
                Image(systemName: "camera.fill").font(.title2)
                Text("相机权限被拒绝").font(.subheadline.weight(.semibold))
                Text("在下方手动输入配对码和地址").font(.caption)
            }.foregroundStyle(.white).padding()
        case .noCamera:
            Text("这台设备没有可用相机").font(.footnote).foregroundStyle(.white)
        case .failed(let why):
            Text("相机启动失败：\(why)").font(.footnote).foregroundStyle(.white).multilineTextAlignment(.center).padding()
        case .notAPairingCode:
            Text("这不是 CrabAgent 配对码").font(.footnote).foregroundStyle(.white).padding(8)
                .background(.orange.opacity(0.9), in: Capsule())
        case .idle, .running:
            EmptyView()
        }
    }

    private func openCameraSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    private static func addressTag(_ url: URL) -> String {
        let host = (url.host ?? "").lowercased()
        if host.hasSuffix(".ts.net") || host.hasPrefix("100.") { return "Tailscale" }
        if url.scheme?.lowercased() == "http" { return "局域网" }
        return "地址"
    }

    /// Candidates: anything the user explicitly typed (first), plus the QR's list.
    private var serverCandidates: [URL] {
        var out: [URL] = []
        var text = serverText.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        if !text.isEmpty {
            if text.contains("://") {
                if let typed = URL(string: text), let host = typed.host, !host.isEmpty {
                    out.append(typed)
                }
            } else {
                // Without an explicit scheme, try the more likely scheme first and
                // keep the other as a fallback so custom HTTP ports, Tailscale IPs
                // (100.x), and HTTPS reverse proxies all pair seamlessly.
                let preferHTTP = Self.looksLikePlainHTTPAddress(text)
                let schemes = preferHTTP ? ["http://", "https://"] : ["https://", "http://"]
                for scheme in schemes {
                    if let typed = URL(string: scheme + text), let host = typed.host, !host.isEmpty,
                       !out.contains(typed) {
                        out.append(typed)
                    }
                }
            }
        }
        for url in serversFromQR where !out.contains(url) {
            out.append(url)
        }
        return out
    }

    private static func looksLikePlainHTTPAddress(_ raw: String) -> Bool {
        let lower = raw.lowercased()
        if lower.hasPrefix("localhost") || lower.hasPrefix("127.") || lower.hasPrefix("192.168.")
            || lower.hasPrefix("10.") || lower.hasPrefix("100.") || lower.contains(".local")
            || lower.contains(":5210") {
            return true
        }
        // RFC1918 172.16.0.0/12
        if lower.hasPrefix("172.") {
            let parts = lower.split(separator: ".")
            if parts.count >= 2, let second = Int(parts[1]), (16...31).contains(second) {
                return true
            }
        }
        // Any explicit non-443 port (e.g. home.ddns:8080) or raw IPv4 address.
        let hostPart = lower.split(separator: "/", maxSplits: 1).first.map(String.init) ?? lower
        if let colon = hostPart.lastIndex(of: ":"), let port = Int(hostPart[hostPart.index(after: colon)...]), port != 443 {
            return true
        }
        let bareHost = hostPart.split(separator: ":", maxSplits: 1).first.map(String.init) ?? hostPart
        if !bareHost.isEmpty && bareHost.allSatisfy({ $0.isNumber || $0 == "." }) {
            return true
        }
        return false
    }

    private func redeem(codeOverride: String? = nil) async {
        let servers = serverCandidates
        guard !servers.isEmpty else { error = DesktopLinkError.serverRequired.message; return }
        let code = (codeOverride ?? scannedCode ?? "").trimmingCharacters(in: .whitespaces)
        guard !code.isEmpty else { return }
        working = true
        error = nil
        defer { working = false }
        do {
            try await model.desktop.pair(code: code, servers: servers)
            // Register with the manager and make the newly paired Mac active.
            if let cfg = model.desktop.config {
                let host = cfg.candidateURLs
                    .compactMap(\.host)
                    .first { !$0.allSatisfy { ch in ch.isNumber || ch == "." } }
                    ?? cfg.serverURL.host
                    ?? "桌面端"
                let added = model.desktops.add(name: host, config: cfg)
                model.desktops.setActive(added.id)
            }
            dismiss()
        } catch let e as DesktopLinkError {
            error = e.message
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Minimal AVCapture-based scanner. Announces only CrabAgent pairing payloads.
///
/// Camera states are surfaced explicitly so the user never stares at a black
/// box: "waiting for permission", "permission denied", or "no camera". The
/// preview layer's frame is synced in `layoutSubviews` because `makeUIView`
/// runs before the view has a size.
struct QRScanner: UIViewRepresentable {
    enum CameraState: Equatable {
        case idle, requestingPermission, denied, noCamera, running, failed(String)
        /// Saw a QR that is not a CrabAgent pairing code (e.g. a website link).
        case notAPairingCode
    }

    /// Result and state flow out through closures so the coordinator never
    /// writes into a copied struct (which SwiftUI would not observe).
    var onScan: (String, [URL]) -> Void
    var onState: (CameraState) -> Void

    func makeUIView(context: Context) -> ScannerView {
        let view = ScannerView()
        view.coordinator = context.coordinator
        context.coordinator.attach(to: view)
        return view
    }

    func updateUIView(_ uiView: ScannerView, context: Context) {
        // Bindings may point at new storage after a redraw; refresh the closures.
        context.coordinator.onScan = onScan
        context.coordinator.onState = onState
    }

    static func dismantleUIView(_ uiView: ScannerView, coordinator: Coordinator) { coordinator.stop() }

    func makeCoordinator() -> Coordinator { Coordinator(onScan: onScan, onState: onState) }

    /// Hosts the preview layer and keeps its frame in sync with layout.
    final class ScannerView: UIView {
        weak var coordinator: Coordinator?
        let hint = UILabel()

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .black
            hint.text = "将相机对准桌面上的二维码"
            hint.textColor = .white
            hint.textAlignment = .center
            hint.font = .preferredFont(forTextStyle: .footnote)
            hint.translatesAutoresizingMaskIntoConstraints = false
            addSubview(hint)
            NSLayoutConstraint.activate([
                hint.centerXAnchor.constraint(equalTo: centerXAnchor),
                hint.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
                hint.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12),
                hint.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            ])
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override func layoutSubviews() {
            super.layoutSubviews()
            coordinator?.syncPreviewFrame(bounds)
        }
    }

    @MainActor
    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        var onScan: (String, [URL]) -> Void
        var onState: (CameraState) -> Void
        private let session = AVCaptureSession()
        private var preview: AVCaptureVideoPreviewLayer?
        private weak var view: ScannerView?
        private var lastValue = ""
        private var lastAt = Date.distantPast
        private var configured = false

        init(onScan: @escaping (String, [URL]) -> Void, onState: @escaping (CameraState) -> Void) {
            self.onScan = onScan
            self.onState = onState
        }

        func attach(to view: ScannerView) {
            self.view = view
            view.hint.isHidden = true
            guard AVCaptureDevice.default(for: .video) != nil else {
                onState(.noCamera)
                return
            }
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized:
                configureAndRun()
            case .notDetermined:
                onState(.requestingPermission)
                Task { @MainActor [weak self] in
                    let ok = await AVCaptureDevice.requestAccess(for: .video)
                    guard let self else { return }
                    if ok { self.configureAndRun() } else { self.onState(.denied) }
                }
            default:
                onState(.denied)
            }
        }

        func syncPreviewFrame(_ bounds: CGRect) {
            preview?.frame = bounds
        }

        private func configureAndRun() {
            guard !configured else { return }
            do {
                let device = AVCaptureDevice.default(for: .video)!
                let input = try AVCaptureDeviceInput(device: device)
                session.beginConfiguration()
                if session.canAddInput(input) { session.addInput(input) }
                let output = AVCaptureMetadataOutput()
                if session.canAddOutput(output) {
                    session.addOutput(output)
                    output.setMetadataObjectsDelegate(self, queue: .main)
                    output.metadataObjectTypes = [.qr]
                }
                session.commitConfiguration()
                if let view {
                    let layer = AVCaptureVideoPreviewLayer(session: session)
                    layer.videoGravity = .resizeAspectFill
                    layer.frame = view.bounds
                    view.layer.insertSublayer(layer, at: 0)
                    preview = layer
                }
                configured = true
                CaptureSessionRunner.start(session)
                view?.hint.isHidden = false
                onState(.running)
            } catch {
                onState(.failed(error.localizedDescription))
            }
        }

        func stop() {
            guard configured else { return }
            CaptureSessionRunner.stop(session)
            preview?.removeFromSuperlayer()
            preview = nil
        }

        nonisolated func metadataOutput(
            _ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection
        ) {
            let value = (metadataObjects.first as? AVMetadataMachineReadableCodeObject)?.stringValue
            MainActor.assumeIsolated { consume(value) }
        }

        private func consume(_ value: String?) {
            guard let string = value, !string.isEmpty else { return }
            // Throttle repeats of the *same* payload so the user is not spammed
            // while the code stays in frame, but let a failed parse retry.
            let now = Date()
            if string == lastValue, now.timeIntervalSince(lastAt) < 2.0 { return }
            lastValue = string
            lastAt = now
            guard let url = URL(string: string), let parsed = try? PairingQR.parse(url) else {
                onState(.notAPairingCode)
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(2.5))
                    guard let self, self.configured else { return }
                    self.onState(.running)
                }
                return
            }
            onState(.running)
            onScan(parsed.code, parsed.servers)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }
}

/// `startRunning` / `stopRunning` block and `AVCaptureSession` is not Sendable,
/// so they go through a plain GCD queue the way Apple's sample code does.
private enum CaptureSessionRunner {
    private static let queue = DispatchQueue(label: "com.crabagent.ios.pairing-camera", qos: .userInitiated)

    private final class Box<T>: @unchecked Sendable {
        let value: T
        init(_ value: T) { self.value = value }
    }

    static func start(_ session: AVCaptureSession) {
        let box = Box(session)
        queue.async { box.value.startRunning() }
    }

    static func stop(_ session: AVCaptureSession) {
        let box = Box(session)
        queue.async { box.value.stopRunning() }
    }
}
