import AgentCore
import SwiftUI

/// Settings → 桌面端联动: shows paired Macs, multi-address latency diagnostics,
/// remote push notification controls, memory sync, and re-pairing.
struct DesktopSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var showPairing = false
    @State private var syncingMemories = false
    @State private var syncNotice: String?
    @State private var syncFailed = false
    @State private var confirmingUnpair = false
    @State private var renamingDesktop: PairedDesktop?
    @State private var renameText = ""
    @State private var probingCandidates = false
    @State private var candidateResults: [DesktopCandidateProbeResult] = []
    @State private var pushSummary: DesktopPushStatus?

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
                if link.config != nil {
                    pushSection
                }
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
        .refreshable {
            if link.config != nil {
                await link.probe()
                pushSummary = try? await link.fetchPushStatus()
            }
        }
        .sheet(isPresented: $showPairing) { PairingView() }
        .task(id: model.desktops.activeID) {
            candidateResults = []
            pushSummary = nil
            if link.config != nil {
                await link.probe()
                pushSummary = try? await link.fetchPushStatus()
            }
        }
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
                    _Concurrency.Task { await runDiagnostics() }
                } label: {
                    HStack {
                        Label(probingCandidates ? "正在检测所有地址…" : "检测连接与延迟", systemImage: "antenna.radiowaves.left.and.right")
                        Spacer()
                        if probingCandidates { ProgressView() }
                    }
                }
                .disabled(probingCandidates)

                ForEach(candidateResults) { item in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(item.reachable ? Color.green : Color.orange)
                            .frame(width: 7, height: 7)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(item.transportLabel)
                                    .font(.caption.weight(.semibold))
                                if item.isActive {
                                    Text("当前")
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 5).padding(.vertical, 1)
                                        .background(Color.teal.opacity(0.14), in: Capsule())
                                        .foregroundStyle(.teal)
                                }
                            }
                            Text(item.url.absoluteString)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        Text(item.reachable ? (item.latencyMs.map { "\($0)ms" } ?? "可达") : "不可达")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(item.reachable ? Color.secondary : Color.orange)
                    }
                }
            }
        }
    }

    private var pushSection: some View {
        Section {
            NavigationLink {
                DesktopPushSettingsView(link: link, initialStatus: pushSummary) { updated in
                    pushSummary = updated
                }
            } label: {
                HStack {
                    Label("手机推送与深链", systemImage: "bell.badge")
                    Spacer()
                    Text(pushStatusBadge)
                        .font(.caption)
                        .foregroundStyle(pushSummary?.enabled == true ? Color.teal : Color.secondary)
                }
            }
            .disabled(!isOnline)
        } footer: {
            if let push = pushSummary, push.enabled, !push.usesNativeAppLinks {
                Text("当前推送点击后会打开网页端，建议进入设置切换为「直达原生 iOS App」。")
                    .foregroundStyle(.orange)
            } else {
                Text("管理 Mac 端的 Bark / ntfy 推送通道，配置任务完成、等待审批提醒与点击通知直达 App。")
            }
        }
    }

    private var pushStatusBadge: String {
        guard let push = pushSummary else { return isOnline ? "配置" : "离线" }
        if !push.enabled { return "未开启" }
        let target = push.usesNativeAppLinks ? "直达 App" : "打开网页"
        return "\(push.provider.uppercased()) · \(target)"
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
        case .reachable:
            let via = link.activeTransportLabel
            if let ms = link.latencyMs { return "Mac 在线 · \(via) · \(ms)ms" }
            return "Mac 在线 · \(via)"
        case .checking: return "正在连接…"
        case .unreachable(let why): return "连不上（\(why)）"
        }
    }

    private func runDiagnostics() async {
        probingCandidates = true
        defer { probingCandidates = false }
        await link.probe()
        candidateResults = await link.probeAllCandidates()
        if isOnline {
            pushSummary = try? await link.fetchPushStatus()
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

// MARK: - Remote Push Notification Settings

struct DesktopPushSettingsView: View {
    let link: DesktopLink
    let initialStatus: DesktopPushStatus?
    let onUpdated: (DesktopPushStatus) -> Void

    @State private var loading = false
    @State private var saving = false
    @State private var testing = false
    @State private var notice: String?
    @State private var noticeIsError = false

    @State private var enabled = false
    @State private var provider = "bark"
    @State private var barkServer = "https://api.day.app"
    @State private var barkKey = ""
    @State private var barkKeyPlaceholder = "输入 Bark Device Key"
    @State private var ntfyServer = "https://ntfy.sh"
    @State private var ntfyTopic = ""
    @State private var ntfyTopicPlaceholder = "输入 ntfy Topic"
    @State private var deepLinkTarget = "native"
    @State private var notifyTaskDone = true
    @State private var notifyTaskWaiting = true
    @State private var notifyScheduleResult = true
    @State private var notifyEmailSummary = false
    @State private var timeSensitive = true
    @State private var configured = false

    var body: some View {
        Form {
            if loading && initialStatus == nil {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("正在读取 Mac 推送配置…").foregroundStyle(.secondary)
                    }
                }
            } else {
                Section {
                    Toggle("启用手机推送", isOn: $enabled)
                    Picker("推送渠道", selection: $provider) {
                        Text("Bark (iOS APNs)").tag("bark")
                        Text("ntfy").tag("ntfy")
                    }
                    if provider == "bark" {
                        TextField("Bark 服务器", text: $barkServer)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .keyboardType(.URL)
                        TextField(barkKeyPlaceholder, text: $barkKey)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    } else {
                        TextField("ntfy 服务器", text: $ntfyServer)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .keyboardType(.URL)
                        TextField(ntfyTopicPlaceholder, text: $ntfyTopic)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                } header: {
                    Text("推送通道")
                } footer: {
                    Text(configured ? "密钥留空表示保留 Mac 端已保存的值。" : "在 iPhone 安装 Bark 后复制 Device Key 填入上方即可接收审批和完成通知。")
                }

                Section {
                    Picker("点击通知打开", selection: $deepLinkTarget) {
                        Text("CrabAgent 原生 App（推荐）").tag("native")
                        Text("浏览器移动台 (/m)").tag("web")
                    }
                } header: {
                    Text("深链跳转")
                } footer: {
                    Text("设为「原生 App」后，点击审批或任务完成通知将自动切到对应 Mac 并打开审批卡片或会话。")
                }

                Section("提醒事件") {
                    Toggle("等待审批 / 提问（强提醒）", isOn: $notifyTaskWaiting)
                    Toggle("任务完成 / 失败", isOn: $notifyTaskDone)
                    Toggle("定时任务执行结果", isOn: $notifyScheduleResult)
                    Toggle("邮件摘要", isOn: $notifyEmailSummary)
                    Toggle("允许突破专注模式 (Time-Sensitive)", isOn: $timeSensitive)
                }

                Section {
                    Button {
                        _Concurrency.Task { await saveConfig() }
                    } label: {
                        HStack {
                            Label(saving ? "正在保存…" : "保存推送配置", systemImage: "checkmark.circle")
                            Spacer()
                            if saving { ProgressView() }
                        }
                    }
                    .disabled(saving || testing)

                    Button {
                        _Concurrency.Task { await sendTestPush() }
                    } label: {
                        HStack {
                            Label(testing ? "正在发送测试推送…" : "发送测试推送", systemImage: "paperplane")
                            Spacer()
                            if testing { ProgressView() }
                        }
                    }
                    .disabled(testing || saving || !enabled)
                }

                if let notice {
                    Section {
                        Label(notice, systemImage: noticeIsError ? "exclamationmark.triangle" : "checkmark.circle")
                            .font(.footnote)
                            .foregroundStyle(noticeIsError ? .orange : .teal)
                    }
                }
            }
        }
        .navigationTitle("手机推送与深链")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if let initialStatus { apply(initialStatus) }
            await reload()
        }
    }

    private func apply(_ status: DesktopPushStatus) {
        enabled = status.enabled
        provider = status.provider.isEmpty ? "bark" : status.provider
        barkServer = status.barkServer.isEmpty ? "https://api.day.app" : status.barkServer
        barkKeyPlaceholder = status.barkDeviceKeyMasked.isEmpty ? "输入 Bark Device Key" : "已配置（\(status.barkDeviceKeyMasked)），留空不变"
        ntfyServer = status.ntfyServer.isEmpty ? "https://ntfy.sh" : status.ntfyServer
        ntfyTopicPlaceholder = status.ntfyTopicMasked.isEmpty ? "输入 ntfy Topic" : "已配置（\(status.ntfyTopicMasked)），留空不变"
        deepLinkTarget = status.deepLinkTarget == "native" ? "native" : "web"
        notifyTaskDone = status.notifyTaskDone
        notifyTaskWaiting = status.notifyTaskWaiting
        notifyScheduleResult = status.notifyScheduleResult
        notifyEmailSummary = status.notifyEmailSummary
        timeSensitive = status.timeSensitive
        configured = status.configured
    }

    private func reload() async {
        loading = true
        defer { loading = false }
        do {
            let status = try await link.fetchPushStatus()
            apply(status)
            onUpdated(status)
        } catch let e as DesktopLinkError {
            noticeIsError = true
            notice = e.message
        } catch {
            noticeIsError = true
            notice = error.localizedDescription
        }
    }

    private func saveConfig() async {
        saving = true
        notice = nil
        noticeIsError = false
        defer { saving = false }
        let trimmedBarkKey = barkKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedNtfyTopic = ntfyTopic.trimmingCharacters(in: .whitespacesAndNewlines)
        let update = DesktopPushConfigUpdate(
            enabled: enabled,
            provider: provider,
            barkServer: barkServer.trimmingCharacters(in: .whitespacesAndNewlines),
            barkDeviceKey: trimmedBarkKey.isEmpty ? nil : trimmedBarkKey,
            ntfyServer: ntfyServer.trimmingCharacters(in: .whitespacesAndNewlines),
            ntfyTopic: trimmedNtfyTopic.isEmpty ? nil : trimmedNtfyTopic,
            deepLinkTarget: deepLinkTarget,
            nativeScheme: "crabagent",
            notifyTaskDone: notifyTaskDone,
            notifyTaskWaiting: notifyTaskWaiting,
            notifyScheduleResult: notifyScheduleResult,
            notifyEmailSummary: notifyEmailSummary,
            timeSensitive: timeSensitive
        )
        do {
            let updated = try await link.updatePushConfig(update)
            barkKey = ""
            ntfyTopic = ""
            apply(updated)
            onUpdated(updated)
            notice = "已保存到 Mac。"
        } catch let e as DesktopLinkError {
            noticeIsError = true
            notice = e.message
        } catch {
            noticeIsError = true
            notice = error.localizedDescription
        }
    }

    private func sendTestPush() async {
        testing = true
        notice = nil
        noticeIsError = false
        defer { testing = false }
        do {
            let ok = try await link.sendPushTest()
            if ok {
                notice = "测试推送已发送，请注意手机通知栏（点击将直达桌面页）。"
            } else {
                noticeIsError = true
                notice = "推送未发出，请检查 Mac 端推送开关及 Key 配置。"
            }
        } catch let e as DesktopLinkError {
            noticeIsError = true
            notice = e.message
        } catch {
            noticeIsError = true
            notice = error.localizedDescription
        }
    }
}
