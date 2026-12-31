import AgentCore
import SwiftUI
import UIKit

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
final class DesktopMessageImageCache {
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

struct DesktopMessageRow: View {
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
                    MarkdownMessageView(text: textContent, desktopLink: link)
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

struct DesktopOutlineSheet: View {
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
