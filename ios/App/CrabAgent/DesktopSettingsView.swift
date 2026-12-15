import AgentCore
import SwiftUI

/// Settings → 桌面端联动: shows the paired Macs and lets the user switch, rename, or re-pair.
struct DesktopSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var showPairing = false
    @State private var syncingMemories = false
    @State private var syncNotice: String?
    @State private var syncFailed = false
    @State private var confirmingUnpair = false
    @State private var renamingDesktop: PairedDesktop?
    @State private var renameText = ""

    private var link: DesktopLink { model.desktops.activeLink ?? model.desktop }
    private var activeDesktop: PairedDesktop? { model.desktops.active }
    private var hasAnyDesktop: Bool { activeDesktop != nil || link.config != nil }
    private var isOnline: Bool {
        if case .reachable = link.reachability { return true }
        return false
    }

    var body: some View {
        Form {
            if hasAnyDesktop {
                if model.desktops.desktops.count > 1 {
                    switchSection
                }
                currentConnectionSection
                actionsSection
            } else {
                Section {
                    Button {
                        showPairing = true
                    } label: { Label("扫码连接 Mac", systemImage: "qrcode.viewfinder") }
                } footer: {
                    Text("连接后可以把事情交给 Mac 处理，在手机上跟进进度、审批、取回成果。手机和 Mac 需在同一 Wi-Fi，或都连上 Tailscale。")
                }
            }
        }
        .navigationTitle("桌面端联动")
        .refreshable { if link.config != nil { await link.probe() } }
        .sheet(isPresented: $showPairing) { PairingView() }
        .task(id: model.desktops.activeID) { if link.config != nil { await link.probe() } }
        .alert("重命名 Mac", isPresented: Binding(get: { renamingDesktop != nil }, set: { if !$0 { renamingDesktop = nil } })) {
            TextField("名称（如 办公室 MacBook）", text: $renameText)
            Button("取消", role: .cancel) { renamingDesktop = nil }
            Button("保存") {
                let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                if let d = renamingDesktop, !trimmed.isEmpty {
                    model.desktops.rename(d.id, to: trimmed)
                }
                renamingDesktop = nil
            }
        }
        .confirmationDialog("解除当前 Mac 配对？", isPresented: $confirmingUnpair, titleVisibility: .visible) {
            Button("解除配对", role: .destructive) {
                if let activeID = model.desktops.activeID {
                    model.desktops.remove(activeID)
                }
                if !model.desktops.hasDesktop { link.unpair(); model.desktop.unpair() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将移除「\(activeDesktop?.name ?? "当前 Mac")」在这台手机上的连接凭证，之后需重新扫码配对。")
        }
    }

    private var switchSection: some View {
        Section("切换当前 Mac") {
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

    private var currentConnectionSection: some View {
        Section("当前连接") {
            if let desktop = activeDesktop {
                HStack {
                    Text("名称")
                    Spacer()
                    Text(desktop.name).foregroundStyle(.secondary)
                    Button("重命名") {
                        renamingDesktop = desktop
                        renameText = desktop.name
                    }
                    .font(.caption)
                    .buttonStyle(.borderless)
                }
            }
            if let cfg = link.config {
                LabeledContent("设备", value: cfg.deviceName)
                LabeledContent("地址", value: cfg.serverURL.absoluteString)
                if cfg.candidateURLs.count > 1 {
                    let extraCount = cfg.candidateURLs.count - 1
                    LabeledContent("备用地址", value: "\(extraCount) 个（自动切换）")
                }
                LabeledContent("默认工作区", value: cfg.defaultWorkspace.isEmpty ? "未设置" : cfg.defaultWorkspace)
            } else {
                Label("设备配对凭证已失效，请重新扫码配对或移除此 Mac。", systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            HStack {
                Text("状态")
                Spacer()
                Text(statusText)
                    .foregroundStyle(isOnline ? Color.secondary : Color.orange)
            }
            if link.config != nil {
                Button {
                    _Concurrency.Task { await link.probe() }
                } label: {
                    Label("重新测试连接", systemImage: "arrow.clockwise")
                }
            }
        }
    }

    private var actionsSection: some View {
        Section {
            if link.config != nil {
                Button {
                    _Concurrency.Task { await syncMemories() }
                } label: {
                    HStack {
                        Label(syncingMemories ? "正在同步共享记忆…" : "同步共享记忆", systemImage: "arrow.left.arrow.right.circle")
                        Spacer()
                        if syncingMemories { ProgressView() }
                    }
                }
                .disabled(syncingMemories || !isOnline)
            }
            if let syncNotice {
                Label(syncNotice, systemImage: syncFailed ? "exclamationmark.triangle" : "checkmark.circle")
                    .font(.footnote)
                    .foregroundStyle(syncFailed ? .orange : .teal)
            }
            Button("添加或重新配对") { showPairing = true }
            Button("解除当前配对", role: .destructive) {
                confirmingUnpair = true
            }
            .accessibilityIdentifier("desktop-unpair")
        } footer: {
            Text("解除配对会删除这台手机上的凭证；Mac 端可在 设置 →「手机联动」里移除设备。")
        }
    }

    private var statusText: String {
        guard link.config != nil else { return "配对已失效" }
        switch link.reachability {
        case .reachable: return "Mac 在线"
        case .checking: return "正在连接…"
        case .unreachable(let why): return "连不上（\(why)）"
        }
    }

    private func syncMemories() async {
        syncingMemories = true
        syncFailed = false
        defer { syncingMemories = false }
        do {
            let report = try await model.syncMemoriesWithDesktop()
            syncNotice = "同步完成：上传 \(report.pushed) 条，拉取 \(report.pulled) 条" + (report.conflicts > 0 ? "，\(report.conflicts) 条冲突已进待确认收件箱。" : "。")
        } catch let e as DesktopLinkError {
            syncFailed = true
            syncNotice = e.message
        } catch {
            syncFailed = true
            syncNotice = "同步失败：\(error.localizedDescription)"
        }
    }
}
