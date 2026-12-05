import AgentCore
import SwiftUI
import UniformTypeIdentifiers

/// Full mobile → desktop handoff composer allowing the user to pick target
/// workspace, desktop Agent (including coder / researcher / Antigravity ACP),
/// and attach files such as PDF/Office/images (upgrade design Phase 2.3).
struct DesktopHandoffSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let desktopID: UUID?
    let onCreated: (HandoffResult) -> Void

    @State private var title = ""
    @State private var message = ""
    @State private var selectedWorkspace = ""
    @State private var selectedAgent = "main"
    @State private var pickedURLs: [URL] = []
    @State private var showingPicker = false
    @State private var sending = false
    @State private var error: String?

    private var link: DesktopLink {
        desktopID.flatMap { model.desktops.link(for: $0) } ?? model.desktops.activeLink ?? model.desktop
    }
    private var caps: DesktopCapabilities? { link.capabilities }

    var body: some View {
        NavigationStack {
            Form {
                Section("任务内容") {
                    TextField("标题（可选）", text: $title)
                    TextField("告诉桌面 Agent 要做什么…", text: $message, axis: .vertical)
                        .lineLimit(3...8)
                }

                if let caps {
                    if !caps.recentWorkspaces.isEmpty {
                        Section("工作区") {
                            Picker("目标目录", selection: $selectedWorkspace) {
                                ForEach(caps.recentWorkspaces, id: \.self) { ws in
                                    Text((ws as NSString).lastPathComponent.isEmpty ? ws : (ws as NSString).lastPathComponent)
                                        .tag(ws)
                                }
                            }
                            if !selectedWorkspace.isEmpty {
                                Text(selectedWorkspace).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }

                    if !caps.agents.isEmpty {
                        Section {
                            Picker("执行 Agent", selection: $selectedAgent) {
                                ForEach(caps.agents) { agent in
                                    let suffix = agent.isReady ? "" : "（未就绪：\(agent.availability ?? "不可用")）"
                                    Text("\(agent.icon) \(agent.displayName)\(suffix)")
                                        .tag(agent.name)
                                }
                            }
                        } header: { Text("桌面 Agent") } footer: {
                            if let chosen = caps.agents.first(where: { $0.name == selectedAgent }), !chosen.isReady {
                                Text("该外部 Agent 尚未在桌面端完成连接检查，请先在 Mac 端启用或选择其他 Agent。")
                                    .foregroundStyle(.orange)
                            } else {
                                Text("可选默认助手、专业子 Agent 或已就绪的 Antigravity (ACP)；写操作和命令仍会回到手机审批。")
                            }
                        }
                    }
                }

                Section("附件（最多 5 个，支持 PDF / Office / 图片）") {
                    ForEach(pickedURLs, id: \.self) { url in
                        HStack {
                            Image(systemName: "doc.fill").foregroundStyle(.teal)
                            Text(url.lastPathComponent).lineLimit(1)
                            Spacer()
                            Button(role: .destructive) {
                                pickedURLs.removeAll { $0 == url }
                            } label: { Image(systemName: "xmark.circle.fill") }
                        }
                    }
                    if pickedURLs.count < 5 {
                        Button { showingPicker = true } label: {
                            Label("添加文件", systemImage: "paperclip")
                        }
                    }
                }

                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                }
            }
            .navigationTitle("交给 Mac 处理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(sending) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(sending ? "发送中…" : "开始执行") {
                        _Concurrency.Task { await submit() }
                    }
                    .disabled(!canSubmit)
                }
            }
            .sheet(isPresented: $showingPicker) {
                DocumentPicker(types: [
                    .pdf, .plainText, .image, .json, .commaSeparatedText,
                    UTType(filenameExtension: "docx") ?? .data,
                    UTType(filenameExtension: "xlsx") ?? .data,
                    UTType(filenameExtension: "pptx") ?? .data,
                ]) { urls in
                    for u in urls where pickedURLs.count < 5 && !pickedURLs.contains(u) {
                        pickedURLs.append(u)
                    }
                }
            }
            .task {
                if link.capabilities == nil { _ = try? await link.fetchCapabilities() }
                if selectedWorkspace.isEmpty {
                    selectedWorkspace = link.capabilities?.defaultWorkspace
                        ?? link.capabilities?.recentWorkspaces.first
                        ?? link.config?.defaultWorkspace ?? ""
                }
            }
        }
    }

    private var canSubmit: Bool {
        if sending { return false }
        let hasText = !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !pickedURLs.isEmpty
        if !hasText { return false }
        if let chosen = caps?.agents.first(where: { $0.name == selectedAgent }), !chosen.isReady { return false }
        return true
    }

    private func submit() async {
        sending = true
        error = nil
        defer { sending = false }
        var attachments: [HandoffAttachment] = []
        for url in pickedURLs {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url) {
                let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                attachments.append(HandoffAttachment(name: url.lastPathComponent, mimeType: mime, data: data))
            }
        }
        do {
            let res = try await link.handOff(
                message: message.trimmingCharacters(in: .whitespacesAndNewlines),
                title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                attachments: attachments,
                workspace: selectedWorkspace,
                agentName: selectedAgent
            )
            onCreated(res)
            dismiss()
        } catch let e as DesktopLinkError {
            error = e.message
        } catch {
            self.error = error.localizedDescription
        }
    }
}
