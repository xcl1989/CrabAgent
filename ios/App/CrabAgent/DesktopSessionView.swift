import AgentCore
import SwiftUI
import UIKit

/// Full-screen pushed viewer & follow-up composer for an existing desktop
/// conversation. Supports switching desktop Agent (including ACP), model,
/// thinking level, and handling live approval requests inline.
struct DesktopSessionView: View {
    @Environment(AppModel.self) private var model
    let session: DesktopSessionSummary
    let desktopID: UUID?

    @State private var messages: [DesktopMessage] = []
    @State private var streamingText = ""
    @State private var streamingThinking = ""
    @State private var activeTools: [String] = []
    @State private var thinkingExpanded = false
    @State private var draft = ""
    @State private var loading = true
    @State private var sending = false
    @State private var error: String?
    @State private var isNearBottom = true
    @FocusState private var composerFocused: Bool

    // Agent / Model / Thinking selection
    @State private var selectedAgent: String
    @State private var selectedModel: String
    @State private var selectedProvider: String
    @State private var selectedThinkingLevel: String = ""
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

    private var isStreaming: Bool {
        !streamingThinking.isEmpty || !streamingText.isEmpty || !activeTools.isEmpty
    }

    private var canSend: Bool {
        if sending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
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

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        if loading {
                            ProgressView("正在加载桌面会话…")
                                .frame(maxWidth: .infinity)
                                .padding(.top, 40)
                        }
                        ForEach(messages) { msg in
                            DesktopMessageRow(message: msg).id(msg.id)
                        }
                        if isStreaming {
                            streamingRow
                                .id("streaming")
                        }
                        if let error {
                            Label(error, systemImage: "exclamationmark.triangle")
                                .font(.footnote)
                                .foregroundStyle(.orange)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 16)
                }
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
                    isNearBottom = near
                }
                .onChange(of: messages.count) { _, _ in
                    guard isNearBottom, let last = messages.last else { return }
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(last.id, anchor: .bottom) }
                }
                .onChange(of: streamingText) { _, _ in
                    guard isNearBottom else { return }
                    proxy.scrollTo("streaming", anchor: .bottom)
                }
                .overlay(alignment: .bottomTrailing) {
                    if !isNearBottom && (!messages.isEmpty || isStreaming) {
                        Button {
                            isNearBottom = true
                            withAnimation(.easeOut(duration: 0.25)) {
                                if isStreaming {
                                    proxy.scrollTo("streaming", anchor: .bottom)
                                } else if let last = messages.last {
                                    proxy.scrollTo(last.id, anchor: .bottom)
                                }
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

            if let firstApproval = pendingRequests.first {
                inlineApprovalBanner(firstApproval, total: pendingRequests.count)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            composerBar
        }
        .animation(.easeInOut(duration: 0.2), value: pendingRequests.count)
        .navigationTitle(session.title.isEmpty ? "桌面会话" : session.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    _Concurrency.Task {
                        await loadMessages()
                        await refreshPendingRequests()
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel("刷新消息")
                .disabled(loading)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { topControlStrip }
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
        .sheet(item: $activeApproval) { req in
            RequestDecisionSheet(request: req) { decision, answer in
                _Concurrency.Task { await decideInline(req, decision: decision, answer: answer) }
            }
        }
        .task {
            await loadInitialData()
        }
        .task { await subscribeSSE() }
    }

    // MARK: - Top Control Strip (Agent + Model + Thinking)

    private var topControlStrip: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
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

                    // Thinking level pill (shown for ACP or when explicitly set)
                    if isACPAgent, let levels = currentACPModels?.thinkingLevels, !levels.isEmpty {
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
                            ForEach(levels, id: \.self) { level in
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
                        Text("思考：\(Self.thinkingLabel(selectedThinkingLevel))")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.teal)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color.teal.opacity(0.12), in: Capsule())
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

    // MARK: - Inline Approval Banner

    private func inlineApprovalBanner(_ request: DesktopRequest, total: Int) -> some View {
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
                        if total > 1 {
                            Text("\(total) 项")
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
            .padding(.horizontal, 12)
            .padding(.top, 6)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Streaming & Composer

    private var streamingRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !activeTools.isEmpty || !streamingThinking.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Button {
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
                            if !streamingThinking.isEmpty {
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

                    if thinkingExpanded && !streamingThinking.isEmpty {
                        Divider().padding(.horizontal, 12)
                        Text(streamingThinking)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                    }
                }
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
                )
            }
            if !streamingText.isEmpty {
                MarkdownMessageView(text: streamingText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var streamingHeaderTitle: String {
        if let tool = activeTools.last {
            return "正在执行：\(tool)"
        }
        if !streamingThinking.isEmpty {
            return "正在思考（\(streamingThinking.count) 字）"
        }
        return "正在处理…"
    }

    private var composerBar: some View {
        HStack(alignment: .bottom, spacing: 4) {
            TextField("在桌面会话继续追问…", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...5)
                .focused($composerFocused)
                .padding(.leading, 14)
                .padding(.vertical, 9)

            Button {
                _Concurrency.Task { await sendFollowUp() }
            } label: {
                Group {
                    if sending {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(.white)
                    } else {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(canSend ? Color.white : Color.secondary.opacity(0.6))
                    }
                }
                .frame(width: 32, height: 32)
                .background(
                    (canSend || sending) ? Color.teal : Color.primary.opacity(0.08),
                    in: Circle()
                )
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .accessibilityLabel("发送")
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
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    // MARK: - Actions & Data Loading

    private func switchAgent(to agent: DesktopAgentCapability) {
        let wasACP = isACPAgent
        let willBeACP = agent.runtime == "acp"
        selectedAgent = agent.name
        if wasACP != willBeACP {
            // Clear runtime-specific model/provider when crossing LLM <-> ACP boundary.
            selectedModel = ""
            selectedProvider = ""
            selectedThinkingLevel = ""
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
        async let msgsTask: Void = loadMessages()
        async let reqsTask: Void = refreshPendingRequests()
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
        _ = await (msgsTask, reqsTask)
    }

    private func loadMessages() async {
        do {
            messages = try await link.messages(sessionID: session.sessionID)
            error = nil
        } catch let e as DesktopLinkError {
            error = e.message
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func refreshPendingRequests() async {
        if let reqs = try? await link.fetchPendingRequests(sessionID: session.sessionID) {
            pendingRequests = reqs
        }
    }

    private func decideInline(_ request: DesktopRequest, decision: DesktopLink.Decision, answer: String) async {
        do {
            try await link.decide(request, decision: decision, answer: answer)
            pendingRequests.removeAll { $0.requestKey == request.requestKey }
            await link.refresh()
        } catch let e as DesktopLinkError {
            error = e.message
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func subscribeSSE() async {
        guard let stream = link.eventStream(sessionID: session.sessionID) else { return }
        do {
            for try await event in stream {
                switch event {
                case .thinkingDelta(let s): streamingThinking += s
                case .textDelta(let s): streamingText += s
                case .toolCall(_, let name, _): activeTools.append(name)
                case .toolResult: if !activeTools.isEmpty { activeTools.removeLast() }
                case .confirmRequest, .inputRequest:
                    await refreshPendingRequests()
                case .requestResolved(let key, _):
                    pendingRequests.removeAll { $0.requestKey == key }
                case .turnDone, .messageCreated:
                    streamingText = ""
                    streamingThinking = ""
                    activeTools = []
                    await loadMessages()
                    await refreshPendingRequests()
                case .error(let msg): error = msg
                default: break
                }
            }
        } catch {
            // Stream closed on view dismiss or disconnect; non-fatal.
        }
    }

    private func sendFollowUp() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft = ""
        composerFocused = false
        isNearBottom = true
        sending = true
        defer { sending = false }
        do {
            try await link.sendPrompt(
                sessionID: session.sessionID,
                message: text,
                agentName: selectedAgent,
                model: selectedModel.isEmpty ? nil : selectedModel,
                provider: (!isACPAgent && !selectedProvider.isEmpty) ? selectedProvider : nil,
                reasoningEffort: selectedThinkingLevel.isEmpty ? nil : selectedThinkingLevel
            )
            await loadMessages()
        } catch let e as DesktopLinkError {
            error = e.message
            draft = text
        } catch {
            self.error = error.localizedDescription
            draft = text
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

    @Environment(\.dismiss) private var dismiss
    @State private var browsingProvider: String = ""
    @State private var providerModels: [String: [DesktopModelEntry]] = [:]
    @State private var loadingModels = false
    @State private var loadError: String?
    @State private var searchText = ""
    @State private var localACP: DesktopACPModels?

    private var activeACP: DesktopACPModels? { localACP ?? acpModels }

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
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .task {
                if isACP {
                    if activeACP == nil {
                        loadingModels = true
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
                } else {
                    let initial = !selectedProvider.isEmpty
                        ? selectedProvider
                        : (providers.first(where: \.isDefault)?.name ?? providers.first?.name ?? "")
                    browsingProvider = initial
                    if !initial.isEmpty {
                        await loadModels(for: initial)
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var acpContent: some View {
        List {
            Section {
                Button {
                    selectedModel = ""
                    dismiss()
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
                    Label(loadError, systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.orange)
                }
            } else if let acp = activeACP {
                if !acp.models.isEmpty {
                    Section("可用模型") {
                        ForEach(acp.models) { item in
                            Button {
                                selectedModel = item.id
                                dismiss()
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

            if !providers.isEmpty {
                Section("桌面供应商") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(providers) { provider in
                                let active = provider.name == browsingProvider
                                Button {
                                    browsingProvider = provider.name
                                    _Concurrency.Task { await loadModels(for: provider.name) }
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

            Section {
                if loadingModels {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("正在加载模型列表…").font(.subheadline).foregroundStyle(.secondary)
                    }
                } else if let loadError {
                    Label(loadError, systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.orange)
                } else if filteredProviderModels.isEmpty {
                    Text(providers.isEmpty ? "桌面端尚未配置供应商" : "暂无匹配模型")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    ForEach(filteredProviderModels) { entry in
                        Button {
                            selectedProvider = browsingProvider
                            selectedModel = entry.id
                            if let efforts = entry.reasoningEfforts, !efforts.contains(selectedThinkingLevel) {
                                selectedThinkingLevel = ""
                            }
                            dismiss()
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

    private func loadModels(for providerName: String) async {
        if providerModels[providerName] != nil {
            loadError = nil
            return
        }
        loadingModels = true
        loadError = nil
        defer { loadingModels = false }
        do {
            let list = try await link.listProviderModels(providerName: providerName)
            providerModels[providerName] = list
        } catch let e as DesktopLinkError {
            loadError = e.message
        } catch {
            loadError = error.localizedDescription
        }
    }
}

// MARK: - Message Row

private struct DesktopMessageRow: View {
    let message: DesktopMessage
    @State private var copied = false

    var body: some View {
        if message.role == "user" {
            HStack {
                Spacer(minLength: 48)
                Text(message.content)
                    .lineSpacing(2)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.teal.opacity(0.16), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(.teal.opacity(0.22), lineWidth: 0.5)
                    )
                    .contextMenu {
                        Button { UIPasteboard.general.string = message.content } label: {
                            Label("复制", systemImage: "doc.on.doc")
                        }
                    }
            }
        } else if message.isAssistant && !message.content.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                MarkdownMessageView(text: message.content)
                    .contextMenu {
                        Button { copyText(message.content) } label: {
                            Label("复制全文", systemImage: "doc.on.doc")
                        }
                    }
                HStack(spacing: 4) {
                    Button { copyText(message.content) } label: {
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
            .frame(maxWidth: .infinity, alignment: .leading)
        }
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
