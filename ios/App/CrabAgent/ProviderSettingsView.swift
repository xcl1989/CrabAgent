import AgentCore
import ProviderKit
import SwiftUI

struct ProviderSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: ProviderInstance?
    @State private var deleting: ProviderInstance?
    @State private var addingNew = false

    var body: some View {
        Form {
            Section("已配置") {
                let instances = model.allProviders
                if instances.isEmpty {
                    Text("还没有配置模型供应商。").foregroundStyle(.secondary)
                }
                ForEach(instances) { instance in
                    let isDefault = model.defaultProvider?.id == instance.id
                    Button { editing = instance } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(instance.displayName).font(.headline).foregroundStyle(.primary)
                                    if isDefault {
                                        Text("默认")
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 6).padding(.vertical, 2)
                                            .background(.teal.opacity(0.15), in: Capsule())
                                            .foregroundStyle(.teal)
                                    }
                                }
                                Text("\(instance.catalogType) · \(instance.defaultModel)").font(.caption).foregroundStyle(.secondary)
                                Text(model.providers.hasSecret(instance) ? "Key 已保存" : "未填写 Key").font(.caption2)
                                    .foregroundStyle(model.providers.hasSecret(instance) ? .green : .orange)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("删除", role: .destructive) { deleting = instance }
                    }
                    .swipeActions(edge: .leading) {
                        if !isDefault {
                            Button("设为默认") { _ = try? model.providers.setDefault(id: instance.id) }.tint(.teal)
                        }
                    }
                }
                Button { addingNew = true } label: {
                    Label("添加模型供应商", systemImage: "plus.circle.fill")
                }
            }
            if model.providers.keychainFallbackActive {
                Section {
                    Label("Keychain 不可用（未签名的模拟器构建）。Key 只保存在本次进程内，退出即丢失。", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.orange)
                }
            }
            Section {
                Text("对话、记忆和任务只保存在这台手机。模型请求只发往你在这里配置的 Provider，不会经过别的服务器。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("模型设置")
        .sheet(isPresented: $addingNew) {
            ProviderEditorSheet(existing: nil)
        }
        .sheet(item: $editing) { instance in
            ProviderEditorSheet(existing: instance)
        }
        .confirmationDialog(
            "删除供应商「\(deleting?.displayName ?? "")」？",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible
        ) {
            Button("删除供应商与密钥", role: .destructive) {
                if let target = deleting { model.providers.remove(id: target.id) }
                deleting = nil
            }
            Button("取消", role: .cancel) { deleting = nil }
        } message: {
            Text("会从本机 Keychain 移除对应的 API Key，之后需重新填写。")
        }
    }
}

private struct ProviderEditorSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let existing: ProviderInstance?

    @State private var selectedType = ""
    @State private var selectedVariant = ""
    @State private var displayName = ""
    @State private var customBaseURL = ""
    @State private var apiKey = ""
    @State private var showAPIKey = false
    @State private var defaultModel = ""
    @State private var reasoningEffort = ""
    @State private var contextLimitText = ""
    @State private var discoveredModels: [String] = []
    @State private var discovering = false
    @State private var probing = false
    @State private var showingAllModels = false
    @State private var fetchStatus: String?
    @State private var fetchIsError = false
    @State private var statusMessage: String?
    @State private var statusIsError = false

    private var entries: [ProviderCatalog.Entry] { model.catalog.configurable }
    private var entry: ProviderCatalog.Entry? { model.catalog.entry(selectedType) }
    private var isAlreadyDefault: Bool {
        guard let existing else { return false }
        return model.defaultProvider?.id == existing.id
    }
    private var hasStoredKey: Bool {
        guard let existing else { return false }
        return model.providers.hasSecret(existing)
    }
    private var contextLimitWarning: String? {
        let raw = contextLimitText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        guard let value = Int(raw), value >= 4096 else {
            return "上下文上限须为 ≥ 4096 的整数（单位：tokens），留空使用默认值。"
        }
        return nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("供应商") {
                    if existing == nil {
                        Picker("类型", selection: $selectedType) {
                            ForEach(entries) { Text($0.displayName).tag($0.type) }
                        }
                    } else {
                        LabeledContent("类型", value: entry?.displayName ?? selectedType)
                    }
                    if let entry, !entry.variants.isEmpty {
                        Picker("端点版本", selection: $selectedVariant) {
                            ForEach(entry.variants) { Text($0.displayName).tag($0.id) }
                        }
                    }
                    TextField(entry?.displayName ?? "显示名称", text: $displayName)
                }

                if let entry {
                    let requiresCustomURL = entry.type == "custom" || entry.iosStatus == .gatewayRequired
                    Section {
                        TextField(
                            requiresCustomURL ? "API 端点（必填，如 https://…/v1）" : "自定义网关（可选，留空用官方地址）",
                            text: $customBaseURL
                        )
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .keyboardType(.URL)
                        if !requiresCustomURL && customBaseURL.isEmpty {
                            Text("默认端点：\(entry.baseUrl(for: selectedVariant.isEmpty ? nil : selectedVariant))")
                                .font(.caption2).foregroundStyle(.secondary)
                        } else if let urlHint = urlValidationHint(for: entry) {
                            Text(urlHint)
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                        HStack(spacing: 8) {
                            Group {
                                if showAPIKey {
                                    TextField(hasStoredKey ? "API Key（留空保持不变）" : "API Key（必填）", text: $apiKey)
                                } else {
                                    SecureField(hasStoredKey ? "API Key（留空保持不变）" : "API Key（必填）", text: $apiKey)
                                }
                            }
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .privacySensitive()

                            Button {
                                showAPIKey.toggle()
                            } label: {
                                Image(systemName: showAPIKey ? "eye.slash" : "eye")
                                    .foregroundStyle(.secondary)
                                    .frame(width: 28, height: 28)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(showAPIKey ? "隐藏 API Key" : "显示 API Key")
                        }
                    } header: { Text("连接与密钥") }

                    Section {
                        TextField("默认模型 ID", text: $defaultModel)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()

                        Button {
                            _Concurrency.Task { await fetchModels(entry: entry) }
                        } label: {
                            HStack {
                                Label(discovering ? "正在拉取模型列表…" : "从端点拉取可用模型", systemImage: "arrow.triangle.2.circlepath")
                                Spacer()
                                if discovering { ProgressView() }
                            }
                        }
                        .disabled(discovering || resolvedAPIKey.isEmpty || resolvedURL(for: entry) == nil)

                        if resolvedAPIKey.isEmpty || resolvedURL(for: entry) == nil {
                            Text("先填写有效端点与 API Key，再拉取可用模型。")
                                .font(.caption2).foregroundStyle(.secondary)
                        }

                        if let fetchStatus {
                            Text(fetchStatus)
                                .font(.caption)
                                .foregroundStyle(fetchIsError ? .orange : .teal)
                        }

                        let suggestions = mergedModelChoices(entry: entry)
                        if !suggestions.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(suggestions.prefix(12), id: \.self) { m in
                                        Button {
                                            defaultModel = m
                                        } label: {
                                            Text(m)
                                                .font(.caption)
                                                .padding(.horizontal, 10).padding(.vertical, 5)
                                                .background(defaultModel == m ? Color.teal.opacity(0.2) : Color.secondary.opacity(0.14), in: Capsule())
                                                .foregroundStyle(defaultModel == m ? .teal : .primary)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    if suggestions.count > 12 {
                                        Button {
                                            showingAllModels = true
                                        } label: {
                                            Text("全部 \(suggestions.count) 个…")
                                                .font(.caption.weight(.semibold))
                                                .padding(.horizontal, 10).padding(.vertical, 5)
                                                .background(Color.teal.opacity(0.12), in: Capsule())
                                                .foregroundStyle(.teal)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }

                        if entry.supportsReasoningEffort || entry.type == "zhipu" {
                            Picker("思考强度", selection: $reasoningEffort) {
                                Text("默认").tag("")
                                if entry.type != "zhipu" {
                                    Text("低 (low)").tag("low")
                                    Text("中 (medium)").tag("medium")
                                }
                                Text("高 (high)").tag("high")
                                Text("关闭 (off)").tag("off")
                            }
                        }

                        TextField("上下文上限（可选，单位 tokens，默认 600000）", text: $contextLimitText)
                            .keyboardType(.numberPad)
                        if let contextLimitWarning {
                            Text(contextLimitWarning)
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                    } header: { Text("模型与参数") }

                    Section {
                        Button {
                            _Concurrency.Task { await probeConnection(entry: entry) }
                        } label: {
                            HStack {
                                Label(probing ? "正在测试连接…" : "测试连接", systemImage: "bolt.horizontal")
                                Spacer()
                                if probing { ProgressView() }
                            }
                        }
                        .disabled(probing || resolvedAPIKey.isEmpty || defaultModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || resolvedURL(for: entry) == nil)

                        if existing != nil && !isAlreadyDefault {
                            Button("设为默认供应商") {
                                if let existing {
                                    _ = try? model.providers.setDefault(id: existing.id)
                                    statusIsError = false
                                    statusMessage = "已设为默认供应商。"
                                }
                            }
                        }

                        if let statusMessage {
                            Text(statusMessage)
                                .font(.footnote)
                                .foregroundStyle(statusIsError ? .orange : .teal)
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(existing == nil ? "添加供应商" : "编辑供应商")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled(!canSave)
                }
            }
            .sheet(isPresented: $showingAllModels) {
                if let entry {
                    ModelSearchSheet(
                        models: mergedModelChoices(entry: entry),
                        selected: $defaultModel
                    )
                }
            }
            .onAppear { populate() }
            .onChange(of: selectedType) { _, newType in
                guard existing == nil else { return }
                let nextEntry = model.catalog.entry(newType)
                selectedVariant = nextEntry?.variants.first?.id ?? ""
                defaultModel = nextEntry?.presetModels.first ?? ""
                discoveredModels = []
                customBaseURL = ""
                reasoningEffort = ""
                fetchStatus = nil
                statusMessage = nil
                statusIsError = false
            }
        }
    }

    private var resolvedAPIKey: String {
        let typed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty { return typed }
        if let existing { return model.providers.secret(for: existing) ?? "" }
        return ""
    }

    private func resolvedURL(for entry: ProviderCatalog.Entry) -> URL? {
        let requiresCustomURL = entry.type == "custom" || entry.iosStatus == .gatewayRequired
        let custom = customBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if requiresCustomURL && custom.isEmpty { return nil }
        let raw = custom.isEmpty ? entry.baseUrl(for: selectedVariant.isEmpty ? nil : selectedVariant) : custom
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty else {
            return nil
        }
        return url
    }

    private func urlValidationHint(for entry: ProviderCatalog.Entry) -> String? {
        let requiresCustomURL = entry.type == "custom" || entry.iosStatus == .gatewayRequired
        let custom = customBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if custom.isEmpty {
            return requiresCustomURL ? "该供应商在 iOS 上需填写自建或兼容网关地址（以 https:// 开头）。" : nil
        }
        return resolvedURL(for: entry) == nil ? "请输入以 http:// 或 https:// 开头的完整地址。" : nil
    }

    private var canSave: Bool {
        guard let entry else { return false }
        let hasURL = resolvedURL(for: entry) != nil
        let hasKey = !resolvedAPIKey.isEmpty
        return hasURL && hasKey && contextLimitWarning == nil && !defaultModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func mergedModelChoices(entry: ProviderCatalog.Entry) -> [String] {
        var out: [String] = []
        for m in discoveredModels + entry.presetModels where !out.contains(m) { out.append(m) }
        return out
    }

    private func populate() {
        if let existing {
            selectedType = existing.catalogType
            selectedVariant = existing.variantID ?? ""
            displayName = existing.displayName
            customBaseURL = existing.customBaseURL ?? ""
            defaultModel = existing.defaultModel
            reasoningEffort = existing.reasoningEffort ?? ""
            contextLimitText = existing.contextLimit.map(String.init) ?? ""
            discoveredModels = existing.availableModels
        } else if selectedType.isEmpty, let first = entries.first {
            selectedType = first.type
            selectedVariant = first.variants.first?.id ?? ""
            defaultModel = first.presetModels.first ?? ""
        }
    }

    private func fetchModels(entry: ProviderCatalog.Entry) async {
        guard let url = resolvedURL(for: entry) else { return }
        discovering = true
        fetchStatus = nil
        defer { discovering = false }
        do {
            let ids = try await ModelDiscoveryClient().fetchModels(
                baseURL: url, apiKey: resolvedAPIKey, isAnthropic: entry.isAnthropic,
                extraHeaders: HTTPTransport.extraHeaders(catalogType: entry.type, conversationID: "discover")
            )
            discoveredModels = ids
            if defaultModel.isEmpty, let first = ids.first { defaultModel = first }
            fetchIsError = false
            fetchStatus = ids.isEmpty ? "端点返回了空模型列表，可手动填写模型名。" : "已拉取 \(ids.count) 个模型，点下方标签可直接选用。"
        } catch let err as ProviderError {
            fetchIsError = true
            fetchStatus = "拉取失败：\(err.hint.isEmpty ? String(describing: err.category) : err.hint)"
        } catch {
            fetchIsError = true
            fetchStatus = "拉取失败：\(error.localizedDescription)"
        }
    }

    private func probeConnection(entry: ProviderCatalog.Entry) async {
        guard let url = resolvedURL(for: entry) else { return }
        probing = true
        defer { probing = false }
        let result = await ModelDiscoveryClient().probe(
            baseURL: url, apiKey: resolvedAPIKey, model: defaultModel.trimmingCharacters(in: .whitespacesAndNewlines),
            isAnthropic: entry.isAnthropic,
            extraHeaders: HTTPTransport.extraHeaders(catalogType: entry.type, conversationID: "probe")
        )
        switch result {
        case .ok(let ms):
            statusIsError = false
            statusMessage = "连接正常（响应耗时 \(ms) ms）。"
        case .failed(let err):
            statusIsError = true
            statusMessage = "连接失败：\(err.hint.isEmpty ? String(describing: err.category) : err.hint)"
        }
    }

    private func save() {
        guard let entry else { return }
        let trimmedModel = defaultModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedURL = customBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsedLimit = Int(contextLimitText.trimmingCharacters(in: .whitespacesAndNewlines))
        let latestRevision = existing.flatMap { e in model.allProviders.first(where: { $0.id == e.id })?.revision ?? e.revision } ?? 1
        let instance = ProviderInstance(
            id: existing?.id ?? UUID().uuidString,
            displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? entry.displayName : displayName.trimmingCharacters(in: .whitespacesAndNewlines),
            catalogType: entry.type,
            variantID: selectedVariant.isEmpty ? nil : selectedVariant,
            customBaseURL: trimmedURL.isEmpty ? nil : trimmedURL,
            defaultModel: trimmedModel,
            enabled: true,
            revision: latestRevision,
            credentialRef: existing?.credentialRef,
            availableModels: discoveredModels,
            reasoningEffort: (entry.supportsReasoningEffort || entry.type == "zhipu") && !reasoningEffort.isEmpty ? reasoningEffort : nil,
            contextLimit: (parsedLimit ?? 0) >= 4096 ? parsedLimit : nil
        )
        do {
            let typedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            _ = try model.providers.upsert(instance, apiKey: typedKey.isEmpty ? nil : typedKey)
            dismiss()
        } catch {
            statusIsError = true
            statusMessage = "保存失败：\(error.localizedDescription)"
        }
    }
}

private struct ModelSearchSheet: View {
    @Environment(\.dismiss) private var dismiss
    let models: [String]
    @Binding var selected: String
    @State private var query = ""

    private var filtered: [String] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return models }
        return models.filter { $0.lowercased().contains(q) }
    }

    var body: some View {
        NavigationStack {
            List(filtered, id: \.self) { m in
                Button {
                    selected = m
                    dismiss()
                } label: {
                    HStack {
                        Text(m).foregroundStyle(.primary)
                        Spacer()
                        if selected == m {
                            Image(systemName: "checkmark").foregroundStyle(.teal)
                        }
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索模型 ID")
            .navigationTitle("选择模型（\(models.count)）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
        }
    }
}
