import AgentCore
import ProviderKit
import SwiftUI

struct ProviderSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var selectedType = ""
    @State private var selectedVariant = ""
    @State private var displayName = ""
    @State private var apiKey = ""
    @State private var defaultModel = ""
    @State private var message: String?

    private var entries: [ProviderCatalog.Entry] { model.catalog.configurable }

    var body: some View {
        Form {
            Section("已配置") {
                let instances = model.providers.all
                if instances.isEmpty {
                    Text("还没有配置。").foregroundStyle(.secondary)
                }
                ForEach(instances) { instance in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(instance.displayName).font(.headline)
                        Text("\(instance.catalogType) · \(instance.defaultModel)").font(.caption).foregroundStyle(.secondary)
                        Text(model.providers.hasSecret(instance) ? "Key 已保存" : "未填写 Key").font(.caption2)
                            .foregroundStyle(model.providers.hasSecret(instance) ? .green : .orange)
                    }
                    .swipeActions {
                        Button("删除", role: .destructive) { model.providers.remove(id: instance.id) }
                    }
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
            Section("新增") {
                Picker("Provider", selection: $selectedType) {
                    Text("选择…").tag("")
                    ForEach(entries) { Text($0.displayName).tag($0.type) }
                }
                if let entry = model.catalog.entry(selectedType) {
                    if !entry.variants.isEmpty {
                        Picker("类型", selection: $selectedVariant) {
                            ForEach(entry.variants) { Text($0.displayName).tag($0.id) }
                        }
                    }
                    TextField("显示名称", text: $displayName)
                    SecureField("API Key", text: $apiKey)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().privacySensitive()
                    TextField("默认模型", text: $defaultModel)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Text("计费：\(entry.billing == .subscription ? "订阅额度" : "按量") · 端点：\(entry.baseUrl(for: selectedVariant.isEmpty ? nil : selectedVariant))")
                        .font(.caption2).foregroundStyle(.secondary)
                    Button("保存") { save(entry: entry) }
                        .disabled(apiKey.isEmpty || defaultModel.isEmpty)
                }
            }
            if let message {
                Section { Text(message).font(.footnote) }
            }
        }
        .navigationTitle("模型设置")
        .onAppear {
            if selectedType.isEmpty, let first = entries.first { selectedType = first.type }
        }
    }

    private func save(entry: ProviderCatalog.Entry) {
        let instance = ProviderInstance(
            displayName: displayName.isEmpty ? entry.displayName : displayName,
            catalogType: entry.type,
            variantID: selectedVariant.isEmpty ? nil : selectedVariant,
            defaultModel: defaultModel,
            enabled: true
        )
        do {
            _ = try model.providers.upsert(instance, apiKey: apiKey)
            apiKey = ""
            message = "已保存。Key 只存在本机 Keychain。"
        } catch {
            message = "保存失败：设备可能已锁定。"
        }
    }
}
