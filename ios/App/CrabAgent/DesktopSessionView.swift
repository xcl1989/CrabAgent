import AgentCore
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Full-screen pushed viewer & follow-up composer for an existing desktop
/// conversation. Supports switching desktop Agent (including ACP), model,
/// thinking level, aborting in-flight turns, live SSE reconnection, dictation,
/// and handling live approval requests inline.
struct DesktopSessionView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    let session: DesktopSessionSummary
    let desktopID: UUID?

    private struct ActiveTool: Identifiable, Equatable {
        let id: String
        let name: String
        let summary: String
    }

    private struct ActiveSubAgent: Identifiable, Equatable {
        let id: String
        let displayName: String
        let task: String
    }

    private struct PendingImage: Identifiable {
        let id = UUID()
        let name: String
        let jpegData: Data
        let thumbnail: UIImage?
    }

    private struct PendingFile: Identifiable {
        let id = UUID()
        let url: URL
        let name: String
        let mimeType: String
        let byteCount: Int
    }

    private static let maxAttachments = 5
    private static let maxFileBytes = 20 * 1024 * 1024

    @State private var history = DesktopMessageHistory()
    @State private var loadingOlder = false
    @State private var optimisticUserMessage: String?
    @State private var optimisticUserImages: [UIImage] = []
    @State private var streamingText = ""
    @State private var streamingThinking = ""
    @State private var activeTools: [ActiveTool] = []
    @State private var activeSubAgents: [ActiveSubAgent] = []
    @State private var awaitingResponse = false
    @State private var thinkingExpanded = false
    @State private var draft = ""
    @State private var pendingImages: [PendingImage] = []
    @State private var pendingFiles: [PendingFile] = []
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showingPhotos = false
    @State private var showingCamera = false
    @State private var showingScanner = false
    @State private var showingFilePicker = false
    @State private var uploadingAttachments = false
    @State private var loading = true
    @State private var sending = false
    @State private var aborting = false
    @State private var error: String?
    @State private var isNearBottom = true
    @State private var hasDoneInitialScroll = false
    @State private var isPerformingInitialScroll = false
    @State private var initialScrollTask: _Concurrency.Task<Void, Never>?
    @State private var sseConnected = false
    @State private var sseGeneration = 0
    @State private var network = NetworkPathObserver.shared
    @State private var showingOutline = false
    @State private var outlinePoints: [DesktopOutlinePoint] = []
    @State private var loadingOutline = false
    @State private var pendingJumpMessageID: Int?
    @State private var recorder = VoiceRecorder()
    @State private var dictationBaseDraft = ""
    @FocusState private var composerFocused: Bool

    // Agent / Model / Thinking selection
    @State private var selectedAgent: String
    @State private var selectedModel: String
    @State private var selectedProvider: String
    @State private var selectedThinkingLevel: String = ""
    @State private var selectedLLMThinkingLevels: [String] = []
    @State private var showingModelPicker = false
    @State private var providers: [DesktopProviderInfo] = []
    @State private var acpModelsCache: [String: DesktopACPModels] = [:]

    // Inline approval requests for this session
    @State private var pendingRequests: [DesktopRequest] = []
    @State private var activeApproval: DesktopRequest?

    init(session: DesktopSessionSummary, desktopID: UUID?) {
        self.session = session
        self.desktopID = desktopID
        let rawAgent = (session.agent ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let initialAgent = (rawAgent.isEmpty || rawAgent == "default") ? "main" : rawAgent
        _selectedAgent = State(initialValue: initialAgent)
        _selectedModel = State(initialValue: session.model ?? "")
        _selectedProvider = State(initialValue: session.provider ?? "")
    }

    private var link: DesktopLink {
        desktopID.flatMap { model.desktops.link(for: $0) } ?? model.desktops.activeLink ?? model.desktop
    }

    private var targetDesktop: PairedDesktop? {
        desktopID.flatMap { id in model.desktops.desktops.first { $0.id == id } } ?? model.desktops.active
    }

    private var desktopShortName: String {
        targetDesktop?.shortDisplayName ?? link.config?.serverURL.host ?? "桌面端"
    }

    private var desktopIconName: String {
        targetDesktop?.platformIconName ?? "desktopcomputer"
    }

    private var desktopHost: String? {
        link.config?.serverURL.host
    }

    private var sessionDisplayTitle: String {
        session.title.isEmpty ? "桌面会话" : session.title
    }

    private var agents: [DesktopAgentCapability] {
        link.capabilities?.agents ?? [
            DesktopAgentCapability(
                name: "main", displayName: "默认助手", icon: "🦀",
                runtime: "llm", enabled: true, availability: "ready"
            )
        ]
    }

    private var currentAgentObj: DesktopAgentCapability? {
        agents.first { $0.name == selectedAgent }
    }

    private var isACPAgent: Bool {
        currentAgentObj?.runtime == "acp"
    }

    private var currentACPModels: DesktopACPModels? {
        acpModelsCache[selectedAgent]
    }

    private var availableThinkingLevels: [String] {
        if isACPAgent {
            return currentACPModels?.thinkingLevels ?? []
        }
        return selectedLLMThinkingLevels
    }

    private var isStreaming: Bool {
        awaitingResponse || !streamingThinking.isEmpty || !streamingText.isEmpty || !activeTools.isEmpty || !activeSubAgents.isEmpty
    }

    private var totalAttachmentCount: Int {
        pendingImages.count + pendingFiles.count
    }

    private var canSend: Bool {
        if sending || isStreaming { return false }
        let hasText = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard hasText || totalAttachmentCount > 0 else { return false }
        if let agent = currentAgentObj, !agent.isReady { return false }
        return true
    }

    private var agentPillTitle: String {
        if let a = currentAgentObj {
            return "\(a.icon) \(a.displayName)"
        }
        return selectedAgent == "main" ? "🦀 默认助手" : "🤖 \(selectedAgent)"
    }

    private var modelPillTitle: String {
        if isACPAgent {
            if !selectedModel.isEmpty {
                if let match = currentACPModels?.models.first(where: { $0.id == selectedModel }) {
                    return match.name
                }
                return selectedModel
            }
            if let def = currentACPModels?.defaultModel, !def.isEmpty {
                if let match = currentACPModels?.models.first(where: { $0.id == def }) {
                    return match.name
                }
                return def
            }
            return "默认模型"
        }
        if !selectedModel.isEmpty {
            return selectedModel
        }
        return "桌面默认模型"
    }

    private var messages: [DesktopMessage] {
        history.rows
    }

    private static func isRenderable(_ msg: DesktopMessage) -> Bool {
        if msg.role == "user" || msg.role == "tool" || msg.role == "tool_confirm" { return true }
        return msg.isAssistant && (!msg.displayContent.isEmpty || !(msg.reasoningContent ?? "").isEmpty)
    }

    private var scrollSignal: String {
        "\(loading)-\(messages.last?.id ?? 0)-\(optimisticUserMessage != nil)-\(streamingText.count)-\(streamingThinking.count)-\(activeTools.count)-\(activeSubAgents.count)-\(awaitingResponse)"
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        if loading {
                            ProgressView("正在加载桌面会话…")
                                .frame(maxWidth: .infinity)
                                .padding(.top, 40)
                        } else if history.hasMore {
                            Group {
                                if loadingOlder {
                                    HStack(spacing: 8) {
                                        ProgressView()
                                            .controlSize(.small)
                                        Text("正在加载更早消息…")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                } else {
                                    Button {
                                        _Concurrency.Task { await loadOlderMessages(proxy: proxy) }
                                    } label: {
                                        Label("加载更早消息", systemImage: "arrow.up.circle")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .onAppear {
                                guard hasDoneInitialScroll && !isPerformingInitialScroll && !loadingOlder && !isNearBottom else { return }
                                _Concurrency.Task { await loadOlderMessages(proxy: proxy) }
                            }
                        }
                        ForEach(messages) { msg in
                            DesktopMessageRow(
                                message: msg,
                                sessionID: session.sessionID,
                                link: link
                            )
                            .id(msg.id)
                        }
                        if optimisticUserMessage != nil || !optimisticUserImages.isEmpty {
                            HStack {
                                Spacer(minLength: 48)
                                VStack(alignment: .trailing, spacing: 6) {
                                    if !optimisticUserImages.isEmpty {
                                        HStack(spacing: 6) {
                                            ForEach(Array(optimisticUserImages.enumerated()), id: \.offset) { _, img in
                                                Image(uiImage: img)
                                                    .resizable()
                                                    .scaledToFill()
                                                    .frame(width: 72, height: 72)
                                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                            }
                                        }
                                    }
                                    if let optimisticUserMessage, !optimisticUserMessage.isEmpty {
                                        Text(optimisticUserMessage)
                                            .lineSpacing(2)
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 10)
                                            .background(.teal.opacity(0.16), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                                    .strokeBorder(.teal.opacity(0.22), lineWidth: 0.5)
                                            )
                                    }
                                }
                            }
                            .id("optimistic-user")
                        }
                        if isStreaming {
                            streamingRow
                                .id("streaming")
                        }
                        if let error {
                            HStack(spacing: 8) {
                                Label(error, systemImage: "exclamationmark.triangle")
                                    .font(.footnote)
                                    .foregroundStyle(.orange)
                                Spacer(minLength: 4)
                                Button("关闭") { self.error = nil }
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Color.clear
                            .frame(height: 1)
                            .id("desktop-bottom")
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 16)
                }
                .defaultScrollAnchor(.bottom, for: .initialOffset)
                .simultaneousGesture(
                    TapGesture().onEnded {
                        if composerFocused { composerFocused = false }
                    }
                )
                .scrollDismissesKeyboard(.interactively)
                .onScrollGeometryChange(for: Bool.self) { geo in
                    let maxOffset = max(0, geo.contentSize.height - geo.containerSize.height)
                    return (maxOffset - geo.contentOffset.y) <= 120
                } action: { _, near in
                    guard hasDoneInitialScroll && !isPerformingInitialScroll else { return }
                    isNearBottom = near
                }
                .onChange(of: scrollSignal) { _, _ in
                    if !hasDoneInitialScroll {
                        guard !loading else { return }
                        if messages.isEmpty && !isStreaming {
                            hasDoneInitialScroll = true
                            isNearBottom = true
                            return
                        }
                        performInitialScrollToBottom(proxy)
                        return
                    }
                    guard isNearBottom && !loadingOlder else { return }
                    if isStreaming || optimisticUserMessage != nil {
                        proxy.scrollTo("desktop-bottom", anchor: .bottom)
                    } else if !messages.isEmpty {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo("desktop-bottom", anchor: .bottom)
                        }
                    }
                }
                .onChange(of: pendingJumpMessageID) { _, targetID in
                    guard let targetID else { return }
                    pendingJumpMessageID = nil
                    _Concurrency.Task {
                        await jumpToMessage(id: targetID, proxy: proxy)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if hasDoneInitialScroll && !isPerformingInitialScroll && !isNearBottom && (!messages.isEmpty || isStreaming) {
                        Button {
                            isNearBottom = true
                            withAnimation(.easeOut(duration: 0.25)) {
                                proxy.scrollTo("desktop-bottom", anchor: .bottom)
                            }
                        } label: {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.primary)
                                .frame(width: 36, height: 36)
                                .background(.ultraThinMaterial, in: Circle())
                                .overlay(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                                .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("回到底部")
                        .padding(.trailing, 16)
                        .padding(.bottom, 10)
                        .transition(.opacity.combined(with: .scale(scale: 0.85)))
                    }
                }
                .animation(.easeInOut(duration: 0.18), value: isNearBottom)
            }

            if !pendingRequests.isEmpty {
                inlineApprovalStrip
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if recorder.isRecording {
                HStack(spacing: 8) {
                    Image(systemName: "waveform").foregroundStyle(.red)
                    Text(recorder.onServer ? "正在语音输入（经苹果服务器）…" : "正在本机语音输入…")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("取消") {
                        recorder.cancel()
                        draft = dictationBaseDraft
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    Button("完成") {
                        _Concurrency.Task { await stopDictation() }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
                }
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background(.red.opacity(0.08), in: Capsule())
                .padding(.horizontal, 12)
                .padding(.top, 4)
            }

            if uploadingAttachments {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(.teal)
                    Text("正在上传附件到桌面…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(.teal.opacity(0.08), in: Capsule())
                .padding(.horizontal, 12)
                .padding(.top, 4)
            }

            if totalAttachmentCount > 0 {
                stagedAttachmentStrip
            }

            composerBar
        }
        .animation(.easeInOut(duration: 0.2), value: pendingRequests.count)
        .navigationTitle(session.title.isEmpty ? "桌面会话" : session.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showingOutline = true
                    _Concurrency.Task { await loadOutline() }
                } label: {
                    Image(systemName: "list.bullet.indent")
                }
                .accessibilityLabel("会话大纲")
                .disabled(loading)

                Button {
                    _Concurrency.Task {
                        await link.probe()
                        await loadInitialData()
                        sseGeneration &+= 1
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel("刷新并重连")
                .disabled(loading)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { topControlStrip }
        .sheet(isPresented: $showingOutline) {
            DesktopOutlineSheet(
                points: outlinePoints,
                loading: loadingOutline,
                onRefresh: { _Concurrency.Task { await loadOutline() } },
                onSelect: { point in
                    showingOutline = false
                    pendingJumpMessageID = point.id
                }
            )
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
                onUpdateACPModels: { acpModelsCache[selectedAgent] = $0 },
                onUpdateLLMEfforts: { selectedLLMThinkingLevels = $0 },
                onUpdateProviders: { providers = $0 }
            )
        }
        .sheet(item: $activeApproval) { req in
            RequestDecisionSheet(request: req) { decision, answer in
                await decideInline(req, decision: decision, answer: answer)
            }
        }
        .photosPicker(
            isPresented: $showingPhotos,
            selection: $photoItems,
            maxSelectionCount: max(1, Self.maxAttachments - totalAttachmentCount),
            matching: .images
        )
        .onChange(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            _Concurrency.Task { await loadSelectedPhotos(items) }
        }
        .fullScreenCover(isPresented: $showingCamera) {
            CameraPhotoPicker { data in
                stageCapturedPhoto(data)
            }
        }
        .fullScreenCover(isPresented: $showingScanner) {
            DocumentScannerView(
                onScanPDF: { url in
                    stagePickedURLs([url])
                },
                onError: { msg in
                    error = msg
                }
            )
        }
        .sheet(isPresented: $showingFilePicker) {
            DocumentPicker(types: [.item]) { urls in
                stagePickedURLs(urls)
            }
        }
        .task {
            network.start()
            await loadInitialData()
        }
        .onChange(of: network.pathRevision) { _, _ in
            guard scenePhase == .active else { return }
            _Concurrency.Task {
                await link.probe()
                await loadMessages()
                await refreshPendingRequests()
                sseGeneration &+= 1
            }
        }
        .task(id: "\(sseGeneration)-\(scenePhase == .active)") {
            guard scenePhase == .active else {
                sseConnected = false
                return
            }
            await subscribeSSE()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            _Concurrency.Task {
                await loadMessages()
                await refreshPendingRequests()
            }
        }
        .onChange(of: recorder.transcript) { _, newText in
            guard recorder.isRecording, !newText.isEmpty else { return }
            draft = dictationBaseDraft.isEmpty ? newText : dictationBaseDraft + " " + newText
        }
        .onChange(of: recorder.error) { _, err in
            if let err, !err.isEmpty { error = err }
        }
        .onDisappear {
            initialScrollTask?.cancel()
            if recorder.isRecording { recorder.cancel() }
        }
    }

    // MARK: - Top Control Strip (Connection + Agent + Model + Thinking)

    private var topControlStrip: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    // Live SSE status pill
                    HStack(spacing: 4) {
                        Circle()
                            .fill(sseConnected ? Color.green : Color.orange)
                            .frame(width: 7, height: 7)
                        if !sseConnected {
                            Text("重连中")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                    }
                    .padding(.horizontal, sseConnected ? 6 : 8)
                    .padding(.vertical, 6)
                    .background(Color(uiColor: .quaternarySystemFill), in: Capsule())
                    .accessibilityLabel(sseConnected ? "实时连接正常" : "实时连接断开，正在重连")

                    // Agent picker menu
                    Menu {
                        ForEach(agents) { agent in
                            Button {
                                switchAgent(to: agent)
                            } label: {
                                let label = agent.isReady
                                    ? "\(agent.icon) \(agent.displayName)"
                                    : "\(agent.icon) \(agent.displayName)（未就绪）"
                                if agent.name == selectedAgent {
                                    Label(label, systemImage: "checkmark")
                                } else {
                                    Text(label)
                                }
                            }
                            .disabled(!agent.isReady)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(agentPillTitle)
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                    }
                    .disabled(sending || isStreaming)
                    .accessibilityLabel("选择桌面 Agent")

                    // Model picker pill
                    Button {
                        showingModelPicker = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "sparkles")
                                .foregroundStyle(.teal)
                            Text(modelPillTitle)
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(sending || isStreaming)
                    .accessibilityLabel("选择桌面模型")

                    // Thinking level pill (ACP or LLM with reasoning_efforts or explicit clear)
                    if !availableThinkingLevels.isEmpty {
                        Menu {
                            Button {
                                selectedThinkingLevel = ""
                            } label: {
                                if selectedThinkingLevel.isEmpty {
                                    Label("默认强度", systemImage: "checkmark")
                                } else {
                                    Text("默认强度")
                                }
                            }
                            ForEach(availableThinkingLevels, id: \.self) { level in
                                Button {
                                    selectedThinkingLevel = level
                                } label: {
                                    if selectedThinkingLevel == level {
                                        Label(Self.thinkingLabel(level), systemImage: "checkmark")
                                    } else {
                                        Text(Self.thinkingLabel(level))
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "brain")
                                    .font(.caption2)
                                    .foregroundStyle(.teal)
                                Text(selectedThinkingLevel.isEmpty ? "默认思考" : Self.thinkingLabel(selectedThinkingLevel))
                                    .lineLimit(1)
                                Image(systemName: "chevron.down")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                        }
                        .disabled(sending || isStreaming)
                    } else if !selectedThinkingLevel.isEmpty {
                        Button {
                            selectedThinkingLevel = ""
                        } label: {
                            HStack(spacing: 4) {
                                Text("思考：\(Self.thinkingLabel(selectedThinkingLevel))")
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption2)
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.teal)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color.teal.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(sending || isStreaming)
                        .accessibilityLabel("清除思考强度设置")
                    }

                    if let ws = session.workspace, !ws.isEmpty {
                        let folder = (ws as NSString).lastPathComponent
                        if !folder.isEmpty {
                            Label(folder, systemImage: "folder")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(Color(uiColor: .quaternarySystemFill), in: Capsule())
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 7)
            }
            Rectangle()
                .fill(Color.primary.opacity(0.06))
                .frame(height: 0.5)
        }
        .background(.background)
    }

    // MARK: - Inline Approval Strip

    private var inlineApprovalStrip: some View {
        VStack(spacing: 6) {
            if pendingRequests.count == 1, let req = pendingRequests.first {
                inlineApprovalBanner(req, index: nil, total: 1)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(pendingRequests.enumerated()), id: \.element.id) { idx, req in
                            inlineApprovalBanner(req, index: idx + 1, total: pendingRequests.count)
                                .frame(width: 300)
                        }
                    }
                    .padding(.horizontal, 12)
                }
            }
        }
        .padding(.top, 6)
    }

    private func inlineApprovalBanner(_ request: DesktopRequest, index: Int?, total: Int) -> some View {
        let detail = request.parsedDetail
        let accent: Color = request.isHighRisk ? .red : .orange
        return Button {
            activeApproval = request
        } label: {
            HStack(spacing: 10) {
                Image(systemName: request.isHighRisk ? "exclamationmark.shield.fill" : "bell.badge.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accent)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("等待你审批")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(accent)
                        if let index, total > 1 {
                            Text("\(index)/\(total)")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(accent, in: Capsule())
                        }
                    }
                    Text(detail.codePreview ?? detail.actionHeadline)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Text("去处理")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(accent, in: Capsule())
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(accent.opacity(0.28), lineWidth: 0.75)
            )
            .padding(.horizontal, index == nil ? 12 : 0)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Streaming & Composer

    private var streamingRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    guard hasStreamingDetails else { return }
                    withAnimation(.easeInOut(duration: 0.18)) { thinkingExpanded.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(.teal)
                        Text(streamingHeaderTitle)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 6)
                        if hasStreamingDetails {
                            Image(systemName: thinkingExpanded ? "chevron.up" : "chevron.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if thinkingExpanded && hasStreamingDetails {
                    Divider().padding(.horizontal, 12)
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(activeSubAgents) { sub in
                            HStack(spacing: 6) {
                                Image(systemName: "person.2.wave.2")
                                    .font(.caption2)
                                    .foregroundStyle(.teal)
                                Text("子 Agent：\(sub.displayName)" + (sub.task.isEmpty ? "" : " · \(sub.task)"))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                        ForEach(activeTools) { tool in
                            HStack(spacing: 6) {
                                Image(systemName: "wrench.and.screwdriver")
                                    .font(.caption2)
                                    .foregroundStyle(.teal)
                                Text("\(tool.name)" + (tool.summary.isEmpty ? "" : " · \(tool.summary)"))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                        if !streamingThinking.isEmpty {
                            Text(streamingThinking)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(12)
                }
            }
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
            )
            if !streamingText.isEmpty {
                MarkdownMessageView(text: streamingText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var hasStreamingDetails: Bool {
        !streamingThinking.isEmpty || !activeTools.isEmpty || !activeSubAgents.isEmpty
    }

    private var streamingHeaderTitle: String {
        if let sub = activeSubAgents.last {
            return "子 Agent 执行中：\(sub.displayName)"
        }
        if let tool = activeTools.last {
            return "正在执行：\(tool.name)"
        }
        if !streamingThinking.isEmpty {
            return "正在思考（\(streamingThinking.count) 字）"
        }
        return "正在等待桌面响应…"
    }

    private var stagedAttachmentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(pendingImages) { img in
                    ZStack(alignment: .topTrailing) {
                        Group {
                            if let ui = img.thumbnail {
                                Image(uiImage: ui)
                                    .resizable()
                                    .scaledToFill()
                            } else {
                                Color.secondary.opacity(0.15)
                                    .overlay(Image(systemName: "photo").foregroundStyle(.secondary))
                            }
                        }
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
                        )

                        Button {
                            pendingImages.removeAll { $0.id == img.id }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.white, .black.opacity(0.7))
                        }
                        .offset(x: 4, y: -4)
                        .disabled(sending)
                        .accessibilityLabel("移除图片")
                    }
                    .padding(.top, 4)
                    .padding(.trailing, 4)
                }

                ForEach(pendingFiles) { file in
                    HStack(spacing: 6) {
                        Image(systemName: "doc.fill")
                            .font(.caption)
                            .foregroundStyle(.teal)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(file.name)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                                .frame(maxWidth: 140, alignment: .leading)
                            Text(Self.formatByteCount(file.byteCount))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Button {
                            pendingFiles.removeAll { $0.id == file.id }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .disabled(sending)
                        .accessibilityLabel("移除附件 \(file.name)")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color(uiColor: .secondarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                    )
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .padding(.bottom, 2)
        }
    }

    private var composerBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Menu {
                if CameraPhotoPicker.isAvailable {
                    Button { showingCamera = true } label: {
                        Label("拍照", systemImage: "camera")
                    }
                }
                Button { showingPhotos = true } label: {
                    Label("从相册选图", systemImage: "photo.on.rectangle")
                }
                if DocumentScannerView.isSupported {
                    Button { showingScanner = true } label: {
                        Label("扫描文稿", systemImage: "doc.viewfinder")
                    }
                }
                Button { showingFilePicker = true } label: {
                    Label("选择文件", systemImage: "paperclip")
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(totalAttachmentCount >= Self.maxAttachments ? Color.secondary : Color.primary)
                    .frame(width: 38, height: 38)
                    .background(Color(uiColor: .secondarySystemFill), in: Circle())
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .disabled(sending || isStreaming || totalAttachmentCount >= Self.maxAttachments)
            .accessibilityLabel("添加图片或文件")

            HStack(alignment: .bottom, spacing: 4) {
                TextField("在桌面会话继续追问…", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...5)
                    .focused($composerFocused)
                    .padding(.leading, 14)
                    .padding(.vertical, 9)

                HStack(spacing: 4) {
                    if !isStreaming {
                        Button {
                            _Concurrency.Task { await toggleDictation() }
                        } label: {
                            Image(systemName: recorder.isRecording ? "stop.circle.fill" : "mic")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(recorder.isRecording ? .red : .secondary)
                                .frame(width: 32, height: 32)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(sending)
                        .accessibilityLabel(recorder.isRecording ? "结束语音输入" : "语音输入")
                    }

                    Button {
                        if isStreaming {
                            _Concurrency.Task { await abortTurn() }
                        } else {
                            _Concurrency.Task { await sendFollowUp() }
                        }
                    } label: {
                        Group {
                            if sending || aborting {
                                ProgressView()
                                    .controlSize(.mini)
                                    .tint(.white)
                            } else if isStreaming {
                                Image(systemName: "stop.fill")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.white)
                            } else {
                                Image(systemName: "arrow.up")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(canSend ? Color.white : Color.secondary.opacity(0.6))
                            }
                        }
                        .frame(width: 32, height: 32)
                        .background(
                            (isStreaming || canSend || sending) ? Color.teal : Color.primary.opacity(0.08),
                            in: Circle()
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(isStreaming ? aborting : !canSend)
                    .accessibilityLabel(isStreaming ? "停止桌面生成" : "发送")
                }
                .padding(.trailing, 4)
                .padding(.bottom, 4)
            }
            .background(
                Color(uiColor: .secondarySystemFill),
                in: RoundedRectangle(cornerRadius: 21, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 21, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            )
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    // MARK: - Actions & Data Loading

    private func performInitialScrollToBottom(_ proxy: ScrollViewProxy) {
        hasDoneInitialScroll = true
        isPerformingInitialScroll = true
        isNearBottom = true
        initialScrollTask?.cancel()
        proxy.scrollTo("desktop-bottom", anchor: .bottom)
        initialScrollTask = _Concurrency.Task { @MainActor in
            defer { isPerformingInitialScroll = false }
            // LazyVStack estimates heights on the first pass; re-pin once layout settles.
            try? await _Concurrency.Task.sleep(for: .milliseconds(80))
            guard !_Concurrency.Task.isCancelled else { return }
            proxy.scrollTo("desktop-bottom", anchor: .bottom)
            try? await _Concurrency.Task.sleep(for: .milliseconds(80))
            guard !_Concurrency.Task.isCancelled else { return }
            proxy.scrollTo("desktop-bottom", anchor: .bottom)
            isNearBottom = true
        }
    }

    private func toggleDictation() async {
        if recorder.isRecording {
            await stopDictation()
        } else {
            dictationBaseDraft = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            await recorder.start()
            if let err = recorder.error { error = err }
        }
    }

    private func stopDictation() async {
        let finalText = await recorder.stop()
        if !finalText.isEmpty {
            draft = dictationBaseDraft.isEmpty ? finalText : dictationBaseDraft + " " + finalText
        }
    }

    private func switchAgent(to agent: DesktopAgentCapability) {
        let wasACP = isACPAgent
        let willBeACP = agent.runtime == "acp"
        selectedAgent = agent.name
        if wasACP != willBeACP {
            selectedModel = ""
            selectedProvider = ""
            selectedThinkingLevel = ""
            selectedLLMThinkingLevels = []
        }
        if willBeACP && acpModelsCache[agent.name] == nil {
            _Concurrency.Task {
                if let fetched = try? await link.fetchACPModels(agent: agent.name) {
                    acpModelsCache[agent.name] = fetched
                }
            }
        }
    }

    private func loadInitialData() async {
        // Hydrate cached providers immediately so pickers are ready without waiting.
        if !link.cachedProviders.isEmpty {
            providers = link.cachedProviders.filter { $0.enabled && $0.type != "gemini-subscription" }
        }
        async let msgsTask: Void = loadMessages()
        async let reqsTask: Void = refreshPendingRequests()
        // Prefetch metadata in parallel without blocking message display.
        _Concurrency.Task {
            if link.capabilities == nil {
                _ = try? await link.fetchCapabilities()
            }
            if let fetchedProviders = try? await link.listProviders() {
                providers = fetchedProviders.filter { $0.enabled && $0.type != "gemini-subscription" }
            }
            if isACPAgent {
                if let fetched = try? await link.fetchACPModels(agent: selectedAgent) {
                    acpModelsCache[selectedAgent] = fetched
                }
            }
        }
        _ = await (msgsTask, reqsTask)
    }

    private func loadMessages() async {
        do {
            try await history.syncLatest(using: link, sessionID: session.sessionID)
            if let pending = optimisticUserMessage,
               history.rows.last(where: { $0.role == "user" })?.displayContent.trimmingCharacters(in: .whitespacesAndNewlines) == pending {
                optimisticUserMessage = nil
                optimisticUserImages = []
            }
            error = nil
        } catch let e as DesktopLinkError {
            error = e.message
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func loadOlderMessages(proxy: ScrollViewProxy) async {
        guard !loadingOlder && history.hasMore else { return }
        let anchorID = messages.first(where: Self.isRenderable)?.id
        loadingOlder = true
        defer { loadingOlder = false }
        do {
            let prepended = try await history.loadOlder(using: link, sessionID: session.sessionID)
            if prepended, let anchorID {
                proxy.scrollTo(anchorID, anchor: .top)
                try? await _Concurrency.Task.sleep(for: .milliseconds(40))
                proxy.scrollTo(anchorID, anchor: .top)
            }
        } catch let e as DesktopLinkError {
            error = e.message
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func refreshPendingRequests() async {
        if let reqs = try? await link.fetchPendingRequests(sessionID: session.sessionID) {
            pendingRequests = reqs
        }
    }

    private func loadOutline() async {
        loadingOutline = true
        defer { loadingOutline = false }
        let branch = history.branch.isEmpty ? nil : history.branch
        if let fetched = try? await link.sessionOutline(sessionID: session.sessionID, branch: branch) {
            outlinePoints = fetched
        }
    }

    private func jumpToMessage(id targetID: Int, proxy: ScrollViewProxy) async {
        // Auto-paginate older history pages if the target turn isn't loaded yet.
        var attempts = 0
        while !messages.contains(where: { $0.id == targetID }), history.hasMore, attempts < 8 {
            attempts += 1
            loadingOlder = true
            let loaded = (try? await history.loadOlder(using: link, sessionID: session.sessionID)) ?? false
            loadingOlder = false
            if !loaded { break }
        }
        isNearBottom = false
        try? await _Concurrency.Task.sleep(for: .milliseconds(60))
        withAnimation(.easeOut(duration: 0.25)) {
            proxy.scrollTo(targetID, anchor: .top)
        }
    }

    private func decideInline(_ request: DesktopRequest, decision: DesktopLink.Decision, answer: String) async -> String? {
        do {
            try await link.decide(request, decision: decision, answer: answer)
            pendingRequests.removeAll { $0.requestKey == request.requestKey }
            await link.refresh()
            return nil
        } catch let e as DesktopLinkError {
            if case .conflict = e {
                pendingRequests.removeAll { $0.requestKey == request.requestKey }
                await refreshPendingRequests()
                await loadMessages()
            }
            return e.message
        } catch {
            return error.localizedDescription
        }
    }

    private func subscribeSSE() async {
        @MainActor
        final class DeltaCoalescer {
            var text = ""
            var thinking = ""
            var lastFlush = Date.distantPast
            var pendingTask: _Concurrency.Task<Void, Never>?
            let onFlush: (String, String) -> Void

            init(onFlush: @escaping (String, String) -> Void) {
                self.onFlush = onFlush
            }

            func push(text deltaText: String = "", thinking deltaThinking: String = "") {
                if !deltaText.isEmpty { text += deltaText }
                if !deltaThinking.isEmpty { thinking += deltaThinking }
                let now = Date()
                if now.timeIntervalSince(lastFlush) >= 0.05 {
                    flush()
                } else if pendingTask == nil {
                    pendingTask = _Concurrency.Task { @MainActor [weak self] in
                        try? await _Concurrency.Task.sleep(for: .milliseconds(50))
                        guard !_Concurrency.Task.isCancelled else { return }
                        self?.flush()
                    }
                }
            }

            func flush() {
                pendingTask?.cancel()
                pendingTask = nil
                guard !text.isEmpty || !thinking.isEmpty else { return }
                let outText = text
                let outThinking = thinking
                text = ""
                thinking = ""
                lastFlush = Date()
                onFlush(outText, outThinking)
            }

            func reset() {
                pendingTask?.cancel()
                pendingTask = nil
                text = ""
                thinking = ""
            }
        }

        var attempt = 0
        let coalescer = DeltaCoalescer { outText, outThinking in
            if !outText.isEmpty { streamingText += outText }
            if !outThinking.isEmpty { streamingThinking += outThinking }
        }
        defer { coalescer.reset() }

        while !_Concurrency.Task.isCancelled {
            guard scenePhase == .active, let stream = link.eventStream(sessionID: session.sessionID) else {
                sseConnected = false
                return
            }
            do {
                for try await event in stream {
                    sseConnected = true
                    attempt = 0
                    switch event {
                    case .connected(let running):
                        if running {
                            awaitingResponse = true
                            LiveActivityCoordinator.shared.startOrUpdateDesktopSession(
                                desktopName: desktopShortName,
                                iconName: desktopIconName,
                                desktopHost: desktopHost,
                                sessionID: session.sessionID,
                                title: sessionDisplayTitle,
                                status: "in_progress",
                                stepSummary: "桌面端正在运行…"
                            )
                        }
                    case .thinkingDelta(let s):
                        awaitingResponse = true
                        coalescer.push(thinking: s)
                        LiveActivityCoordinator.shared.startOrUpdateDesktopSession(
                            desktopName: desktopShortName,
                            iconName: desktopIconName,
                            desktopHost: desktopHost,
                            sessionID: session.sessionID,
                            title: sessionDisplayTitle,
                            status: "thinking",
                            stepSummary: "桌面端正在深度思考…"
                        )
                    case .textDelta(let s):
                        awaitingResponse = true
                        coalescer.push(text: s)
                        let tail = (streamingText + s).split(separator: "\n").last.map(String.init) ?? "桌面端正在回复…"
                        LiveActivityCoordinator.shared.startOrUpdateDesktopSession(
                            desktopName: desktopShortName,
                            iconName: desktopIconName,
                            desktopHost: desktopHost,
                            sessionID: session.sessionID,
                            title: sessionDisplayTitle,
                            status: "in_progress",
                            stepSummary: tail
                        )
                    case .toolCall(let id, let name, let summary):
                        coalescer.flush()
                        awaitingResponse = true
                        activeTools.append(ActiveTool(id: id, name: name, summary: summary))
                        LiveActivityCoordinator.shared.startOrUpdateDesktopSession(
                            desktopName: desktopShortName,
                            iconName: desktopIconName,
                            desktopHost: desktopHost,
                            sessionID: session.sessionID,
                            title: sessionDisplayTitle,
                            status: "tool",
                            stepSummary: summary.isEmpty ? "正在执行 \(name)…" : "\(name)：\(summary)"
                        )
                    case .toolResult(let id, let name, _, _):
                        coalescer.flush()
                        if let idx = activeTools.firstIndex(where: { !id.isEmpty && $0.id == id }) {
                            activeTools.remove(at: idx)
                        } else if let idx = activeTools.lastIndex(where: { $0.name == name }) {
                            activeTools.remove(at: idx)
                        }
                    case .subAgentStart(let id, _, let displayName, let task):
                        coalescer.flush()
                        awaitingResponse = true
                        activeSubAgents.append(ActiveSubAgent(id: id.isEmpty ? UUID().uuidString : id, displayName: displayName, task: task))
                        LiveActivityCoordinator.shared.startOrUpdateDesktopSession(
                            desktopName: desktopShortName,
                            iconName: desktopIconName,
                            desktopHost: desktopHost,
                            sessionID: session.sessionID,
                            title: sessionDisplayTitle,
                            status: "in_progress",
                            stepSummary: task.isEmpty ? "子 Agent \(displayName) 执行中…" : "\(displayName)：\(task)"
                        )
                    case .subAgentDone(let id, let name):
                        if let idx = activeSubAgents.firstIndex(where: { !id.isEmpty && $0.id == id }) {
                            activeSubAgents.remove(at: idx)
                        } else if let idx = activeSubAgents.lastIndex(where: { $0.displayName == name }) {
                            activeSubAgents.remove(at: idx)
                        }
                    case .confirmRequest, .inputRequest:
                        coalescer.flush()
                        await refreshPendingRequests()
                        let headline = pendingRequests.first?.title ?? "有新的操作等待你确认"
                        LiveActivityCoordinator.shared.startOrUpdateDesktopSession(
                            desktopName: desktopShortName,
                            iconName: desktopIconName,
                            desktopHost: desktopHost,
                            sessionID: session.sessionID,
                            title: sessionDisplayTitle,
                            status: "waiting_user",
                            stepSummary: headline,
                            pendingApprovals: max(1, pendingRequests.count)
                        )
                    case .requestResolved(let key, _):
                        pendingRequests.removeAll { $0.requestKey == key }
                        if pendingRequests.isEmpty && isStreaming {
                            LiveActivityCoordinator.shared.startOrUpdateDesktopSession(
                                desktopName: desktopShortName,
                                iconName: desktopIconName,
                                desktopHost: desktopHost,
                                sessionID: session.sessionID,
                                title: sessionDisplayTitle,
                                status: "in_progress",
                                stepSummary: "已处理，继续执行…",
                                pendingApprovals: 0,
                                createIfMissing: false
                            )
                        }
                    case .messageCreated:
                        coalescer.flush()
                        // Reload persisted messages (e.g. user turn or intermediate bubble) without
                        // wiping active thinking/tool state mid-turn.
                        await loadMessages()
                    case .turnDone:
                        let finalPreview = streamingText
                            .split(separator: "\n", omittingEmptySubsequences: true)
                            .first.map(String.init) ?? ""
                        coalescer.reset()
                        awaitingResponse = false
                        optimisticUserMessage = nil
                        optimisticUserImages = []
                        streamingText = ""
                        streamingThinking = ""
                        activeTools = []
                        activeSubAgents = []
                        await loadMessages()
                        await refreshPendingRequests()
                        let persistedPreview = history.rows.reversed()
                            .first(where: { $0.isAssistant })?
                            .displayContent
                            .split(separator: "\n", omittingEmptySubsequences: true)
                            .first.map(String.init) ?? finalPreview
                        LiveActivityCoordinator.shared.endDesktopSession(
                            desktopHost: desktopHost,
                            sessionID: session.sessionID,
                            finalStatus: "done",
                            summary: persistedPreview.isEmpty ? "桌面端已完成回复" : persistedPreview
                        )
                    case .error(let msg):
                        coalescer.reset()
                        awaitingResponse = false
                        streamingText = ""
                        streamingThinking = ""
                        activeTools = []
                        activeSubAgents = []
                        error = msg
                        LiveActivityCoordinator.shared.endDesktopSession(
                            desktopHost: desktopHost,
                            sessionID: session.sessionID,
                            finalStatus: "failed",
                            summary: msg
                        )
                    case .keepalive, .taskUpdated:
                        coalescer.flush()
                    }
                }
                coalescer.flush()
            } catch DesktopLinkError.unauthorized {
                coalescer.flush()
                sseConnected = false
                error = DesktopLinkError.unauthorized.message
                return
            } catch {
                coalescer.flush()
                if _Concurrency.Task.isCancelled { return }
            }
            sseConnected = false
            if (link.config?.candidateURLs.count ?? 0) > 1 {
                await link.probe()
            }
            attempt = min(attempt + 1, 5)
            let delay = min(20.0, pow(2.0, Double(attempt)))
            try? await _Concurrency.Task.sleep(for: .seconds(delay))
        }
    }

    private func abortTurn() async {
        guard !aborting else { return }
        aborting = true
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        defer { aborting = false }
        do {
            try await link.abortSession(sessionID: session.sessionID)
            awaitingResponse = false
            streamingText = ""
            streamingThinking = ""
            activeTools = []
            activeSubAgents = []
            LiveActivityCoordinator.shared.endDesktopSession(
                desktopHost: desktopHost,
                sessionID: session.sessionID,
                finalStatus: "cancelled",
                summary: "已停止执行",
                immediate: true
            )
            await loadMessages()
        } catch let e as DesktopLinkError {
            error = e.message
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func loadSelectedPhotos(_ items: [PhotosPickerItem]) async {
        defer { photoItems = [] }
        var failed = 0
        for item in items {
            guard totalAttachmentCount < Self.maxAttachments else { break }
            if let raw = try? await item.loadTransferable(type: Data.self) {
                if !stageImageData(raw, name: "照片 \(pendingImages.count + 1).jpg") {
                    failed += 1
                }
            } else {
                failed += 1
            }
        }
        if failed > 0 {
            error = "有 \(failed) 张照片读取或压缩失败，已跳过。"
        }
    }

    private func stageCapturedPhoto(_ rawData: Data) {
        guard totalAttachmentCount < Self.maxAttachments else {
            error = "单条消息最多附带 \(Self.maxAttachments) 个附件。"
            return
        }
        if !stageImageData(rawData, name: "拍照 \(pendingImages.count + 1).jpg") {
            error = "照片处理失败，请重试。"
        }
    }

    @discardableResult
    private func stageImageData(_ rawData: Data, name: String) -> Bool {
        guard let prepared = try? ImageAttachmentStore.prepareJPEG(from: rawData),
              prepared.data.count <= ImageAttachmentStore.maxEncodedBytes else {
            return false
        }
        pendingImages.append(
            PendingImage(name: name, jpegData: prepared.data, thumbnail: UIImage(data: prepared.data))
        )
        return true
    }

    private func stagePickedURLs(_ urls: [URL]) {
        var skippedLimit = 0
        var skippedTooLarge: [String] = []
        var skippedUnreadable: [String] = []

        for url in urls {
            if pendingFiles.contains(where: { $0.url == url }) { continue }
            guard totalAttachmentCount < Self.maxAttachments else {
                skippedLimit += 1
                continue
            }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }

            let name = url.lastPathComponent.isEmpty ? "attachment" : url.lastPathComponent
            let utType = UTType(filenameExtension: url.pathExtension)
            let isRasterImage = utType?.conforms(to: .image) == true && utType != .svg

            if isRasterImage, let raw = try? Data(contentsOf: url),
               stageImageData(raw, name: name) {
                continue
            }

            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
                  let size = values.fileSize else {
                // Fall back to reading bytes when fileSizeKey is unavailable
                if let data = try? Data(contentsOf: url) {
                    if data.count > Self.maxFileBytes {
                        skippedTooLarge.append(name)
                    } else {
                        let mime = utType?.preferredMIMEType ?? "application/octet-stream"
                        pendingFiles.append(PendingFile(url: url, name: name, mimeType: mime, byteCount: data.count))
                    }
                } else {
                    skippedUnreadable.append(name)
                }
                continue
            }

            if size > Self.maxFileBytes {
                skippedTooLarge.append(name)
                continue
            }
            let mime = utType?.preferredMIMEType ?? "application/octet-stream"
            pendingFiles.append(PendingFile(url: url, name: name, mimeType: mime, byteCount: size))
        }

        var notices: [String] = []
        if !skippedTooLarge.isEmpty {
            notices.append("超过 20 MB 限制：\(skippedTooLarge.joined(separator: "、"))")
        }
        if !skippedUnreadable.isEmpty {
            notices.append("无法读取：\(skippedUnreadable.joined(separator: "、"))")
        }
        if skippedLimit > 0 {
            notices.append("单条消息最多附带 \(Self.maxAttachments) 个附件，已忽略多余的 \(skippedLimit) 个")
        }
        if !notices.isEmpty {
            error = notices.joined(separator: "；")
        }
    }

    private static func formatByteCount(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    private func sendFollowUp() async {
        if recorder.isRecording { await stopDictation() }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let imagesToSend = pendingImages
        let filesToSend = pendingFiles
        guard !text.isEmpty || !imagesToSend.isEmpty || !filesToSend.isEmpty else { return }

        // Read local file bytes up front before mutating UI state so unreadable
        // files fail fast without losing the draft.
        var filePayloads: [(PendingFile, Data)] = []
        for file in filesToSend {
            let accessed = file.url.startAccessingSecurityScopedResource()
            defer { if accessed { file.url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: file.url) else {
                error = "无法读取附件「\(file.name)」，请移除后重试。"
                return
            }
            if data.count > Self.maxFileBytes {
                error = "附件「\(file.name)」超过 20 MB 限制。"
                return
            }
            filePayloads.append((file, data))
        }

        draft = ""
        pendingImages = []
        pendingFiles = []
        error = nil
        composerFocused = false
        isNearBottom = true
        sending = true
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        defer {
            sending = false
            uploadingAttachments = false
        }

        do {
            var uploadedFiles: [UploadedDesktopFile] = []
            if !filePayloads.isEmpty {
                uploadingAttachments = true
                for (file, data) in filePayloads {
                    let uploaded = try await link.uploadFile(
                        name: file.name,
                        mimeType: file.mimeType,
                        data: data
                    )
                    uploadedFiles.append(uploaded)
                }
                uploadingAttachments = false
            }

            let imageDataURLs = imagesToSend.map {
                "data:image/jpeg;base64,\($0.jpegData.base64EncodedString())"
            }
            let composed = DesktopLink.formatAttachedFilesPrompt(
                message: text,
                files: uploadedFiles,
                imageCount: imageDataURLs.count
            )

            optimisticUserMessage = composed
            optimisticUserImages = imagesToSend.compactMap(\.thumbnail)
            awaitingResponse = true
            LiveActivityCoordinator.shared.startOrUpdateDesktopSession(
                desktopName: desktopShortName,
                iconName: desktopIconName,
                desktopHost: desktopHost,
                sessionID: session.sessionID,
                title: sessionDisplayTitle,
                status: "thinking",
                stepSummary: "已发送给 \(desktopShortName)，等待响应…"
            )

            try await link.sendPrompt(
                sessionID: session.sessionID,
                message: composed,
                images: imageDataURLs,
                agentName: selectedAgent,
                model: selectedModel.isEmpty ? nil : selectedModel,
                provider: (!isACPAgent && !selectedProvider.isEmpty) ? selectedProvider : nil,
                reasoningEffort: selectedThinkingLevel.isEmpty ? nil : selectedThinkingLevel
            )
            await loadMessages()
        } catch let e as DesktopLinkError {
            awaitingResponse = false
            optimisticUserMessage = nil
            optimisticUserImages = []
            error = e.message
            draft = text
            pendingImages = imagesToSend
            pendingFiles = filesToSend
        } catch {
            awaitingResponse = false
            optimisticUserMessage = nil
            optimisticUserImages = []
            self.error = error.localizedDescription
            draft = text
            pendingImages = imagesToSend
            pendingFiles = filesToSend
        }
    }

    static func thinkingLabel(_ raw: String) -> String {
        switch raw.lowercased() {
        case "none", "off": return "关闭"
        case "minimal": return "极低"
        case "low": return "低"
        case "medium": return "中"
        case "high": return "高"
        case "xhigh", "max": return "极高"
        default: return raw
        }
    }
}

// MARK: - Model Picker Sheet

struct DesktopModelPickerSheet: View {
    let link: DesktopLink
    let agentName: String
    let isACP: Bool
    let providers: [DesktopProviderInfo]
    let acpModels: DesktopACPModels?
    @Binding var selectedProvider: String
    @Binding var selectedModel: String
    @Binding var selectedThinkingLevel: String
    let onUpdateACPModels: (DesktopACPModels) -> Void
    var onUpdateLLMEfforts: (([String]) -> Void)? = nil
    var onUpdateProviders: (([DesktopProviderInfo]) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var localProviders: [DesktopProviderInfo] = []
    @State private var browsingProvider: String = ""
    @State private var providerModels: [String: [DesktopModelEntry]] = [:]
    @State private var loadingModels = false
    @State private var loadError: String?
    @State private var loadTask: _Concurrency.Task<Void, Never>?
    @State private var searchText = ""
    @State private var localACP: DesktopACPModels?

    private var activeACP: DesktopACPModels? { localACP ?? acpModels }
    private var activeProviders: [DesktopProviderInfo] { localProviders.isEmpty ? providers : localProviders }

    private var selectedLLMEntry: DesktopModelEntry? {
        guard !isACP, !selectedModel.isEmpty else { return nil }
        let prov = selectedProvider.isEmpty ? browsingProvider : selectedProvider
        return providerModels[prov]?.first(where: { $0.id == selectedModel })
    }

    var body: some View {
        NavigationStack {
            Group {
                if isACP {
                    acpContent
                } else {
                    llmContent
                }
            }
            .navigationTitle(isACP ? "选择 ACP 模型" : "选择桌面模型")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .task {
                if isACP {
                    if activeACP == nil {
                        await loadACP()
                    }
                } else {
                    if activeProviders.isEmpty {
                        await loadProviderList()
                    }
                    let initial = !selectedProvider.isEmpty
                        ? selectedProvider
                        : (activeProviders.first(where: \.isDefault)?.name ?? activeProviders.first?.name ?? "")
                    browsingProvider = initial
                    if !initial.isEmpty {
                        startLoadModels(for: initial)
                    }
                }
            }
            .onDisappear {
                loadTask?.cancel()
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func loadACP() async {
        loadingModels = true
        loadError = nil
        defer { loadingModels = false }
        do {
            let fetched = try await link.fetchACPModels(agent: agentName)
            localACP = fetched
            onUpdateACPModels(fetched)
        } catch let e as DesktopLinkError {
            loadError = e.message
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func loadProviderList() async {
        loadingModels = true
        loadError = nil
        defer { loadingModels = false }
        do {
            let fetched = try await link.listProviders()
            let usable = fetched.filter { $0.enabled && $0.type != "gemini-subscription" }
            localProviders = usable
            onUpdateProviders?(usable)
        } catch let e as DesktopLinkError {
            loadError = e.message
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func startLoadModels(for providerName: String, force: Bool = false) {
        loadTask?.cancel()
        if !force, providerModels[providerName] != nil {
            loadError = nil
            loadingModels = false
            return
        }
        loadTask = _Concurrency.Task {
            loadingModels = true
            loadError = nil
            do {
                let list = try await link.listProviderModels(providerName: providerName)
                guard !_Concurrency.Task.isCancelled, browsingProvider == providerName else { return }
                providerModels[providerName] = list
                loadingModels = false
            } catch is CancellationError {
            } catch let e as DesktopLinkError {
                guard !_Concurrency.Task.isCancelled, browsingProvider == providerName else { return }
                loadError = e.message
                loadingModels = false
            } catch {
                guard !_Concurrency.Task.isCancelled, browsingProvider == providerName else { return }
                loadError = error.localizedDescription
                loadingModels = false
            }
        }
    }

    private var acpContent: some View {
        List {
            Section {
                Button {
                    selectedModel = ""
                    if activeACP?.thinkingLevels.isEmpty ?? true { dismiss() }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("使用 Agent 默认模型").foregroundStyle(.primary)
                            if let def = activeACP?.defaultModel, !def.isEmpty {
                                Text(def).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if selectedModel.isEmpty {
                            Image(systemName: "checkmark").foregroundStyle(.teal)
                        }
                    }
                }
            }

            if loadingModels {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("正在获取可用模型…").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            } else if let loadError {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(loadError, systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(.orange)
                        Button("重试") { _Concurrency.Task { await loadACP() } }
                            .font(.caption.weight(.semibold))
                    }
                }
            } else if let acp = activeACP {
                if !acp.models.isEmpty {
                    Section("可用模型") {
                        ForEach(acp.models) { item in
                            Button {
                                selectedModel = item.id
                                if acp.thinkingLevels.isEmpty { dismiss() }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.name).foregroundStyle(.primary)
                                        if item.name != item.id {
                                            Text(item.id).font(.caption2).foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    if selectedModel == item.id {
                                        Image(systemName: "checkmark").foregroundStyle(.teal)
                                    }
                                }
                            }
                        }
                    }
                }
                if !acp.thinkingLevels.isEmpty {
                    Section("思考强度") {
                        Button {
                            selectedThinkingLevel = ""
                        } label: {
                            HStack {
                                Text("默认").foregroundStyle(.primary)
                                Spacer()
                                if selectedThinkingLevel.isEmpty {
                                    Image(systemName: "checkmark").foregroundStyle(.teal)
                                }
                            }
                        }
                        ForEach(acp.thinkingLevels, id: \.self) { level in
                            Button {
                                selectedThinkingLevel = level
                            } label: {
                                HStack {
                                    Text(DesktopSessionView.thinkingLabel(level)).foregroundStyle(.primary)
                                    Spacer()
                                    if selectedThinkingLevel == level {
                                        Image(systemName: "checkmark").foregroundStyle(.teal)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var llmContent: some View {
        List {
            Section {
                Button {
                    selectedModel = ""
                    selectedProvider = ""
                    selectedThinkingLevel = ""
                    onUpdateLLMEfforts?([])
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("沿用桌面默认模型").foregroundStyle(.primary)
                            Text("使用桌面端当前设置的默认供应商与模型").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if selectedModel.isEmpty {
                            Image(systemName: "checkmark").foregroundStyle(.teal)
                        }
                    }
                }
            }

            if !activeProviders.isEmpty {
                Section("桌面供应商") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(activeProviders) { provider in
                                let active = provider.name == browsingProvider
                                Button {
                                    browsingProvider = provider.name
                                    startLoadModels(for: provider.name)
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(provider.displayName)
                                        if provider.isDefault {
                                            Text("默认")
                                                .font(.caption2)
                                                .padding(.horizontal, 4)
                                                .padding(.vertical, 1)
                                                .background(active ? Color.white.opacity(0.22) : Color.teal.opacity(0.15), in: Capsule())
                                        }
                                    }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(active ? .white : .primary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(active ? Color.teal : Color(uiColor: .tertiarySystemFill), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
                }
            }

            if let efforts = selectedLLMEntry?.reasoningEfforts, !efforts.isEmpty {
                Section("思考强度（\(selectedModel)）") {
                    Button {
                        selectedThinkingLevel = ""
                    } label: {
                        HStack {
                            Text("默认").foregroundStyle(.primary)
                            Spacer()
                            if selectedThinkingLevel.isEmpty {
                                Image(systemName: "checkmark").foregroundStyle(.teal)
                            }
                        }
                    }
                    ForEach(efforts, id: \.self) { level in
                        Button {
                            selectedThinkingLevel = level
                        } label: {
                            HStack {
                                Text(DesktopSessionView.thinkingLabel(level)).foregroundStyle(.primary)
                                Spacer()
                                if selectedThinkingLevel == level {
                                    Image(systemName: "checkmark").foregroundStyle(.teal)
                                }
                            }
                        }
                    }
                }
            }

            Section {
                if loadingModels {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("正在加载模型列表…").font(.subheadline).foregroundStyle(.secondary)
                    }
                } else if let loadError {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(loadError, systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(.orange)
                        Button("重试") {
                            if activeProviders.isEmpty {
                                _Concurrency.Task {
                                    await loadProviderList()
                                    if let first = activeProviders.first?.name {
                                        browsingProvider = first
                                        startLoadModels(for: first, force: true)
                                    }
                                }
                            } else if !browsingProvider.isEmpty {
                                startLoadModels(for: browsingProvider, force: true)
                            }
                        }
                        .font(.caption.weight(.semibold))
                    }
                } else if filteredProviderModels.isEmpty {
                    Text(activeProviders.isEmpty ? "桌面端尚未配置供应商" : "暂无匹配模型")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    ForEach(filteredProviderModels) { entry in
                        Button {
                            selectedProvider = browsingProvider
                            selectedModel = entry.id
                            let efforts = entry.reasoningEfforts ?? []
                            onUpdateLLMEfforts?(efforts)
                            if !efforts.contains(selectedThinkingLevel) {
                                selectedThinkingLevel = ""
                            }
                            if efforts.isEmpty { dismiss() }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.id).foregroundStyle(.primary)
                                    if let owner = entry.ownedBy, !owner.isEmpty {
                                        Text(owner).font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if selectedModel == entry.id && (selectedProvider.isEmpty || selectedProvider == browsingProvider) {
                                    Image(systemName: "checkmark").foregroundStyle(.teal)
                                }
                            }
                        }
                    }
                }
            } header: {
                Text("模型列表")
            }
        }
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "筛选模型名称")
    }

    private var filteredProviderModels: [DesktopModelEntry] {
        let list = providerModels[browsingProvider] ?? []
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return list }
        return list.filter { $0.id.lowercased().contains(q) }
    }
}

// MARK: - Message Row

/// Bounded in-memory cache for lazily fetched desktop message thumbnails so
/// scrolling long multimodal conversations never grows RAM unboundedly or
/// decodes base64 payloads on the main thread.
@MainActor
private final class DesktopMessageImageCache {
    static let shared = DesktopMessageImageCache()

    private final class Box {
        let images: [UIImage]
        init(_ images: [UIImage]) { self.images = images }
    }

    private let cache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.countLimit = 48
        return c
    }()

    func images(for key: String) -> [UIImage]? {
        cache.object(forKey: key as NSString)?.images
    }

    func store(_ images: [UIImage], for key: String) {
        cache.setObject(Box(images), forKey: key as NSString)
    }
}

private struct DesktopMessageRow: View {
    let message: DesktopMessage
    let sessionID: String
    let link: DesktopLink
    @State private var images: [UIImage]?
    @State private var copied = false
    @State private var reasoningExpanded = false

    private var cacheKey: String { "\(sessionID)#\(message.id)" }

    private var textContent: String {
        message.displayContent
    }

    var body: some View {
        if let visualTool = message.visualToolName {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.caption2)
                        .foregroundStyle(.teal)
                    Text("工具视觉输出 · \(visualTool)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if message.hasImages == true {
                    if let imgs = images, !imgs.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Array(imgs.enumerated()), id: \.offset) { _, img in
                                    Image(uiImage: img)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 140, height: 100)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
                                        )
                                }
                            }
                        }
                    } else {
                        Label("正在加载视觉预览…", systemImage: "photo")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .task(id: message.id) {
                await loadImagesIfNeeded()
            }
        } else if message.role == "user" {
            HStack {
                Spacer(minLength: 48)
                VStack(alignment: .trailing, spacing: 6) {
                    if message.hasImages == true {
                        if let imgs = images, !imgs.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(Array(imgs.enumerated()), id: \.offset) { _, img in
                                        Image(uiImage: img)
                                            .resizable()
                                            .scaledToFill()
                                            .frame(width: 72, height: 72)
                                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
                                            )
                                    }
                                }
                            }
                        } else {
                            Label("含图片附件", systemImage: "photo")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if !textContent.isEmpty {
                        Text(textContent)
                            .lineSpacing(2)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(.teal.opacity(0.16), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(.teal.opacity(0.22), lineWidth: 0.5)
                            )
                            .contextMenu {
                                Button { UIPasteboard.general.string = textContent } label: {
                                    Label("复制", systemImage: "doc.on.doc")
                                }
                            }
                    }
                }
            }
            .task(id: message.id) {
                await loadImagesIfNeeded()
            }
        } else if message.role == "tool_confirm" {
            let status = message.toolConfirmStatus ?? "pending"
            let (icon, label, tint): (String, String, Color) = {
                switch status {
                case "approved": return ("checkmark.shield.fill", "已批准", .green)
                case "denied": return ("xmark.shield.fill", "已拒绝", .orange)
                default: return ("hand.raised.fill", "等待确认", .orange)
                }
            }()
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption2)
                    .foregroundStyle(tint)
                Text("\(label)：\(message.name ?? "操作")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(tint.opacity(0.1), in: Capsule())
        } else if message.role == "tool" {
            HStack(spacing: 6) {
                Image(systemName: "wrench.and.screwdriver")
                    .font(.caption2)
                    .foregroundStyle(.teal)
                Text("工具：\(message.name ?? "调用结果")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.quaternary, in: Capsule())
        } else if message.isAssistant && (!textContent.isEmpty || !(message.reasoningContent ?? "").isEmpty) {
            VStack(alignment: .leading, spacing: 8) {
                if let reasoning = message.reasoningContent, !reasoning.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) { reasoningExpanded.toggle() }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "brain.head.profile")
                                    .font(.caption2)
                                    .foregroundStyle(.teal)
                                Text("思考过程（\(reasoning.count) 字）")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Image(systemName: reasoningExpanded ? "chevron.up" : "chevron.down")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if reasoningExpanded {
                            Divider().padding(.horizontal, 12)
                            Text(reasoning)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(12)
                        }
                    }
                    .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                if message.hasImages == true {
                    if let imgs = images, !imgs.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Array(imgs.enumerated()), id: \.offset) { _, img in
                                    Image(uiImage: img)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 120, height: 120)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                            }
                        }
                    } else {
                        Label("此回复包含图片（可在桌面端查看原图）", systemImage: "photo")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                if !textContent.isEmpty {
                    MarkdownMessageView(text: textContent)
                        .equatable()
                        .contextMenu {
                            Button { copyText(textContent) } label: {
                                Label("复制全文", systemImage: "doc.on.doc")
                            }
                        }
                    HStack(spacing: 4) {
                        Button { copyText(textContent) } label: {
                            HStack(spacing: 4) {
                                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: 13))
                                if copied {
                                    Text("已复制").font(.caption2.weight(.medium))
                                }
                            }
                            .foregroundStyle(copied ? .teal : .secondary)
                            .padding(.horizontal, 6)
                            .frame(minHeight: 28)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("复制全文")
                        Spacer()
                    }
                    .padding(.top, -2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .task(id: message.id) {
                await loadImagesIfNeeded()
            }
        }
    }

    private func loadImagesIfNeeded() async {
        guard message.hasImages == true else { return }
        if let hit = DesktopMessageImageCache.shared.images(for: cacheKey) {
            images = hit
            return
        }
        guard let urls = try? await link.messageImages(sessionID: sessionID, messageID: message.id),
              !urls.isEmpty else { return }
        let decoded: [UIImage] = await _Concurrency.Task.detached(priority: .utility) {
            urls.compactMap(Self.decodeDataURLImage)
        }.value
        guard !decoded.isEmpty else { return }
        DesktopMessageImageCache.shared.store(decoded, for: cacheKey)
        images = decoded
    }

    private nonisolated static func decodeDataURLImage(_ raw: String) -> UIImage? {
        guard let comma = raw.firstIndex(of: ",") else { return nil }
        let b64 = String(raw[raw.index(after: comma)...])
        guard let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) else { return nil }
        return UIImage(data: data)
    }

    private func copyText(_ text: String) {
        UIPasteboard.general.string = text
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        copied = true
        _Concurrency.Task {
            try? await _Concurrency.Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }
}

// MARK: - Conversation Outline Sheet (0.22.3 /outline)

private struct DesktopOutlineSheet: View {
    let points: [DesktopOutlinePoint]
    let loading: Bool
    let onRefresh: () -> Void
    let onSelect: (DesktopOutlinePoint) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if loading && points.isEmpty {
                    ProgressView("正在加载会话大纲…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if points.isEmpty {
                    ContentUnavailableView(
                        "暂无大纲记录",
                        systemImage: "list.bullet.indent",
                        description: Text("对话轮次会显示在这里，方便快速跳转；若桌面端版本低于 0.22.3 则暂不可用。")
                    )
                } else {
                    List {
                        ForEach(Array(points.enumerated()), id: \.element.id) { idx, point in
                            Button {
                                onSelect(point)
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                                        Text("#\(idx + 1)")
                                            .font(.caption2.weight(.bold).monospacedDigit())
                                            .foregroundStyle(.teal)
                                        Text(point.preview.isEmpty ? "（图片提问）" : point.preview)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(2)
                                    }
                                    HStack(spacing: 10) {
                                        if point.toolCalls > 0 {
                                            Label("\(point.toolCalls) 次工具", systemImage: "wrench")
                                        }
                                        if point.visualOutputs > 0 {
                                            Label("\(point.visualOutputs) 张视觉输出", systemImage: "photo")
                                        }
                                        if let elapsed = point.elapsed, elapsed > 0 {
                                            Label(String(format: "%.1fs", elapsed), systemImage: "clock")
                                        } else if point.iterations > 0 {
                                            Label("\(point.iterations) 步", systemImage: "arrow.triangle.2.circlepath")
                                        }
                                    }
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 3)
                            }
                        }
                    }
                }
            }
            .navigationTitle("会话时间线")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { onRefresh() } label: { Image(systemName: "arrow.clockwise") }
                        .disabled(loading)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
