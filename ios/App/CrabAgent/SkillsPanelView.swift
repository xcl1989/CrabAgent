import AgentCore
import SwiftUI
import UniformTypeIdentifiers

/// "我的 → 我的技能": browse, create, edit, import/export `SKILL.md` files,
/// and pull skills from a paired Mac.
struct SkillsPanelView: View {
    @Environment(AppModel.self) private var model
    @Environment(SkillScriptTrustStore.self) private var scriptTrust
    @State private var selectedSkill: Skill?
    @State private var creatingNew = false
    @State private var importingFile = false
    @State private var syncing = false
    @State private var notice: String?
    @State private var noticeIsError = false

    private static let importTypes: [UTType] = {
        var types: [UTType] = [.plainText, .text]
        if let md = UTType(filenameExtension: "md") { types.insert(md, at: 0) }
        return types
    }()

    var body: some View {
        List {
            if let notice {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: noticeIsError ? "exclamationmark.triangle" : "checkmark.circle")
                            .foregroundStyle(noticeIsError ? .orange : .teal)
                        Text(notice).font(.footnote)
                        Spacer()
                        Button { self.notice = nil } label: {
                            Image(systemName: "xmark").font(.caption2).foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !model.skills.isEmpty {
                Section {
                    Toggle(isOn: Binding(
                        get: { scriptTrust.autoRunAll },
                        set: { scriptTrust.setAutoRunAll($0) }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("自动运行全部技能脚本")
                            Text("开启后，所有已安装技能的脚本都会直接执行")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("skills-auto-run-all")
                } header: {
                    Text("脚本执行权限")
                } footer: {
                    Text("关闭时，未信任技能首次运行脚本会在对话内联卡片中询问，可点「始终允许」按技能记住。")
                }
            }

            if model.skills.isEmpty {
                Section {
                    ContentUnavailableView {
                        Label("还没有技能", systemImage: "wand.and.stars")
                    } description: {
                        Text("你可以新建技能、导入 SKILL.md，或在对话里让助手把一套流程存成技能。")
                    } actions: {
                        HStack(spacing: 12) {
                            Button("新建技能") { creatingNew = true }
                                .buttonStyle(.borderedProminent)
                            if model.desktops.hasDesktop {
                                Button(syncing ? "同步中…" : "从 Mac 同步") {
                                    _Concurrency.Task { await syncFromDesktop() }
                                }
                                .buttonStyle(.bordered)
                                .disabled(syncing)
                            }
                        }
                    }
                }
            } else {
                Section {
                    ForEach(model.skills) { skill in
                        Button { selectedSkill = skill } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 6) {
                                    Text(skill.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(skill.source == .desktop ? "来自 Mac" : "本机")
                                        .font(.caption2.weight(.medium))
                                        .padding(.horizontal, 6).padding(.vertical, 1)
                                        .background(
                                            (skill.source == .desktop ? Color.blue : Color.teal).opacity(0.14),
                                            in: Capsule()
                                        )
                                        .foregroundStyle(skill.source == .desktop ? .blue : .teal)
                                    let scriptCount = model.skillPackages.entryPoints(skill: skill.name).count
                                    if scriptCount > 0 {
                                        Text("\(scriptCount) 个脚本")
                                            .font(.caption2.weight(.medium))
                                            .padding(.horizontal, 6).padding(.vertical, 1)
                                            .background(Color.purple.opacity(0.14), in: Capsule())
                                            .foregroundStyle(.purple)
                                        if scriptTrust.isAutoApproved(skillName: skill.name) {
                                            Text("自动运行")
                                                .font(.caption2.weight(.medium))
                                                .padding(.horizontal, 6).padding(.vertical, 1)
                                                .background(Color.green.opacity(0.14), in: Capsule())
                                                .foregroundStyle(.green)
                                        }
                                    }
                                    Spacer()
                                    Text(skill.updatedAt, style: .relative)
                                        .font(.caption2).foregroundStyle(.tertiary)
                                }
                                Text(skill.description)
                                    .font(.caption).foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            .padding(.vertical, 3)
                        }
                        .swipeActions(edge: .trailing) {
                            Button("删除", role: .destructive) {
                                deleteSkill(skill)
                            }
                        }
                    }
                } footer: {
                    Text("对话时助手会自动匹配这里的技能，按需加载完整指令；也可以直接在对话里让助手帮你创建新技能。")
                }
            }
        }
        .navigationTitle("我的技能")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Button {
                        importingFile = true
                    } label: {
                        Label("导入 SKILL.md", systemImage: "square.and.arrow.down")
                    }
                    if model.desktops.hasDesktop {
                        Button {
                            _Concurrency.Task { await syncFromDesktop() }
                        } label: {
                            Label(syncing ? "正在从 Mac 同步…" : "从 Mac 同步技能", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .disabled(syncing)
                    }
                } label: {
                    if syncing {
                        ProgressView()
                    } else {
                        Image(systemName: "ellipsis.circle")
                    }
                }
                .accessibilityLabel("更多技能操作")

                Button { creatingNew = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("新建技能")
            }
        }
        .onAppear { model.reloadSkills() }
        .refreshable {
            if model.desktops.hasDesktop {
                await syncFromDesktop()
            } else {
                model.reloadSkills()
            }
        }
        .sheet(isPresented: $creatingNew) {
            SkillEditorSheet(skill: nil)
        }
        .sheet(item: $selectedSkill) { skill in
            SkillEditorSheet(skill: skill)
        }
        .fileImporter(isPresented: $importingFile, allowedContentTypes: Self.importTypes) { result in
            handleImport(result)
        }
    }

    private func deleteSkill(_ skill: Skill) {
        do {
            try model.deleteSkill(name: skill.name)
            scriptTrust.removeTrust(for: skill.name)
        } catch {
            noticeIsError = true
            notice = error.localizedDescription
        }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let err):
            noticeIsError = true
            notice = "读取文件失败：\(err.localizedDescription)"
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let text = try String(contentsOf: url, encoding: .utf8)
                let saved = try model.importSkill(markdown: text)
                noticeIsError = false
                notice = "已导入技能「\(saved.name)」。"
            } catch {
                noticeIsError = true
                notice = error.localizedDescription
            }
        }
    }

    private func syncFromDesktop() async {
        guard !syncing else { return }
        syncing = true
        defer { syncing = false }
        do {
            let report = try await model.syncSkillsFromDesktop()
            let scriptSuffix = report.runnableScriptCount > 0 ? "（含 \(report.runnableScriptCount) 个可运行脚本）" : ""
            if let bundleError = report.bundleError {
                noticeIsError = true
                notice = "已同步 \(report.synced) 个技能，但脚本包未同步：\(bundleError)"
            } else {
                noticeIsError = false
                if report.synced == 0 && report.skippedLocal == 0 {
                    notice = "Mac 端暂无可同步的技能。"
                } else if report.skippedLocal > 0 {
                    notice = "已同步 \(report.synced) 个技能\(scriptSuffix)，保留 \(report.skippedLocal) 个本机修改。"
                } else {
                    notice = "已从 Mac 同步 \(report.synced) 个技能\(scriptSuffix)。"
                }
            }
        } catch let err as DesktopLinkError {
            noticeIsError = true
            notice = err.message
        } catch {
            noticeIsError = true
            let addr = (model.desktops.activeLink ?? model.desktop).config?.serverURL.absoluteString ?? ""
            let suffix = addr.isEmpty ? "" : "（\(addr)）"
            notice = "同步失败\(suffix)：\(error.localizedDescription)"
        }
    }
}

struct SkillEditorSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(SkillScriptTrustStore.self) private var scriptTrust
    @Environment(\.dismiss) private var dismiss
    let skill: Skill?

    @State private var name: String
    @State private var descriptionText: String
    @State private var content: String
    @State private var previewMode: Bool
    @State private var errorMessage: String?

    init(skill: Skill?) {
        self.skill = skill
        _name = State(initialValue: skill?.name ?? "")
        _descriptionText = State(initialValue: skill?.description ?? "")
        _content = State(initialValue: skill?.content ?? "")
        _previewMode = State(initialValue: skill != nil)
    }

    private var normalizedName: String? {
        SkillStore.normalizeName(name)
    }

    private var canSave: Bool {
        normalizedName != nil
            && !descriptionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Group {
                if previewMode, let skill {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 8) {
                                Text(skill.name).font(.title3.bold())
                                Text(skill.source == .desktop ? "来自 Mac" : "本机")
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 8).padding(.vertical, 2)
                                    .background(
                                        (skill.source == .desktop ? Color.blue : Color.teal).opacity(0.14),
                                        in: Capsule()
                                    )
                                    .foregroundStyle(skill.source == .desktop ? .blue : .teal)
                            }
                            Text(descriptionText)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            let scriptCount = model.skillPackages.entryPoints(skill: skill.name).count
                            if scriptCount > 0 {
                                VStack(alignment: .leading, spacing: 6) {
                                    Toggle(isOn: Binding(
                                        get: { scriptTrust.autoRunAll || scriptTrust.isTrusted(skillName: skill.name) },
                                        set: { scriptTrust.setTrusted($0, for: skill.name) }
                                    )) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("始终自动运行此技能脚本")
                                                .font(.subheadline.weight(.medium))
                                            Text(scriptTrust.autoRunAll
                                                ? "已通过「全部技能自动运行」总开关放行"
                                                : "开启后，该技能的 \(scriptCount) 个脚本运行前不再询问")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .disabled(scriptTrust.autoRunAll)
                                    .tint(.teal)
                                }
                                .padding(12)
                                .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            Divider()
                            MarkdownMessageView(text: content)
                        }
                        .padding()
                    }
                } else {
                    Form {
                        Section {
                            if skill == nil {
                                TextField("名称（如 weekly-report）", text: $name)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                if let normalized = normalizedName, normalized != name.trimmingCharacters(in: .whitespacesAndNewlines) {
                                    Text("将保存为：\(normalized)")
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                            } else {
                                LabeledContent("名称", value: name)
                            }
                            TextField("简介（用于让助手判断何时启用）", text: $descriptionText, axis: .vertical)
                                .lineLimit(2...4)
                        } header: {
                            Text("基本信息")
                        } footer: {
                            if skill?.source == .desktop {
                                Text("编辑保存后会转为本机版本，后续从 Mac 同步时不会覆盖你的修改。")
                            }
                        }

                        Section("技能指令（Markdown）") {
                            TextEditor(text: $content)
                                .font(.body)
                                .frame(minHeight: 240)
                        }

                        if let errorMessage {
                            Section {
                                Text(errorMessage).font(.footnote).foregroundStyle(.red)
                            }
                        }
                    }
                }
            }
            .navigationTitle(skill == nil ? "新建技能" : (previewMode ? "技能详情" : "编辑技能"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if let skill, previewMode {
                        let exportURL = model.skillStore.fileURL(for: skill.name)
                        if FileManager.default.fileExists(atPath: exportURL.path) {
                            ShareLink(item: exportURL) {
                                Image(systemName: "square.and.arrow.up")
                            }
                        }
                        Button("编辑") { previewMode = false }
                    } else {
                        Button("保存") { save() }
                            .disabled(!canSave)
                    }
                }
            }
        }
    }

    private func save() {
        do {
            _ = try model.saveSkill(
                name: name,
                description: descriptionText,
                content: content,
                source: .local
            )
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
