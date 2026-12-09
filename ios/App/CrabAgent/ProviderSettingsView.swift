import AgentCore
import ProviderKit
import SwiftUI

struct ProviderSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: ProviderInstance?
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
                    .swipeActions(edge: .trailing) {
                        Button("删除", role: .destructive) { model.providers.remove(id: instance.id) }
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
    @State private var defaultModel = ""
    @State private var reasoningEffort = ""
    @State private var contextLimitText = ""
    @State private var discoveredModels: [String] = []
    @State private var discovering = false
    @State private var probing = false
    @State private var statusMessage: String?
    @State private var statusIsError = false

    private var entries: [ProviderCatalog.Entry] { model.catalog.configurable }
    private var entry: ProviderCatalog.Entry? { model.catalog.entry(selectedType) }

    var body: some View {
        NavigationStack {
            Form {
                Section("供应商") {
                    if existing == nil {
                        Picker("类型", selection: $selectedType) {
                            Text("选择…").tag("")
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
                    TextField("显示名称", text: $displayName)
                }

                if let entry {
                    Section("连接与密钥") {
                        let requiresCustomURL = entry.type == "custom" || entry.iosStatus == .gatewayRequired
                        TextField(
                            requiresCustomURL ? "API 端点（如 https://…/v1）" : "自定义网关（可选，留空用官方地址）",
                            text: $customBaseURL
                        )
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .keyboardType(.URL)
                        if !requiresCustomURL && customBaseURL.isEmpty {
                            Text("默认端点：\(entry.baseUrl(for: selectedVariant.isEmpty ? nil : selectedVariant))")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        SecureField(existing == nil ? "API Key" : "API Key（留空保持不变）", text: $apiKey)
                            .textInputAutocapitalization(.never).autocorrectionDisabled().privacySensitive()
                    }

                    Section("模型与参数") {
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

                        let suggestions = mergedModelChoices(entry: entry)
                        if !suggestions.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(suggestions.prefix(20), id: \.self) { m in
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
                                }
                                .padding(.vertical, 2)
                            }
                        }

                        Picker("思考强度", selection: $reasoningEffort) {
                            Text("默认（不透传）").tag("")
                            Text("低 (low)").tag("low")
                            Text("中 (medium)").tag("medium")
                            Text("高 (high)").tag("high")
                            Text("关闭 (off)").tag("off")
                        }

                        TextField("上下文上限（可选，默认 600000）", text: $contextLimitText)
                            .keyboardType(.numberPad)
                    }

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
                        .disabled(probing || resolvedAPIKey.isEmpty || defaultModel.isEmpty || resolvedURL(for: entry) == nil)

                        if existing != nil {
                            Button("设为默认供应商") {
                                if let existing {
                                    _ = try? model.providers.setDefault(id: existing.id)
                                    statusIsError = false
                                    statusMessage = "已设为默认供应商。"
                                }
                            }
                        }
                    }

                    if let statusMessage {
                        Section {
                            Text(statusMessage)
                                .font(.footnote)
                                .foregroundStyle(statusIsError ? .orange : .teal)
                        }
                    }
                }
            }
            .navigationTitle(existing == nil ? "添加供应商" : "编辑供应商")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled(!canSave)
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
        let custom = customBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = custom.isEmpty ? entry.baseUrl(for: selectedVariant.isEmpty ? nil : selectedVariant) : custom
        return URL(string: raw)
    }

    private var canSave: Bool {
        guard let entry else { return false }
        let hasURL = resolvedURL(for: entry) != nil
        let hasKey = !resolvedAPIKey.isEmpty
        return hasURL && hasKey && !defaultModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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
        }
    }

    private func fetchModels(entry: ProviderCatalog.Entry) async {
        guard let url = resolvedURL(for: entry) else { return }
        discovering = true
        defer { discovering = false }
        do {
            let ids = try await ModelDiscoveryClient().fetchModels(
                baseURL: url, apiKey: resolvedAPIKey, isAnthropic: entry.isAnthropic,
                extraHeaders: HTTPTransport.extraHeaders(catalogType: entry.type, conversationID: "discover")
            )
            discoveredModels = ids
            if defaultModel.isEmpty, let first = ids.first { defaultModel = first }
            statusIsError = false
            statusMessage = ids.isEmpty ? "端点返回了空模型列表，可手动填写模型名。" : "已拉取 \(ids.count) 个模型，点下方标签可直接选用。"
        } catch let err as ProviderError {
            statusIsError = true
            statusMessage = "拉取失败：\(err.hint.isEmpty ? String(describing: err.category) : err.hint)"
        } catch {
            statusIsError = true
            statusMessage = "拉取失败：\(error.localizedDescription)"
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
        let instance = ProviderInstance(
            id: existing?.id ?? UUID().uuidString,
            displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? entry.displayName : displayName.trimmingCharacters(in: .whitespacesAndNewlines),
            catalogType: entry.type,
            variantID: selectedVariant.isEmpty ? nil : selectedVariant,
            customBaseURL: trimmedURL.isEmpty ? nil : trimmedURL,
            defaultModel: trimmedModel,
            enabled: true,
            revision: existing?.revision ?? 1,
            credentialRef: existing?.credentialRef,
            availableModels: discoveredModels,
            reasoningEffort: reasoningEffort.isEmpty ? nil : reasoningEffort,
            contextLimit: (parsedLimit ?? 0) >= 4096 ? parsedLimit : nil
        )
        do {
            let typedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            _ = try model.providers.upsert(instance, apiKey: typedKey.isEmpty ? nil : typedKey)
            dismiss()
        } catch {
            statusIsError = true
            statusMessage = "保存失败：设备可能已锁定。"
        }
    }
}
