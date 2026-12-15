import AgentCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// "我的 → 我的技能": full skill workbench — search/filter, enable/disable,
/// quick launch in chat, inspect/test-run scripts, selective Mac sync,
/// duplicate/templates, and script trust management.
struct SkillsPanelView: View {
    @Environment(AppModel.self) private var model
    @Environment(SkillScriptTrustStore.self) private var scriptTrust
    var initialSearch: String = ""
    var onUseSkill: ((Skill) -> Void)? = nil

    @State private var selectedSkill: Skill?
    @State private var duplicatingSkill: Skill?
    @State private var deletingSkill: Skill?
    @State private var creatingNew = false
    @State private var importingFile = false
    @State private var showingSelectiveSync = false
    @State private var confirmingAutoRunAll = false
    @State private var syncing = false
    @State private var notice: String?
    @State private var noticeIsError = false
    @State private var searchText: String
    @State private var filter: SkillFilter = .all
    @State private var showTrustedList = false

    init(initialSearch: String = "", onUseSkill: ((Skill) -> Void)? = nil) {
        self.initialSearch = initialSearch
        self.onUseSkill = onUseSkill
        _searchText = State(initialValue: initialSearch)
    }

    private var hasAnyScripts: Bool {
        model.skills.contains { !model.skillPackages.entryPoints(skill: $0.name).isEmpty }
    }

    private enum SkillFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case enabled = "启用中"
        case withScripts = "含脚本"
        case desktop = "来自 Mac"
        case local = "本机"
        case disabled = "已停用"

        var id: String { rawValue }
    }

    private static let importTypes: [UTType] = {
        var types: [UTType] = [.plainText, .text]
        if let md = UTType(filenameExtension: "md") { types.insert(md, at: 0) }
        return types
    }()

    private var availableFilters: [SkillFilter] {
        var items: [SkillFilter] = [.all, .enabled]
        if model.skills.contains(where: { !model.skillPackages.entryPoints(skill: $0.name).isEmpty }) {
            items.append(.withScripts)
        }
        if model.skills.contains(where: { $0.source == .desktop }) {
            items.append(.desktop)
        }
        if model.skills.contains(where: { $0.source == .local }) {
            items.append(.local)
        }
        if !model.disabledSkills.isEmpty {
            items.append(.disabled)
        }
        return items
    }

    private var filteredSkills: [Skill] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return model.skills.filter { skill in
            let enabled = model.isSkillEnabled(skill.name)
            switch filter {
            case .all: break
            case .enabled: if !enabled { return false }
            case .disabled: if enabled { return false }
            case .desktop: if skill.source != .desktop { return false }
            case .local: if skill.source != .local { return false }
            case .withScripts:
                if model.skillPackages.entryPoints(skill: skill.name).isEmpty { return false }
            }
            if !q.isEmpty {
                let matched = skill.name.lowercased().contains(q)
                    || skill.description.lowercased().contains(q)
                    || skill.content.lowercased().contains(q)
                if !matched { return false }
            }
            return true
        }
    }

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

            if !model.skills.isEmpty && (hasAnyScripts || scriptTrust.autoRunAll || !scriptTrust.trustedSkills.isEmpty) {
                scriptPermissionSection
            }

            if model.skills.isEmpty {
                Section {
                    ContentUnavailableView {
                        Label("还没有技能", systemImage: "wand.and.stars")
                    } description: {
                        Text("你可以新建技能、导入 SKILL.md，或在对话里让助手把一套流程存成技能。")
                    } actions: {
                        VStack(spacing: 10) {
                            HStack(spacing: 12) {
                                Button("新建技能") { creatingNew = true }
                                    .buttonStyle(.borderedProminent)
                                Button("导入 SKILL.md") { importingFile = true }
                                    .buttonStyle(.bordered)
                            }
                            if model.desktops.hasDesktop {
                                Button(syncing ? "同步中…" : "从 Mac 选择同步") {
                                    showingSelectiveSync = true
                                }
                                .buttonStyle(.bordered)
                                .disabled(syncing)
                            }
                        }
                    }
                }
            } else {
                Section {
                    if availableFilters.count > 2 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(availableFilters) { item in
                                    let active = filter == item
                                    Button {
                                        withAnimation(.easeInOut(duration: 0.15)) { filter = item }
                                    } label: {
                                        Text(filterLabel(item))
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(active ? .white : .secondary)
                                            .padding(.horizontal, 11)
                                            .padding(.vertical, 6)
                                            .background(
                                                active ? Color.teal : Color(uiColor: .tertiarySystemFill),
                                                in: Capsule()
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    }

                    if filteredSkills.isEmpty {
                        VStack(spacing: 8) {
                            Text("没有符合条件的技能")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            if filter != .all || !searchText.isEmpty {
                                Button("重置筛选") {
                                    filter = .all
                                    searchText = ""
                                }
                                .font(.caption.weight(.semibold))
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 18)
                    } else {
                        ForEach(filteredSkills) { skill in
                            skillRow(skill)
                        }
                    }
                } header: {
                    let enabledCount = model.enabledSkills.count
                    let total = model.skills.count
                    Text(enabledCount == total ? "已安装技能（\(total)）" : "已安装技能（\(enabledCount) 启用 / 共 \(total)）")
                } footer: {
                    Text("右滑可快速停用或直接在对话中使用；左滑可删除技能。停用的技能及其脚本不会暴露给助手，且重新同步 Mac 技能时保留停用状态。")
                }
            }
        }
        .navigationTitle("我的技能")
        .searchable(text: $searchText, prompt: "搜索技能名称、简介或指令")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    if model.desktops.hasDesktop {
                        Button {
                            showingSelectiveSync = true
                        } label: {
                            Label("从 Mac 选择同步…", systemImage: "checklist")
                        }
                        .disabled(syncing)

                        Button {
                            _Concurrency.Task { await syncFromDesktop() }
                        } label: {
                            Label(syncing ? "正在从 Mac 同步…" : "一键同步全部 Mac 技能", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .disabled(syncing)

                        Divider()
                    }
                    Button {
                        importingFile = true
                    } label: {
                        Label("导入 SKILL.md", systemImage: "square.and.arrow.down")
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
        .onAppear {
            model.reloadSkills()
            if !availableFilters.contains(filter) { filter = .all }
        }
        .onChange(of: model.skillsRevision) { _, _ in
            if !availableFilters.contains(filter) { filter = .all }
        }
        .refreshable {
            model.reloadSkills()
        }
        .confirmationDialog(
            "删除技能「\(deletingSkill?.name ?? "")」？",
            isPresented: Binding(get: { deletingSkill != nil }, set: { if !$0 { deletingSkill = nil } }),
            titleVisibility: .visible
        ) {
            Button("删除技能", role: .destructive) {
                if let skill = deletingSkill { deleteSkill(skill) }
                deletingSkill = nil
            }
            Button("取消", role: .cancel) { deletingSkill = nil }
        } message: {
            Text("会同时移除本机缓存的脚本包，此操作不可撤销。")
        }
        .confirmationDialog(
            "开启自动运行全部技能脚本？",
            isPresented: $confirmingAutoRunAll,
            titleVisibility: .visible
        ) {
            Button("确认开启", role: .destructive) {
                scriptTrust.setAutoRunAll(true)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("开启后，所有已启用技能包含的 Python 脚本将不再逐次弹窗询问。你也可以保持关闭，仅按技能单独信任。")
        }
        .sheet(isPresented: $creatingNew) {
            SkillEditorSheet(skill: nil, onUseSkill: onUseSkill) { msg, isErr in
                notice = msg
                noticeIsError = isErr
            }
        }
        .sheet(item: $selectedSkill) { skill in
            SkillEditorSheet(skill: skill, onUseSkill: onUseSkill) { msg, isErr in
                notice = msg
                noticeIsError = isErr
            }
        }
        .sheet(item: $duplicatingSkill) { source in
            SkillEditorSheet(skill: nil, duplicateFrom: source, onUseSkill: onUseSkill) { msg, isErr in
                notice = msg
                noticeIsError = isErr
            }
        }
        .sheet(isPresented: $showingSelectiveSync) {
            DesktopSkillSyncSheet { msg, isErr in
                notice = msg
                noticeIsError = isErr
            }
        }
        .fileImporter(isPresented: $importingFile, allowedContentTypes: Self.importTypes) { result in
            handleImport(result)
        }
    }

    // MARK: - Sections & Rows

    private var scriptPermissionSection: some View {
        Section {
            Toggle(isOn: Binding(
                get: { scriptTrust.autoRunAll },
                set: { newValue in
                    if newValue {
                        confirmingAutoRunAll = true
                    } else {
                        scriptTrust.setAutoRunAll(false)
                    }
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("自动运行全部技能脚本")
                    Text("开启后，所有已启用技能的脚本都会直接执行")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("skills-auto-run-all")

            if !scriptTrust.autoRunAll && !scriptTrust.trustedSkills.isEmpty {
                DisclosureGroup(isExpanded: $showTrustedList) {
                    ForEach(scriptTrust.sortedTrustedSkills, id: \.self) { trustedName in
                        HStack {
                            Label(trustedName, systemImage: "checkmark.shield.fill")
                                .font(.footnote)
                                .foregroundStyle(.primary)
                            Spacer()
                            Button("取消信任") {
                                scriptTrust.removeTrust(for: trustedName)
                            }
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .buttonStyle(.plain)
                        }
                    }
                    Button(role: .destructive) {
                        scriptTrust.clearAllTrusted()
                        showTrustedList = false
                        noticeIsError = false
                        notice = "已重置所有单独信任的技能脚本权限。"
                    } label: {
                        Label("重置全部单独信任", systemImage: "arrow.counterclockwise")
                            .font(.footnote)
                    }
                } label: {
                    HStack {
                        Text("已单独信任的技能")
                            .font(.subheadline)
                        Spacer()
                        Text("\(scriptTrust.trustedSkills.count) 个")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("脚本执行权限")
        } footer: {
            Text("关闭时，未信任技能首次运行脚本会在对话内联卡片中询问，可点「始终允许」按技能记住。")
        }
    }

    private func skillRow(_ skill: Skill) -> some View {
        let enabled = model.isSkillEnabled(skill.name)
        let scriptCount = model.skillPackages.entryPoints(skill: skill.name).count
        return Button { selectedSkill = skill } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(skill.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(enabled ? .primary : .secondary)
                        .lineLimit(1)

                    if !enabled {
                        badge("已停用", color: .secondary)
                    }
                    badge(
                        skill.source == .desktop ? "来自 Mac" : "本机",
                        color: skill.source == .desktop ? .blue : .teal
                    )
                    if scriptCount > 0 {
                        badge("\(scriptCount) 脚本", color: .purple)
                        if enabled && scriptTrust.isAutoApproved(skillName: skill.name) {
                            badge("自动运行", color: .green)
                        }
                    }
                    Spacer(minLength: 4)
                    Text(skill.updatedAt, style: .relative)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Text(skill.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .padding(.vertical, 3)
            .opacity(enabled ? 1 : 0.65)
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                toggleEnabled(skill)
            } label: {
                Label(enabled ? "停用" : "启用", systemImage: enabled ? "pause.circle" : "play.circle")
            }
            .tint(enabled ? .orange : .teal)

            if enabled, let onUseSkill {
                Button {
                    onUseSkill(skill)
                } label: {
                    Label("使用", systemImage: "paperplane.fill")
                }
                .tint(.teal)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("删除", role: .destructive) {
                deletingSkill = skill
            }
        }
        .contextMenu {
            if enabled, let onUseSkill {
                Button { onUseSkill(skill) } label: {
                    Label("在对话中使用", systemImage: "paperplane")
                }
            }
            Button { toggleEnabled(skill) } label: {
                Label(enabled ? "停用技能" : "启用技能", systemImage: enabled ? "pause.circle" : "play.circle")
            }
            Button { duplicatingSkill = skill } label: {
                Label("复制为新技能", systemImage: "doc.on.doc")
            }
            Divider()
            Button(role: .destructive) { deletingSkill = skill } label: {
                Label("删除", systemImage: "trash")
            }
        }
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(color.opacity(0.14), in: Capsule())
            .foregroundStyle(color)
            .lineLimit(1)
    }

    private func filterLabel(_ item: SkillFilter) -> String {
        switch item {
        case .all: return "全部 \(model.skills.count)"
        case .enabled: return "启用中 \(model.enabledSkills.count)"
        case .disabled: return "已停用 \(model.disabledSkills.count)"
        case .desktop: return "来自 Mac"
        case .local: return "本机"
        case .withScripts: return "含脚本"
        }
    }

    // MARK: - Actions

    private func toggleEnabled(_ skill: Skill) {
        let next = !model.isSkillEnabled(skill.name)
        do {
            try model.setSkillEnabled(next, name: skill.name)
            noticeIsError = false
            notice = next ? "已启用技能「\(skill.name)」。" : "已停用技能「\(skill.name)」，对话中将不再加载。"
        } catch {
            noticeIsError = true
            notice = error.localizedDescription
        }
    }

    private func deleteSkill(_ skill: Skill) {
        do {
            try model.deleteSkill(name: skill.name)
            scriptTrust.removeTrust(for: skill.name)
            noticeIsError = false
            notice = "已删除技能「\(skill.name)」。"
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

// MARK: - Skill Detail & Editor Sheet

struct SkillEditorSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(SkillScriptTrustStore.self) private var scriptTrust
    @Environment(\.dismiss) private var dismiss

    let skill: Skill?
    let duplicateFrom: Skill?
    var onUseSkill: ((Skill) -> Void)? = nil
    var onNotice: ((String, Bool) -> Void)? = nil

    @State private var name: String
    @State private var descriptionText: String
    @State private var content: String
    @State private var previewMode: Bool
    @State private var editorTab: EditorTab = .edit
    @State private var errorMessage: String?
    @State private var copiedMarkdown = false
    @State private var confirmingDelete = false
    @State private var confirmingOverwriteSync = false
    @State private var syncingSingle = false
    @State private var selectedScript: SkillScript?
    @State private var selectedAuxFile: SkillPackageFile?
    @State private var showingDuplicateSheet = false

    private enum EditorTab: String, CaseIterable, Identifiable {
        case edit = "编辑"
        case preview = "预览"
        var id: String { rawValue }
    }

    private struct SkillTemplate: Identifiable {
        let id: String
        let title: String
        let name: String
        let description: String
        let content: String
    }

    private static let templates: [SkillTemplate] = [
        SkillTemplate(
            id: "weekly",
            title: "周报汇报",
            name: "weekly-report",
            description: "将零散工作记录整理成结构化周报，包含本周完成、数据亮点、风险与下周计划。",
            content: """
            ## 输出结构
            1. **本周核心进展**：按项目分组，每条用「动作 + 结果/指标」一句话写清。
            2. **关键数据**：有数字时用 Markdown 表格汇总。
            3. **风险与卡点**：列出阻塞原因及需要谁协助。
            4. **下周计划**：最多 3–5 项，标明预期产出。

            ## 写作要求
            - 语气简洁、偏业务结论，避免流水账。
            - 缺少数据时直接标注「待补充」，不要编造。
            """
        ),
        SkillTemplate(
            id: "digest",
            title: "信息提炼",
            name: "info-digest",
            description: "把长文章、聊天记录或文档压缩为结论、关键事实和可执行待办。",
            content: """
            ## 处理步骤
            1. 先用 1–2 句话给出核心结论。
            2. 提取 3–5 条关键事实或数据，保持原意不发挥。
            3. 识别明确的后续行动项（包含负责人与截止时间，如有）。
            4. 如有未决问题，单独列在「待确认」中。
            """
        ),
        SkillTemplate(
            id: "meeting",
            title: "会议纪要",
            name: "meeting-notes",
            description: "将语音转写或零散笔记整理成会议纪要，突出决议、行动项和未决问题。",
            content: """
            ## 纪要模板
            - **会议主题 / 参与人**：从材料中提取，缺失则省略。
            - **已达成决议**：逐条列出明确结论。
            - **行动项（Action Items）**：用表格列出「事项 | 负责人 | 时间」。
            - **待确认问题**：尚未定论的事项。
            """
        ),
        SkillTemplate(
            id: "check",
            title: "文档核查",
            name: "doc-review",
            description: "检查合同、方案或报告中的关键条款、逻辑漏洞、数据矛盾与风险点。",
            content: """
            ## 核查维度
            1. **关键条款与金额/日期**：核对前后文数字、日期、主体名称是否一致。
            2. **风险与遗漏**：指出模糊表述、单边责任或缺少退出/验收条件之处。
            3. **修改建议**：按「高 / 中 / 低」优先级给出可直接替换的改写建议。
            """
        ),
    ]

    init(
        skill: Skill?,
        duplicateFrom: Skill? = nil,
        onUseSkill: ((Skill) -> Void)? = nil,
        onNotice: ((String, Bool) -> Void)? = nil
    ) {
        self.skill = skill
        self.duplicateFrom = duplicateFrom
        self.onUseSkill = onUseSkill
        self.onNotice = onNotice
        if let skill {
            _name = State(initialValue: skill.name)
            _descriptionText = State(initialValue: skill.description)
            _content = State(initialValue: skill.content)
            _previewMode = State(initialValue: true)
        } else if let dup = duplicateFrom {
            _name = State(initialValue: "\(dup.name)-copy")
            _descriptionText = State(initialValue: dup.description)
            _content = State(initialValue: dup.content)
            _previewMode = State(initialValue: false)
        } else {
            _name = State(initialValue: "")
            _descriptionText = State(initialValue: "")
            _content = State(initialValue: "")
            _previewMode = State(initialValue: false)
        }
    }

    private var liveSkill: Skill? {
        guard let skill else { return nil }
        return model.skills.first(where: { $0.name == skill.name }) ?? skill
    }

    private var normalizedName: String? {
        SkillStore.normalizeName(name)
    }

    private var nameConflictExists: Bool {
        guard skill == nil, let normalized = normalizedName else { return false }
        return model.skills.contains { $0.name == normalized }
    }

    private var isEditorDirty: Bool {
        if let current = liveSkill {
            return descriptionText != current.description || content != current.content
        }
        if let dup = duplicateFrom {
            return name != "\(dup.name)-copy" || descriptionText != dup.description || content != dup.content
        }
        return !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !descriptionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var canSave: Bool {
        normalizedName != nil
            && !descriptionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @State private var confirmingDiscard = false
    @State private var confirmingOverwriteName = false
    @State private var pendingTemplate: SkillTemplate?
    @State private var auxInfoNotice: String?
    @FocusState private var editorFieldFocused: Bool

    var body: some View {
        NavigationStack {
            Group {
                if previewMode, let current = liveSkill {
                    detailBody(for: current)
                } else {
                    editorBody
                }
            }
            .navigationTitle(skill == nil ? (duplicateFrom != nil ? "复制为新技能" : "新建技能") : (previewMode ? "技能详情" : "编辑技能"))
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(!previewMode && isEditorDirty)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { editorFieldFocused = false }
                }
                ToolbarItem(placement: .cancellationAction) {
                    if !previewMode && skill != nil {
                        Button("取消") {
                            if isEditorDirty {
                                confirmingDiscard = true
                            } else {
                                if let current = liveSkill {
                                    descriptionText = current.description
                                    content = current.content
                                }
                                previewMode = true
                            }
                        }
                    } else {
                        Button("关闭") {
                            if !previewMode && isEditorDirty {
                                confirmingDiscard = true
                            } else {
                                dismiss()
                            }
                        }
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if let current = liveSkill, previewMode {
                        detailMenu(for: current)
                        Button("编辑") {
                            descriptionText = current.description
                            content = current.content
                            editorTab = .edit
                            previewMode = false
                        }
                    } else {
                        Button("保存") {
                            if nameConflictExists {
                                confirmingOverwriteName = true
                            } else {
                                save()
                            }
                        }
                        .disabled(!canSave)
                    }
                }
            }
            .confirmationDialog("放弃未保存的技能修改？", isPresented: $confirmingDiscard, titleVisibility: .visible) {
                Button("放弃更改", role: .destructive) {
                    if let current = liveSkill {
                        descriptionText = current.description
                        content = current.content
                        previewMode = true
                    } else {
                        dismiss()
                    }
                }
                Button("继续编辑", role: .cancel) {}
            }
            .confirmationDialog("同名技能「\(normalizedName ?? "")」已存在", isPresented: $confirmingOverwriteName, titleVisibility: .visible) {
                Button("覆盖已有技能", role: .destructive) { save() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("继续保存会覆盖本机已有的同名技能指令。")
            }
            .confirmationDialog("用模板替换当前输入？", isPresented: Binding(get: { pendingTemplate != nil }, set: { if !$0 { pendingTemplate = nil } }), titleVisibility: .visible) {
                Button("替换内容", role: .destructive) {
                    if let tpl = pendingTemplate {
                        name = tpl.name
                        descriptionText = tpl.description
                        content = tpl.content
                        errorMessage = nil
                    }
                    pendingTemplate = nil
                }
                Button("取消", role: .cancel) { pendingTemplate = nil }
            }
            .alert("文件说明", isPresented: Binding(get: { auxInfoNotice != nil }, set: { if !$0 { auxInfoNotice = nil } })) {
                Button("好", role: .cancel) {}
            } message: {
                Text(auxInfoNotice ?? "")
            }
            .sheet(item: $selectedScript) { script in
                SkillScriptInspectorSheet(script: script)
            }
            .sheet(item: $selectedAuxFile) { file in
                if let current = liveSkill {
                    SkillFileViewerSheet(skillName: current.name, file: file)
                }
            }
            .sheet(isPresented: $showingDuplicateSheet) {
                if let current = liveSkill {
                    SkillEditorSheet(skill: nil, duplicateFrom: current, onUseSkill: onUseSkill, onNotice: onNotice)
                }
            }
            .confirmationDialog("删除技能「\(liveSkill?.name ?? "")」？", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("删除技能", role: .destructive) {
                    if let current = liveSkill {
                        deleteCurrent(current)
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("会同时移除本机缓存的脚本包，此操作不可撤销。")
            }
            .confirmationDialog("从 Mac 恢复最新版本？", isPresented: $confirmingOverwriteSync, titleVisibility: .visible) {
                Button("覆盖本机修改并同步", role: .destructive) {
                    if let current = liveSkill {
                        _Concurrency.Task { await resyncSingleSkill(current.name, overwriteLocal: true) }
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("此技能目前为本机版本，重新同步会用 Mac 端的内容覆盖你在手机上的修改。")
            }
        }
    }

    // MARK: - Detail Body

    private func detailBody(for current: Skill) -> some View {
        let enabled = model.isSkillEnabled(current.name)
        let entryPoints = model.skillPackages.entryPoints(skill: current.name)
        let entryPaths = Set(entryPoints.map(\.relativePath))
        let auxFiles = model.skillPackages.listAuxiliaryFiles(skill: current.name)
            .filter { !entryPaths.contains($0.relativePath) }

        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text(current.name)
                            .font(.title3.bold())
                            .lineLimit(2)
                        Spacer()
                        Text(current.source == .desktop ? "来自 Mac" : "本机")
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                (current.source == .desktop ? Color.blue : Color.teal).opacity(0.14),
                                in: Capsule()
                            )
                            .foregroundStyle(current.source == .desktop ? .blue : .teal)
                    }

                    Text(current.description)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 10) {
                        Label(enabled ? "已启用" : "已停用", systemImage: enabled ? "checkmark.circle.fill" : "pause.circle.fill")
                            .font(.caption)
                            .foregroundStyle(enabled ? .teal : .orange)
                        Text("·").foregroundStyle(.tertiary)
                        Text("更新于 \(current.updatedAt.formatted(.relative(presentation: .named)))")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }

                if let onUseSkill {
                    Button {
                        dismiss()
                        onUseSkill(current)
                    } label: {
                        Label("在对话中使用此技能", systemImage: "paperplane.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.teal)
                    .disabled(!enabled)
                }

                // Controls card: Enable/disable + per-skill script trust
                VStack(alignment: .leading, spacing: 10) {
                    Toggle(isOn: Binding(
                        get: { model.isSkillEnabled(current.name) },
                        set: { next in
                            do {
                                try model.setSkillEnabled(next, name: current.name)
                            } catch {
                                errorMessage = error.localizedDescription
                            }
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("启用此技能")
                                .font(.subheadline.weight(.medium))
                            Text(enabled ? "对话时助手会按需匹配并加载此技能" : "已停用，助手不会看到此技能或运行其脚本")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(.teal)

                    if !entryPoints.isEmpty {
                        Divider()
                        Toggle(isOn: Binding(
                            get: { scriptTrust.autoRunAll || scriptTrust.isTrusted(skillName: current.name) },
                            set: { scriptTrust.setTrusted($0, for: current.name) }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("始终自动运行此技能脚本")
                                    .font(.subheadline.weight(.medium))
                                Text(scriptTrust.autoRunAll
                                    ? "已通过「全部技能自动运行」总开关放行"
                                    : "开启后，该技能的 \(entryPoints.count) 个脚本运行前不再询问")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .disabled(scriptTrust.autoRunAll)
                        .tint(.teal)
                    }
                }
                .padding(14)
                .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                if !entryPoints.isEmpty || !auxFiles.isEmpty {
                    packageSection(entryPoints: entryPoints, auxFiles: auxFiles)
                }

                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("技能指令")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if copiedMarkdown {
                            Label("已复制 SKILL.md", systemImage: "checkmark")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.teal)
                        }
                    }
                    MarkdownMessageView(text: current.content)
                        .padding(14)
                        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
            .padding()
        }
    }

    private func packageSection(entryPoints: [SkillScript], auxFiles: [SkillPackageFile]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("脚本与技能包文件")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            VStack(spacing: 0) {
                ForEach(Array(entryPoints.enumerated()), id: \.element.id) { idx, script in
                    Button { selectedScript = script } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "terminal")
                                .font(.subheadline)
                                .foregroundStyle(.purple)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(script.relativePath)
                                    .font(.footnote.monospaced().weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(script.summary)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                if !script.arguments.isEmpty {
                                    Text("参数：\(script.arguments)")
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 6)
                            Text("查看/试跑")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.teal)
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if idx < entryPoints.count - 1 || !auxFiles.isEmpty {
                        Divider().padding(.leading, 46)
                    }
                }

                ForEach(Array(auxFiles.enumerated()), id: \.element.id) { idx, file in
                    let canOpen = !file.isSensitive && file.byteCount <= 128 * 1024
                    Button {
                        if canOpen {
                            selectedAuxFile = file
                        } else if file.isSensitive {
                            auxInfoNotice = "「\(file.relativePath)」属于敏感凭据/配置文件，已在本机隐藏展示以防泄露。如需更新密钥，请在 Mac 端修改后点右上角「从 Mac 重新同步」。"
                        } else {
                            auxInfoNotice = "「\(file.relativePath)」体积超过 128 KB，手机端不支持直接文本预览。"
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: auxFileIcon(file))
                                .font(.subheadline)
                                .foregroundStyle(file.isSensitive ? .orange : .secondary)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(file.relativePath)
                                    .font(.footnote.monospaced())
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(ByteCountFormatter.string(fromByteCount: Int64(file.byteCount), countStyle: .file))
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            Spacer(minLength: 6)
                            if file.isSensitive {
                                Label("已保护", systemImage: "lock.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            } else if canOpen {
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            } else {
                                Text("过大")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if idx < auxFiles.count - 1 {
                        Divider().padding(.leading, 46)
                    }
                }
            }
            .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func auxFileIcon(_ file: SkillPackageFile) -> String {
        if file.isSensitive { return "key.fill" }
        switch file.kind {
        case .script: return "doc.text.fill"
        case .reference: return "book.closed"
        case .config: return "gearshape"
        case .other: return "doc"
        }
    }

    private func detailMenu(for current: Skill) -> some View {
        Menu {
            Button {
                UIPasteboard.general.string = current.rawMarkdown
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                copiedMarkdown = true
                _Concurrency.Task {
                    try? await _Concurrency.Task.sleep(for: .seconds(1.5))
                    copiedMarkdown = false
                }
            } label: {
                Label("复制 SKILL.md 原文", systemImage: "doc.on.doc")
            }

            Button {
                showingDuplicateSheet = true
            } label: {
                Label("复制为新技能", systemImage: "plus.square.on.square")
            }

            let exportURL = model.skillStore.fileURL(for: current.name)
            if FileManager.default.fileExists(atPath: exportURL.path) {
                ShareLink(item: exportURL) {
                    Label("导出 / 分享 SKILL.md", systemImage: "square.and.arrow.up")
                }
            }

            if model.desktops.hasDesktop {
                Divider()
                Button {
                    if current.source == .local {
                        confirmingOverwriteSync = true
                    } else {
                        _Concurrency.Task { await resyncSingleSkill(current.name, overwriteLocal: true) }
                    }
                } label: {
                    Label(
                        current.source == .local ? "从 Mac 恢复并覆盖" : "从 Mac 重新同步",
                        systemImage: "arrow.triangle.2.circlepath"
                    )
                }
                .disabled(syncingSingle)
            }

            Divider()
            Button(role: .destructive) {
                confirmingDelete = true
            } label: {
                Label("删除技能", systemImage: "trash")
            }
        } label: {
            if syncingSingle {
                ProgressView()
            } else {
                Image(systemName: "ellipsis.circle")
            }
        }
        .accessibilityLabel("更多操作")
    }

    // MARK: - Create / Edit Form

    private var editorBody: some View {
        VStack(spacing: 0) {
            Picker("模式", selection: $editorTab) {
                ForEach(EditorTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)

            if editorTab == .preview {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(normalizedName ?? (name.isEmpty ? "未命名技能" : name))
                            .font(.title3.bold())
                        if !descriptionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(descriptionText)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Divider()
                        if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text("还没有填写技能指令。")
                                .font(.footnote)
                                .foregroundStyle(.tertiary)
                        } else {
                            MarkdownMessageView(text: content)
                        }
                    }
                    .padding()
                }
            } else {
                Form {
                    if let errorMessage {
                        Section {
                            Label(errorMessage, systemImage: "exclamationmark.triangle")
                                .font(.footnote)
                                .foregroundStyle(.red)
                        }
                    }

                    if skill == nil && duplicateFrom == nil {
                        Section {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(Self.templates) { tpl in
                                        Button {
                                            if isEditorDirty {
                                                pendingTemplate = tpl
                                            } else {
                                                name = tpl.name
                                                descriptionText = tpl.description
                                                content = tpl.content
                                                errorMessage = nil
                                            }
                                        } label: {
                                            Label(tpl.title, systemImage: "sparkles")
                                                .font(.caption.weight(.medium))
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 6)
                                                .background(Color.teal.opacity(0.12), in: Capsule())
                                                .foregroundStyle(.teal)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                        } header: {
                            Text("快速模板")
                        }
                    }

                    Section {
                        if skill == nil {
                            TextField("名称（如 weekly-report）", text: $name)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .focused($editorFieldFocused)
                            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !trimmedName.isEmpty && normalizedName == nil {
                                Text("名称仅支持英文字母、数字和连字符（如 weekly-report），不支持中文或空格。")
                                    .font(.caption2)
                                    .foregroundStyle(.red)
                            } else if nameConflictExists {
                                Text("同名技能「\(normalizedName ?? "")」已存在，保存时会提示是否覆盖。")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            } else if let normalized = normalizedName, normalized != trimmedName {
                                Text("将保存为：\(normalized)")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                        } else {
                            LabeledContent("名称", value: name)
                        }
                        TextField("简介（用于让助手判断何时启用）", text: $descriptionText, axis: .vertical)
                            .lineLimit(2...4)
                            .focused($editorFieldFocused)
                    } header: {
                        Text("基本信息")
                    } footer: {
                        if let dup = duplicateFrom, !model.skillPackages.entryPoints(skill: dup.name).isEmpty {
                            Text("注意：复制技能只复制 SKILL.md 指令文本，不包含原技能附带的 Python 脚本和配置文件。")
                        } else if skill?.source == .desktop {
                            Text("编辑保存后会转为本机版本，后续从 Mac 同步时不会覆盖你的修改；如需还原可在详情菜单选择「从 Mac 恢复」。")
                        }
                    }

                    Section("技能指令（Markdown）") {
                        TextEditor(text: $content)
                            .font(.body)
                            .frame(minHeight: 240)
                            .focused($editorFieldFocused)
                    }
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
    }

    // MARK: - Actions

    private func save() {
        do {
            let saved = try model.saveSkill(
                name: name,
                description: descriptionText,
                content: content,
                source: .local
            )
            onNotice?("已保存技能「\(saved.name)」。", false)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteCurrent(_ current: Skill) {
        do {
            try model.deleteSkill(name: current.name)
            scriptTrust.removeTrust(for: current.name)
            onNotice?("已删除技能「\(current.name)」。", false)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func resyncSingleSkill(_ skillName: String, overwriteLocal: Bool) async {
        guard !syncingSingle else { return }
        syncingSingle = true
        errorMessage = nil
        defer { syncingSingle = false }
        do {
            let report = try await model.syncSingleSkillFromDesktop(name: skillName, overwriteLocal: overwriteLocal)
            if report.synced == 0 {
                errorMessage = "Mac 端未找到名为「\(skillName)」的技能。"
            } else if let bundleErr = report.bundleError {
                errorMessage = "已同步指令，但脚本包未更新：\(bundleErr)"
            } else if let refreshed = model.skills.first(where: { $0.name == skillName }) {
                descriptionText = refreshed.description
                content = refreshed.content
                onNotice?("已从 Mac 更新技能「\(skillName)」。", false)
            }
        } catch let err as DesktopLinkError {
            errorMessage = err.message
        } catch {
            errorMessage = "同步失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - Script Inspector & Test Runner Sheet

private struct SkillScriptInspectorSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let script: SkillScript

    @State private var argumentsInput = ""
    @State private var isRunning = false
    @State private var runTask: _Concurrency.Task<Void, Never>?
    @State private var runResult: ScriptRunResult?
    @State private var runElapsedMs: Int?
    @State private var runError: String?
    @State private var sourceCode: String?
    @State private var copiedOutput = false
    @State private var copiedSource = false
    @FocusState private var argsFocused: Bool

    private var detectedFlags: [String] {
        var seen: Set<String> = []
        return script.arguments
            .split(whereSeparator: \.isWhitespace)
            .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "[]()|,;")) }
            .filter { $0.hasPrefix("-") && $0.count > 1 && seen.insert($0).inserted }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(script.relativePath)
                            .font(.headline.monospaced())
                        Text(script.summary)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    // Test Runner Card
                    VStack(alignment: .leading, spacing: 10) {
                        Label("本机试运行", systemImage: "play.circle")
                            .font(.subheadline.weight(.semibold))

                        if model.scriptRunner == nil {
                            Label("当前构建未包含本机脚本运行时，无法在手机上直接试运行。", systemImage: "exclamationmark.triangle")
                                .font(.footnote)
                                .foregroundStyle(.orange)
                        } else {
                            TextField("命令行参数（可选，如 --month 2026-12）", text: $argumentsInput)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .focused($argsFocused)
                                .font(.footnote.monospaced())
                                .padding(10)
                                .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                            if !detectedFlags.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
                                        ForEach(detectedFlags, id: \.self) { flag in
                                            Button {
                                                appendFlag(flag)
                                            } label: {
                                                Text(flag)
                                                    .font(.caption2.monospaced())
                                                    .padding(.horizontal, 8)
                                                    .padding(.vertical, 4)
                                                    .background(Color.teal.opacity(0.12), in: Capsule())
                                                    .foregroundStyle(.teal)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }

                            HStack(spacing: 10) {
                                Button {
                                    argsFocused = false
                                    startScriptRun()
                                } label: {
                                    HStack(spacing: 8) {
                                        if isRunning {
                                            ProgressView().controlSize(.small)
                                        } else {
                                            Image(systemName: "play.fill")
                                        }
                                        Text(isRunning ? "正在运行…" : "运行脚本")
                                            .font(.subheadline.weight(.semibold))
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.teal)
                                .disabled(isRunning)

                                if isRunning {
                                    Button(role: .destructive) {
                                        runTask?.cancel()
                                        isRunning = false
                                        runError = "已取消等待脚本输出。"
                                    } label: {
                                        Text("取消")
                                            .font(.subheadline.weight(.semibold))
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                        }

                        if let runError {
                            Label(runError, systemImage: "exclamationmark.triangle")
                                .font(.footnote)
                                .foregroundStyle(.orange)
                        }

                        if let runResult {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Label(
                                        runResult.exitCode == 0 ? "执行成功 (0)" : "退出码 \(runResult.exitCode)",
                                        systemImage: runResult.exitCode == 0 ? "checkmark.circle.fill" : "xmark.circle.fill"
                                    )
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(runResult.exitCode == 0 ? .green : .orange)

                                    if let ms = runElapsedMs {
                                        Text("\(ms) ms")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button {
                                        let combined = runResult.stdout
                                            + (runResult.stderr.isEmpty ? "" : "\n\n[stderr]\n" + runResult.stderr)
                                        UIPasteboard.general.string = combined
                                        copiedOutput = true
                                        _Concurrency.Task {
                                            try? await _Concurrency.Task.sleep(for: .seconds(1.5))
                                            copiedOutput = false
                                        }
                                    } label: {
                                        Label(copiedOutput ? "已复制" : "复制输出", systemImage: copiedOutput ? "checkmark" : "doc.on.doc")
                                            .font(.caption)
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(copiedOutput ? .teal : .secondary)
                                }

                                let trimmedOut = runResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !trimmedOut.isEmpty {
                                    ScrollView(.horizontal, showsIndicators: true) {
                                        Text(trimmedOut)
                                            .font(.system(.caption, design: .monospaced))
                                            .textSelection(.enabled)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .padding(10)
                                    .background(Color(uiColor: .tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                } else if runResult.stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    Text("（无输出）")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }

                                let trimmedErr = runResult.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !trimmedErr.isEmpty {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("stderr")
                                            .font(.caption2.monospaced().weight(.semibold))
                                            .foregroundStyle(.orange)
                                        ScrollView(.horizontal, showsIndicators: true) {
                                            Text(trimmedErr)
                                                .font(.system(.caption, design: .monospaced))
                                                .foregroundStyle(.orange)
                                                .textSelection(.enabled)
                                        }
                                    }
                                    .padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                            }
                            .padding(.top, 4)
                        }
                    }
                    .padding(14)
                    .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                    // Read-only source code card
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label("脚本源码（只读）", systemImage: "doc.text")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if let sourceCode {
                                Button {
                                    UIPasteboard.general.string = sourceCode
                                    copiedSource = true
                                    _Concurrency.Task {
                                        try? await _Concurrency.Task.sleep(for: .seconds(1.5))
                                        copiedSource = false
                                    }
                                } label: {
                                    Label(copiedSource ? "已复制" : "复制源码", systemImage: copiedSource ? "checkmark" : "doc.on.doc")
                                        .font(.caption)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(copiedSource ? .teal : .secondary)
                            }
                        }

                        if let sourceCode {
                            ScrollView(.horizontal, showsIndicators: true) {
                                Text(sourceCode)
                                    .font(.system(.caption, design: .monospaced))
                                    .textSelection(.enabled)
                                    .padding(12)
                            }
                            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                            )
                        } else {
                            Text("无法读取脚本内容（文件不存在或超过 128 KB）。")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .interactiveDismissDisabled(isRunning)
            .navigationTitle("脚本详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }.disabled(isRunning)
                }
            }
            .task {
                sourceCode = model.skillPackages.readTextFile(skill: script.skillName, relativePath: script.relativePath)
            }
            .onDisappear {
                runTask?.cancel()
            }
        }
    }

    private func appendFlag(_ flag: String) {
        let trimmed = argumentsInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            argumentsInput = "\(flag) "
        } else {
            argumentsInput = "\(trimmed) \(flag) "
        }
    }

    private func startScriptRun() {
        guard !isRunning else { return }
        runTask?.cancel()
        runTask = _Concurrency.Task {
            await executeScript()
        }
    }

    private func executeScript() async {
        guard !isRunning else { return }
        isRunning = true
        runError = nil
        let start = Date()
        defer { isRunning = false }
        let argv = SkillPackageStore.parseCommandArguments(argumentsInput)
        do {
            let result = try await model.runSkillScript(script, arguments: argv)
            guard !_Concurrency.Task.isCancelled else { return }
            runResult = result
            runElapsedMs = Int(Date().timeIntervalSince(start) * 1000)
        } catch is CancellationError {
            runError = "已取消运行。"
        } catch {
            guard !_Concurrency.Task.isCancelled else { return }
            runError = error.localizedDescription
        }
    }
}

// MARK: - Auxiliary File Viewer Sheet

private struct SkillFileViewerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let skillName: String
    let file: SkillPackageFile

    @State private var text: String?
    @State private var copied = false

    private var isMarkdown: Bool {
        file.relativePath.lowercased().hasSuffix(".md")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let text {
                        if isMarkdown {
                            MarkdownMessageView(text: text)
                        } else {
                            ScrollView(.horizontal, showsIndicators: true) {
                                Text(text)
                                    .font(.system(.caption, design: .monospaced))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(12)
                            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    } else {
                        Text("无法读取该文件内容（可能是二进制文件或体积过大）。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding()
            }
            .navigationTitle(file.relativePath)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                if let text {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            UIPasteboard.general.string = text
                            copied = true
                            _Concurrency.Task {
                                try? await _Concurrency.Task.sleep(for: .seconds(1.5))
                                copied = false
                            }
                        } label: {
                            Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc")
                        }
                    }
                }
            }
            .task {
                text = model.skillPackages.readTextFile(skill: skillName, relativePath: file.relativePath)
            }
        }
    }
}

// MARK: - Selective Desktop Skill Sync Sheet

private struct DesktopSkillSyncSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let onComplete: (String, Bool) -> Void

    @State private var loading = true
    @State private var syncing = false
    @State private var remoteSkills: [DesktopSkillSummary] = []
    @State private var selectedNames: Set<String> = []
    @State private var overwriteLocal = false
    @State private var loadError: String?
    @State private var syncError: String?

    private enum SyncState {
        case notInstalled
        case localModified
        case synced
    }

    private func syncState(for summary: DesktopSkillSummary) -> SyncState {
        guard let normalized = SkillStore.normalizeName(summary.name),
              let existing = model.skills.first(where: { $0.name == normalized }) else {
            return .notInstalled
        }
        return existing.source == .local ? .localModified : .synced
    }

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    ProgressView("正在读取 Mac 端技能列表…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let loadError {
                    ContentUnavailableView {
                        Label("无法读取 Mac 技能", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(loadError)
                    } actions: {
                        Button("重试") { _Concurrency.Task { await loadRemote() } }
                            .buttonStyle(.borderedProminent)
                    }
                } else if remoteSkills.isEmpty {
                    ContentUnavailableView(
                        "Mac 端暂无可同步技能",
                        systemImage: "wand.and.stars",
                        description: Text("在电脑端添加技能后，可在这里按需同步到手机。")
                    )
                } else {
                    List {
                        if let syncError {
                            Section {
                                Label(syncError, systemImage: "exclamationmark.triangle")
                                    .font(.footnote)
                                    .foregroundStyle(.orange)
                            }
                        }
                        Section {
                            HStack(spacing: 12) {
                                Button("全选") {
                                    selectedNames = Set(remoteSkills.map(\.name))
                                }
                                .font(.caption.weight(.semibold))
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                Button("仅选未安装") {
                                    selectedNames = Set(remoteSkills.filter { syncState(for: $0) == .notInstalled }.map(\.name))
                                }
                                .font(.caption.weight(.semibold))
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                Button("清空") {
                                    selectedNames.removeAll()
                                }
                                .font(.caption.weight(.semibold))
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))

                            Toggle(isOn: $overwriteLocal) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("覆盖本机已修改的技能")
                                        .font(.subheadline)
                                    Text("关闭时，已在手机上编辑过的同名技能会被保留")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .tint(.teal)
                            let skippedCount = remoteSkills.filter { selectedNames.contains($0.name) && syncState(for: $0) == .localModified }.count
                            if !overwriteLocal && skippedCount > 0 {
                                Text("已选中 \(skippedCount) 个「本机已修改」技能，未开启覆盖时会被自动跳过。")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }
                        }

                        Section("Mac 端技能（\(remoteSkills.count)）") {
                            ForEach(remoteSkills) { summary in
                                let checked = selectedNames.contains(summary.name)
                                let state = syncState(for: summary)
                                let auxCount = summary.auxiliaryFiles?.count ?? 0
                                Button {
                                    if checked {
                                        selectedNames.remove(summary.name)
                                    } else {
                                        selectedNames.insert(summary.name)
                                    }
                                } label: {
                                    HStack(alignment: .top, spacing: 10) {
                                        Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                            .font(.title3)
                                            .foregroundStyle(checked ? .teal : .secondary)
                                            .padding(.top, 2)
                                        VStack(alignment: .leading, spacing: 4) {
                                            HStack(spacing: 6) {
                                                Text(summary.name)
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(1)
                                                stateBadge(state)
                                                if auxCount > 0 {
                                                    Text("\(auxCount) 附件")
                                                        .font(.caption2.weight(.medium))
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 1)
                                                        .background(Color.purple.opacity(0.14), in: Capsule())
                                                        .foregroundStyle(.purple)
                                                }
                                            }
                                            Text(summary.description)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(2)
                                        }
                                    }
                                    .padding(.vertical, 2)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .navigationTitle("从 Mac 选择同步")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                        .disabled(syncing)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        _Concurrency.Task { await runSelectedSync() }
                    } label: {
                        if syncing {
                            ProgressView()
                        } else {
                            Text("同步(\(selectedNames.count))")
                                .fontWeight(.semibold)
                        }
                    }
                    .disabled(syncing || selectedNames.isEmpty)
                }
            }
            .task { await loadRemote() }
        }
    }

    @ViewBuilder
    private func stateBadge(_ state: SyncState) -> some View {
        switch state {
        case .notInstalled:
            Text("未安装")
                .font(.caption2.weight(.medium))
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Color.teal.opacity(0.14), in: Capsule())
                .foregroundStyle(.teal)
        case .localModified:
            Text("本机已修改")
                .font(.caption2.weight(.medium))
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Color.orange.opacity(0.14), in: Capsule())
                .foregroundStyle(.orange)
        case .synced:
            Text("已同步")
                .font(.caption2.weight(.medium))
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Color.secondary.opacity(0.14), in: Capsule())
                .foregroundStyle(.secondary)
        }
    }

    private func loadRemote() async {
        loading = true
        loadError = nil
        defer { loading = false }
        do {
            let list = try await model.listDesktopSkills()
            remoteSkills = list
            // Preselect skills not yet installed; if all installed, select all non-local ones.
            let notInstalled = list.filter { syncState(for: $0) == .notInstalled }.map(\.name)
            if !notInstalled.isEmpty {
                selectedNames = Set(notInstalled)
            } else {
                selectedNames = Set(list.filter { syncState(for: $0) != .localModified }.map(\.name))
            }
        } catch let err as DesktopLinkError {
            loadError = err.message
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func runSelectedSync() async {
        guard !syncing, !selectedNames.isEmpty else { return }
        syncing = true
        syncError = nil
        defer { syncing = false }
        do {
            let report = try await model.syncSkillsFromDesktop(
                overwriteLocal: overwriteLocal,
                names: selectedNames
            )
            let scriptSuffix = report.runnableScriptCount > 0 ? "（含 \(report.runnableScriptCount) 个可运行脚本）" : ""
            if let bundleError = report.bundleError {
                onComplete("已同步 \(report.synced) 个技能，但脚本包未同步：\(bundleError)", true)
            } else if report.skippedLocal > 0 {
                onComplete("已同步 \(report.synced) 个技能\(scriptSuffix)，保留 \(report.skippedLocal) 个本机修改。", false)
            } else {
                onComplete("已从 Mac 同步 \(report.synced) 个技能\(scriptSuffix)。", false)
            }
            dismiss()
        } catch let err as DesktopLinkError {
            syncError = "同步失败：\(err.message)"
        } catch {
            syncError = "同步失败：\(error.localizedDescription)"
        }
    }
}
