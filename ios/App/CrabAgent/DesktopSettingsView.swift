import AgentCore
import SwiftUI

/// Settings → 手机联动: shows the current pairing and lets the user re-pair.
struct DesktopSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var showPairing = false

    private var link: DesktopLink { model.desktop }

    var body: some View {
        Form {
            if let cfg = link.config {
                Section("已连接") {
                    LabeledContent("设备", value: cfg.deviceName)
                    LabeledContent("地址", value: cfg.serverURL.absoluteString)
                    LabeledContent("默认工作区", value: cfg.defaultWorkspace.isEmpty ? "未设置" : cfg.defaultWorkspace)
                }
                Section {
                    Button("重新配对") { showPairing = true }
                    Button("解除配对", role: .destructive) { link.unpair() }
                        .accessibilityIdentifier("desktop-unpair")
                } footer: {
                    Text("解除配对会删除这台手机上的凭证；Mac 端可在 设置 →「手机联动」里移除设备。")
                }
            } else {
                Section {
                    Button {
                        showPairing = true
                    } label: { Label("扫码连接 Mac", systemImage: "qrcode.viewfinder") }
                } footer: {
                    Text("连接后可以把事情交给 Mac 处理，在手机上跟进进度、审批、取回成果。手机和 Mac 需在同一 Wi-Fi，或都连上 Tailscale。")
                }
            }
            Section {
                LabeledContent("状态", value: statusText)
            }
        }
        .navigationTitle("手机联动")
        .sheet(isPresented: $showPairing) { PairingView() }
        .task { await link.probe() }
    }

    private var statusText: String {
        switch link.reachability {
        case .reachable: return "Mac 在线"
        case .checking: return "正在连接…"
        case .unreachable(let why): return "连不上（\(why)）"
        }
    }
}
