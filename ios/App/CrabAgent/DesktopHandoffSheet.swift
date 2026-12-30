import AgentCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Full mobile → desktop handoff composer allowing the user to pick target Mac,
/// workspace, desktop Agent (including coder / researcher / Antigravity ACP),
/// desktop model / thinking level, and attach files or photos.
struct DesktopHandoffSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let desktopID: UUID?
    let initialTitle: String
    let initialMessage: String
    let onCreated: (HandoffResult) -> Void

    @State private var chosenDesktopID: UUID?
    @State private var title: String
    @State private var message: String
    @State private var selectedWorkspace = ""
    @State private var selectedAgent = "main"
    @State private var selectedModel = ""
    @State private var selectedProvider = ""
    @State private var selectedThinkingLevel = ""
    @State private var providers: [DesktopProviderInfo] = []
    @State private var acpModelsCache: [String: DesktopACPModels] = [:]
    @State private var showingModelPicker = false
    @State private var pickedURLs: [URL] = []
    @State private var pickedPhotos: [PickedPhoto] = []
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showingPicker = false
    @State private var showingPhotos = false
    @State private var sending = false
    @State private var loadingCapabilities = false
    @State private var loadWarning: String?
    @State private var attachmentNotice: String?
    @State private var confirmingDiscard = false
    @State private var error: String?

    private struct PickedPhoto: Identifiable {
        let id = UUID()
        let name: String
        let data: Data
    }

    init(
        desktopID: UUID? = nil,
        initialTitle: String = "",
        initialMessage: String = "",
        onCreated: @escaping (HandoffResult) -> Void
    ) {
        self.desktopID = desktopID
        self.initialTitle = initialTitle
        self.initialMessage = initialMessage
        self.onCreated = onCreated
        _chosenDesktopID = State(initialValue: desktopID)
        _title = State(initialValue: initialTitle)
        _message = State(initialValue: initialMessage)
    }

    private var effectiveDesktopID: UUID? {
        chosenDesktopID ?? desktopID ?? model.desktops.activeID
    }

    private var link: DesktopLink {
        effectiveDesktopID.flatMap { model.desktops.link(for: $0) } ?? model.desktops.activeLink ?? model.desktop
    }
    private var caps: DesktopCapabilities? { link.capabilities }

    private var selectedAgentObj: DesktopAgentCapability? {
        caps?.agents.first(where: { $0.name == selectedAgent })
    }

    private var isACPAgent: Bool {
        selectedAgentObj?.runtime == "acp"
    }

    private var currentACPModels: DesktopACPModels? {
        acpModelsCache[selectedAgent]
    }

    private var totalAttachmentCount: Int {
        pickedURLs.count + pickedPhotos.count
    }

    private var isDirty: Bool {
        let titleChanged = title.trimmingCharacters(in: .whitespacesAndNewlines) != initialTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let msgChanged = message.trimmingCharacters(in: .whitespacesAndNewlines) != initialMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        return titleChanged || msgChanged || totalAttachmentCount > 0
    }

    private var modelDisplayLabel: String {
        if isACPAgent {
            if !selectedModel.isEmpty {
                return currentACPModels?.models.first(where: { $0.id == selectedModel })?.name ?? selectedModel
            }
            if let def = currentACPModels?.defaultModel, !def.isEmpty {
                let name = currentACPModels?.models.first(where: { $0.id == def })?.name ?? def
                return "默认（\(name)）"
            }
            return "Agent 默认模型"
        }
        if !selectedModel.isEmpty {
            return selectedModel
        }
        return "桌面默认模型"
    }

    var body: some View {
        NavigationStack {
            Form {
                if model.desktops.desktops.count > 1 {
                    Section("目标电脑") {
                        Picker("执行电脑", selection: Binding(
                            get: { effectiveDesktopID ?? model.desktops.desktops.first?.id ?? UUID() },
                            set: { newID in
                                chosenDesktopID = newID
                                selectedWorkspace = ""
                                selectedAgent = "main"
                                selectedModel = ""
                                selectedProvider = ""
                                selectedThinkingLevel = ""
                                providers = []
                                _Concurrency.Task { await loadDesktopContext() }
                            }
                        )) {
                            ForEach(model.desktops.desktops) { desktop in
                                let dLink = model.desktops.link(for: desktop)
                                let statusSuffix: String = {
                                    if case .reachable = dLink.reachability { return " · 在线" }
                                    return ""
                                }()
                                Text("\(desktop.shortDisplayName)\(statusSuffix)").tag(desktop.id)
                            }
                        }
                    }
                }

                Section("任务内容") {
                    TextField("标题（可选）", text: $title)
                    TextField("告诉桌面 Agent 要做什么…", text: $message, axis: .vertical)
                        .lineLimit(3...8)
                }

                if let loadWarning {
                    Section {
                        HStack {
                            Label(loadWarning, systemImage: "wifi.exclamationmark")
                                .font(.footnote)
                                .foregroundStyle(.orange)
                            Spacer()
                            Button("重试") {
                                _Concurrency.Task { await loadDesktopContext() }
                            }
                            .font(.caption.weight(.semibold))
                            .disabled(loadingCapabilities)
                        }
                    }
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
                            .onChange(of: selectedAgent) { oldValue, newValue in
                                let oldACP = caps.agents.first(where: { $0.name == oldValue })?.runtime == "acp"
                                let newACP = caps.agents.first(where: { $0.name == newValue })?.runtime == "acp"
                                if oldACP != newACP {
                                    selectedModel = ""
                                    selectedProvider = ""
                                    selectedThinkingLevel = ""
                                }
                                if newACP && acpModelsCache[newValue] == nil {
                                    _Concurrency.Task {
                                        if let fetched = try? await link.fetchACPModels(agent: newValue) {
                                            acpModelsCache[newValue] = fetched
                                        }
                                    }
                                }
                            }

                            Button {
                                showingModelPicker = true
                            } label: {
                                HStack {
                                    Text("模型")
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    Text(modelDisplayLabel)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Image(systemName: "chevron.right")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .disabled(selectedAgentObj.map { !$0.isReady } ?? false)

                            if isACPAgent, let levels = currentACPModels?.thinkingLevels, !levels.isEmpty {
                                Picker("思考强度", selection: $selectedThinkingLevel) {
                                    Text("默认").tag("")
                                    ForEach(levels, id: \.self) { level in
                                        Text(DesktopSessionView.thinkingLabel(level)).tag(level)
                                    }
                                }
                            } else if !isACPAgent, !selectedThinkingLevel.isEmpty {
                                HStack {
                                    Text("思考强度")
                                    Spacer()
                                    Text(DesktopSessionView.thinkingLabel(selectedThinkingLevel))
                                        .foregroundStyle(.secondary)
                                    Button("清除") { selectedThinkingLevel = "" }
                                        .font(.caption)
                                        .buttonStyle(.borderless)
                                }
                            }
                        } header: { Text("桌面 Agent 与模型") } footer: {
                            if let chosen = selectedAgentObj, !chosen.isReady {
                                Text("该外部 Agent 尚未在桌面端完成连接检查，请先在桌面端启用或选择其他 Agent。")
                                    .foregroundStyle(.orange)
                            } else {
                                Text("可选默认助手、专业子 Agent 或已就绪的 Antigravity (ACP)，并指定本次任务使用的模型；写操作和命令仍会回到手机审批。")
                            }
                        }
                    }
                }

                Section {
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
                    ForEach(pickedPhotos) { photo in
                        HStack {
                            Image(systemName: "photo.fill").foregroundStyle(.teal)
                            Text(photo.name).lineLimit(1)
                            Spacer()
                            Button(role: .destructive) {
                                pickedPhotos.removeAll { $0.id == photo.id }
                            } label: { Image(systemName: "xmark.circle.fill") }
                        }
                    }
                    if totalAttachmentCount < 5 {
                        Button { showingPhotos = true } label: {
                            Label("从相册选图", systemImage: "photo.on.rectangle")
                        }
                        Button { showingPicker = true } label: {
                            Label("添加文件", systemImage: "paperclip")
                        }
                    }
                    if let attachmentNotice {
                        Text(attachmentNotice)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                } header: {
                    Text("附件（\(totalAttachmentCount)/5，支持 PDF / Office / 图片）")
                }

                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .interactiveDismissDisabled(sending || isDirty)
            .navigationTitle("交给桌面处理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        if isDirty { confirmingDiscard = true } else { dismiss() }
                    }
                    .disabled(sending)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(sending ? "发送中…" : "开始执行") {
                        _Concurrency.Task { await submit() }
                    }
                    .disabled(!canSubmit)
                }
            }
            .confirmationDialog("放弃这条待交办任务？", isPresented: $confirmingDiscard, titleVisibility: .visible) {
                Button("放弃内容", role: .destructive) { dismiss() }
                Button("继续编辑", role: .cancel) {}
            }
            .sheet(isPresented: $showingModelPicker) {
                DesktopModelPickerSheet(
                    link: link,
                    agentName: selectedAgent,
                    isACP: isACPAgent,
                    providers: providers,
                    acpModels: currentACPModels,
                    selectedProvider: $selectedProvider,
                    selectedModel: $selectedModel,
                    selectedThinkingLevel: $selectedThinkingLevel,
                    onUpdateACPModels: { acpModelsCache[selectedAgent] = $0 }
                )
            }
            .photosPicker(
                isPresented: $showingPhotos,
                selection: $photoItems,
                maxSelectionCount: max(1, 5 - totalAttachmentCount),
                matching: .images
            )
            .onChange(of: photoItems) { _, items in
                guard !items.isEmpty else { return }
                _Concurrency.Task { await loadSelectedPhotos(items) }
            }
            .sheet(isPresented: $showingPicker) {
                DocumentPicker(types: [
                    .pdf, .plainText, .image, .json, .commaSeparatedText,
                    UTType(filenameExtension: "docx") ?? .data,
                    UTType(filenameExtension: "xlsx") ?? .data,
                    UTType(filenameExtension: "pptx") ?? .data,
                ]) { urls in
                    var skipped = 0
                    for u in urls where !pickedURLs.contains(u) {
                        if totalAttachmentCount < 5 {
                            pickedURLs.append(u)
                        } else {
                            skipped += 1
                        }
                    }
                    attachmentNotice = skipped > 0 ? "最多只能附带 5 个文件，已忽略多余的 \(skipped) 个。" : nil
                }
            }
            .task { await loadDesktopContext() }
        }
    }

    private func loadDesktopContext() async {
        loadingCapabilities = true
        loadWarning = nil
        defer { loadingCapabilities = false }
        do {
            let fetchedCaps = try await link.fetchCapabilities()
            if selectedWorkspace.isEmpty {
                selectedWorkspace = fetchedCaps.defaultWorkspace
                    ?? fetchedCaps.recentWorkspaces.first
                    ?? link.config?.defaultWorkspace ?? ""
            }
        } catch let e as DesktopLinkError {
            loadWarning = "未能读取桌面工作区与 Agent 列表（\(e.message)），仍可按默认配置发送。"
        } catch {
            loadWarning = "桌面暂不可达，未能读取工作区与 Agent 列表。"
        }
        if let fetched = try? await link.listProviders() {
            providers = fetched.filter { $0.enabled && $0.type != "gemini-subscription" }
        }
    }

    private func loadSelectedPhotos(_ items: [PhotosPickerItem]) async {
        defer { photoItems = [] }
        var failed = 0
        for item in items {
            guard totalAttachmentCount < 5 else { break }
            if let data = try? await item.loadTransferable(type: Data.self) {
                let index = pickedPhotos.count + 1
                pickedPhotos.append(PickedPhoto(name: "照片 \(index).jpg", data: data))
            } else {
                failed += 1
            }
        }
        attachmentNotice = failed > 0 ? "有 \(failed) 张照片读取失败，已跳过。" : nil
    }

    private var canSubmit: Bool {
        if sending { return false }
        let hasText = !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || totalAttachmentCount > 0
        if !hasText { return false }
        if let chosen = selectedAgentObj, !chosen.isReady { return false }
        return true
    }

    private func submit() async {
        sending = true
        error = nil
        defer { sending = false }
        var attachments: [HandoffAttachment] = []
        var unreadable: [String] = []
        for url in pickedURLs {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url) {
                let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                attachments.append(HandoffAttachment(name: url.lastPathComponent, mimeType: mime, data: data))
            } else {
                unreadable.append(url.lastPathComponent)
            }
        }
        for photo in pickedPhotos {
            attachments.append(HandoffAttachment(name: photo.name, mimeType: "image/jpeg", data: photo.data))
        }
        if !unreadable.isEmpty {
            error = "以下附件无法读取：\(unreadable.joined(separator: "、"))，请移除后重试。"
            return
        }
        do {
            let res = try await link.handOff(
                message: message.trimmingCharacters(in: .whitespacesAndNewlines),
                title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                attachments: attachments,
                workspace: selectedWorkspace,
                agentName: selectedAgent,
                model: selectedModel,
                provider: isACPAgent ? "" : selectedProvider,
                reasoningEffort: selectedThinkingLevel
            )
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            onCreated(res)
            dismiss()
        } catch let e as DesktopLinkError {
            error = e.message
        } catch {
            self.error = error.localizedDescription
        }
    }
}
