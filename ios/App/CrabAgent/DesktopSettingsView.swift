import AgentCore
import SwiftUI

/// Settings → 手机联动: shows the paired Macs and lets the user switch or re-pair.
struct DesktopSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var showPairing = false
    @State private var syncingMemories = false
    @State private var syncNotice: String?

    private var link: DesktopLink { model.desktops.activeLink ?? model.desktop }
    private var activeDesktop: PairedDesktop? { model.desktops.active }

    var body: some View {
        Form {
            if let cfg = link.config {
                if model.desktops.desktops.count > 1 {
                    Section("切换当前电脑") {
                        ForEach(model.desktops.desktops) { desktop in
                            Button {
                                model.desktops.setActive(desktop.id)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(desktop.name).foregroundStyle(.primary)
                                        Text(desktop.link.serverURL.absoluteString).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if desktop.id == model.desktops.activeID {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.teal)
                                    }
                                }
                            }
                        }
                    }
                }
                Section("当前连接") {
                    if let name = activeDesktop?.name {
                        LabeledContent("名称", value: name)
                    }
                    LabeledContent("设备", value: cfg.deviceName)
                    LabeledContent("地址", value: cfg.serverURL.absoluteString)
                    LabeledContent("默认工作区", value: cfg.defaultWorkspace.isEmpty ? "未设置" : cfg.defaultWorkspace)
                }
                Section {
                    Button {
                        _Concurrency.Task { await syncMemories() }
                    } label: {
                        HStack {
                            Label(syncingMemories ? "正在同步共享记忆…" : "同步共享记忆", systemImage: "arrow.left.arrow.right.circle")
                            Spacer()
                            if syncingMemories { ProgressView() }
                        }
                    }
                    .disabled(syncingMemories)
                    Button("添加或重新配对") { showPairing = true }
                    Button("解除当前配对", role: .destructive) {
                        if let activeID = model.desktops.activeID {
                            model.desktops.remove(activeID)
                        }
                        if !model.desktops.hasDesktop { link.unpair(); model.desktop.unpair() }
                    }
                    .accessibilityIdentifier("desktop-unpair")
                } footer: {
                    if let syncNotice {
                        Text(syncNotice)
                    } else {
                        Text("解除配对会删除这台手机上的凭证；Mac 端可在 设置 →「手机联动」里移除设备。")
                    }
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
        .task(id: model.desktops.activeID) { await link.probe() }
    }

    private var statusText: String {
        switch link.reachability {
        case .reachable: return "Mac 在线"
        case .checking: return "正在连接…"
        case .unreachable(let why): return "连不上（\(why)）"
        }
    }

    private func syncMemories() async {
        syncingMemories = true
        defer { syncingMemories = false }
        do {
            let report = try await model.syncMemoriesWithDesktop()
            syncNotice = "同步完成：上传 \(report.pushed) 条，拉取 \(report.pulled) 条" + (report.conflicts > 0 ? "，\(report.conflicts) 条冲突已进待确认收件箱。" : "。")
        } catch let e as DesktopLinkError {
            syncNotice = e.message
        } catch {
            syncNotice = "同步失败：\(error.localizedDescription)"
        }
    }
}
