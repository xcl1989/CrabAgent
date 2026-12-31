import AgentCore
import Charts
import SwiftUI
import UIKit

/// Lightweight mobile consumer for desktop Personal Apps V2 (`/api/workbench/v2/apps`):
/// renders live workbench metrics (2-column KPI grid), Swift Charts trends, ranked bars
/// with drill-down filtering, tables, goal progress bars, quick record entry, and
/// controlled action preview & confirmation.
struct DesktopPersonalAppDetailView: View {
    @Environment(AppModel.self) private var model
    let summary: DesktopPersonalAppSummary
    let desktopID: UUID?

    private struct RowEditorTarget: Identifiable {
        let id = UUID()
        let table: PersonalAppTable
        let existing: PersonalAppRow?
    }

    private struct ActionTriggerTarget: Identifiable {
        let id = UUID()
        let action: PersonalAppAction
        let row: PersonalAppRow
        let table: PersonalAppTable
    }

    @State private var doc: DesktopPersonalAppDocument?
    @State private var liveApp: WorkbenchLiveApp?
    @State private var liveSnapshot: WorkbenchLiveSnapshot?
    @State private var loadingLive = false
    @State private var liveError: String?
    @State private var selectedPageID: String = ""
    @State private var searchText = ""
    @State private var showArchived = false
    @State private var loading = true
    @State private var error: String?
    @State private var notice: String?
    @State private var editorTarget: RowEditorTarget?
    @State private var actionTarget: ActionTriggerTarget?
    @State private var showingHistory = false

    private var link: DesktopLink {
        desktopID.flatMap { model.desktops.link(for: $0) } ?? model.desktops.activeLink ?? model.desktop
    }

    private var activePage: PersonalAppPage? {
        guard let doc else { return nil }
        return doc.spec.pages.first(where: { $0.id == selectedPageID }) ?? doc.spec.pages.first
    }

    var body: some View {
        List {
            if let notice {
                Section {
                    HStack {
                        Label(notice, systemImage: "checkmark.circle.fill")
                            .font(.footnote)
                            .foregroundStyle(.teal)
                        Spacer()
                        Button("关闭") { self.notice = nil }.font(.caption)
                    }
                }
            }
            if let error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }

            if loading && doc == nil {
                Section {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("正在加载个人应用…")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            } else if let doc {
                if doc.spec.pages.count > 1 {
                    pageSwitcherSection(pages: doc.spec.pages)
                }

                if !searchText.isEmpty {
                    Section {
                        HStack {
                            Label("当前筛选：「\(searchText)」", systemImage: "line.3.horizontal.decrease.circle.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.teal)
                            Spacer()
                            Button("清除") { searchText = "" }
                                .font(.caption.weight(.semibold))
                        }
                    }
                }

                if let page = activePage {
                    pageContent(page: page, doc: doc)
                }
            }
        }
        .navigationTitle(doc?.spec.title ?? summary.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let firstTable = doc?.spec.tables.first {
                    Button {
                        editorTarget = RowEditorTarget(table: firstTable, existing: nil)
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("新增记录")
                }
                Menu {
                    if doc?.source != nil {
                        Button {
                            _Concurrency.Task { await loadLiveData(force: true) }
                        } label: {
                            Label("刷新实时数据", systemImage: "arrow.clockwise")
                        }
                        .disabled(loadingLive)
                    }
                    Button {
                        showingHistory = true
                    } label: {
                        Label("动作执行记录", systemImage: "clock.arrow.circlepath")
                    }
                    Toggle("显示已归档记录", isOn: $showArchived)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .task { await reload(forceLive: false) }
        .refreshable { await reload(forceLive: true) }
        .sheet(item: $editorTarget) { target in
            if let doc {
                PersonalAppRowEditorSheet(
                    link: link,
                    doc: doc,
                    table: target.table,
                    existing: target.existing
                ) { updated in
                    self.doc = updated
                    notice = target.existing == nil ? "已新增记录" : "已保存记录修改"
                }
            }
        }
        .sheet(item: $actionTarget) { target in
            if let doc {
                PersonalAppActionConfirmSheet(
                    link: link,
                    doc: doc,
                    table: target.table,
                    row: target.row,
                    action: target.action
                ) { message in
                    notice = message
                }
            }
        }
        .sheet(isPresented: $showingHistory) {
            PersonalAppActionHistorySheet(
                link: link,
                appID: summary.id,
                appTitle: doc?.spec.title ?? summary.title,
                actions: doc?.spec.actions ?? []
            )
        }
    }

    // MARK: - Page Switcher

    private func pageSwitcherSection(pages: [PersonalAppPage]) -> some View {
        Section {
            if pages.count <= 3 {
                Picker("页面", selection: $selectedPageID) {
                    ForEach(pages) { page in
                        Text(page.label).tag(page.id)
                    }
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                .listRowBackground(Color.clear)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(pages) { page in
                            let active = page.id == activePage?.id
                            Button {
                                selectedPageID = page.id
                            } label: {
                                Text(page.label)
                                    .font(.subheadline.weight(active ? .semibold : .medium))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 7)
                                    .background(
                                        active ? Color.teal : Color(uiColor: .secondarySystemGroupedBackground),
                                        in: Capsule()
                                    )
                                    .foregroundStyle(active ? .white : .primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
            }
        }
    }

    // MARK: - Page Content

    @ViewBuilder
    private func pageContent(page: PersonalAppPage, doc: DesktopPersonalAppDocument) -> some View {
        let liveBlocks = page.blocks.filter { $0.kind == "live" && $0.index != nil }
        let goalBlocks = page.blocks.filter { $0.kind == "goal" }
        let nonLiveBlocks = page.blocks.filter { $0.kind != "live" && $0.kind != "goal" }

        if !liveBlocks.isEmpty {
            liveBlocksContainer(liveBlocks: liveBlocks, goalBlocks: goalBlocks, doc: doc)
        } else if !goalBlocks.isEmpty {
            ForEach(goalBlocks) { g in
                Section(g.label.isEmpty ? "目标" : g.label) {
                    HStack {
                        Label("目标值", systemImage: "target").foregroundStyle(.teal)
                        Spacer()
                        if let t = g.target {
                            Text(CrabChartSpec.formatNumber(t)).font(.headline.monospacedDigit())
                        }
                    }
                    if !g.text.isEmpty {
                        Text(g.text).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }

        ForEach(nonLiveBlocks) { block in
            nonLiveBlockSection(block, doc: doc)
        }

        if !page.blocks.contains(where: { $0.kind == "records" }), !doc.spec.tables.isEmpty {
            Section("快捷录入") {
                ForEach(doc.spec.tables) { table in
                    Button {
                        editorTarget = RowEditorTarget(table: table, existing: nil)
                    } label: {
                        Label("在「\(table.label)」记一条", systemImage: "plus.circle.fill")
                            .foregroundStyle(.teal)
                    }
                }
            }
        }
    }

    // MARK: - Live Workbench Rendering

    @ViewBuilder
    private func liveBlocksContainer(
        liveBlocks: [PersonalAppBlock],
        goalBlocks: [PersonalAppBlock],
        doc: DesktopPersonalAppDocument
    ) -> some View {
        if doc.source == nil {
            Section {
                Label("此应用尚未绑定实时数据源，请在桌面端连接数据源后查看实时指标。", systemImage: "cable.connector.slash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else {
            // Compact status header + refresh button
            Section {
                HStack(spacing: 8) {
                    if loadingLive {
                        ProgressView().controlSize(.mini).tint(.teal)
                        Text("正在同步实时数据…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if let liveError {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Text(liveError)
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .lineLimit(2)
                    } else if let snap = liveSnapshot {
                        Circle()
                            .fill(snap.stale ? Color.orange : Color.green)
                            .frame(width: 7, height: 7)
                        Text(snapshotStatusText(snap))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("暂未加载实时快照")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 6)
                    Button {
                        _Concurrency.Task { await loadLiveData(force: true) }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption2.weight(.semibold))
                            Text("刷新")
                                .font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.teal.opacity(0.14), in: Capsule())
                        .foregroundStyle(.teal)
                    }
                    .buttonStyle(.plain)
                    .disabled(loadingLive)
                }
                .padding(.vertical, 2)
            }

            if let app = liveApp, let snap = liveSnapshot {
                let resolved: [(block: PersonalAppBlock, index: Int, binding: WorkbenchLiveBinding)] = liveBlocks.compactMap { blk in
                    guard let idx = blk.index, idx >= 0, idx < app.bindings.count else { return nil }
                    return (blk, idx, app.bindings[idx])
                }
                let kpiItems = resolved.filter { $0.binding.kind == "metric" || $0.binding.kind == "count" }
                let visualItems = resolved.filter { $0.binding.kind != "metric" && $0.binding.kind != "count" }

                // 1. Render all metric/count blocks as a sleek 2-column KPI grid
                if !kpiItems.isEmpty {
                    Section {
                        let columns = kpiItems.count == 1
                            ? [GridItem(.flexible())]
                            : [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
                        LazyVGrid(columns: columns, spacing: 10) {
                            ForEach(kpiItems, id: \.block.id) { item in
                                LiveKpiTile(
                                    title: tileTitle(block: item.block, binding: item.binding),
                                    binding: item.binding,
                                    index: item.index,
                                    dataset: snap.content[item.binding.source]
                                )
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                        .listRowBackground(Color.clear)
                    }
                }

                // 2. Render goal progress bars tied to live metrics
                if !goalBlocks.isEmpty {
                    Section("目标进度") {
                        ForEach(goalBlocks) { goal in
                            let matched = liveBlocks.first(where: { $0.id == goal.ref })
                            let binding = matched?.index.flatMap { $0 < app.bindings.count ? app.bindings[$0] : nil }
                            let currentVal = matched?.index.flatMap { idx in
                                binding.flatMap { numericValue(for: $0, index: idx, snapshot: snap) }
                            }
                            LiveGoalProgressRow(goal: goal, currentValue: currentVal)
                        }
                    }
                }

                // 3. Render charts (trend / rank / bar / table)
                ForEach(visualItems, id: \.block.id) { item in
                    liveVisualSection(
                        title: tileTitle(block: item.block, binding: item.binding),
                        binding: item.binding,
                        index: item.index,
                        dataset: snap.content[item.binding.source],
                        doc: doc
                    )
                }
            }
        }
    }

    @ViewBuilder
    private func liveVisualSection(
        title: String,
        binding: WorkbenchLiveBinding,
        index: Int,
        dataset: WorkbenchLiveDataset?,
        doc: DesktopPersonalAppDocument
    ) -> some View {
        Section(title) {
            if let dataset {
                let measure = dataset.measures[String(index)]
                switch binding.kind {
                case "trend":
                    let pts = (measure?.points ?? []).compactMap { pt -> (String, Double)? in
                        guard let v = pt.numericValue else { return nil }
                        return (pt.label, v)
                    }
                    if pts.isEmpty {
                        Text("暂无趋势数据").font(.caption).foregroundStyle(.secondary)
                    } else {
                        LiveTrendChartCard(points: pts, isPercent: binding.isPercentMetric)
                            .padding(.vertical, 4)
                    }

                case "rank":
                    let pts = measure?.points ?? []
                    if pts.isEmpty {
                        Text("暂无排名数据").font(.caption).foregroundStyle(.secondary)
                    } else {
                        LiveRankListCard(
                            items: pts.map { ($0.label, $0.numericValue ?? 0, formatLiveValue($0.rawValue, numeric: $0.numericValue, percent: binding.isPercentMetric)) },
                            onSelect: { value in drillDown(value: value, doc: doc) }
                        )
                    }

                case "bar":
                    let groupField = binding.field ?? dataset.columns.first ?? ""
                    let pairs = dataset.groups[groupField] ?? []
                    if pairs.isEmpty {
                        Text("暂无分组数据").font(.caption).foregroundStyle(.secondary)
                    } else {
                        LiveRankListCard(
                            items: pairs.map { ($0.label, $0.count, CrabChartSpec.formatNumber($0.count)) },
                            onSelect: { value in drillDown(value: value, doc: doc) }
                        )
                    }

                case "table":
                    if dataset.rows.isEmpty {
                        Text("暂无明细数据").font(.caption).foregroundStyle(.secondary)
                    } else {
                        LiveDataTablePreview(columns: dataset.columns, rows: dataset.rows, total: dataset.total)
                    }

                default:
                    Text("共 \(dataset.total) 条记录（\(dataset.label)）")
                        .font(.subheadline)
                }
            } else {
                Text("该数据源暂无快照，点击上方「刷新」重试。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Non-Live Blocks

    @ViewBuilder
    private func nonLiveBlockSection(_ block: PersonalAppBlock, doc: DesktopPersonalAppDocument) -> some View {
        switch block.kind {
        case "note":
            if !block.text.isEmpty {
                Section(block.label.isEmpty ? "说明" : block.label) {
                    MarkdownMessageView(text: block.text, desktopLink: link)
                }
            }
        case "records":
            if let table = doc.table(id: block.ref) {
                recordsSection(table: table, label: block.label.isEmpty ? table.label : block.label, doc: doc)
            }
        case "jump":
            if let targetPage = doc.spec.pages.first(where: { $0.id == block.ref }) {
                Section {
                    Button {
                        selectedPageID = targetPage.id
                    } label: {
                        HStack {
                            Label(block.label.isEmpty ? "前往「\(targetPage.label)」" : block.label, systemImage: "arrow.right.circle")
                                .foregroundStyle(.teal)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
        default:
            EmptyView()
        }
    }

    private func recordsSection(table: PersonalAppTable, label: String, doc: DesktopPersonalAppDocument) -> some View {
        let allRows = doc.rows[table.id] ?? []
        let visible = allRows.filter { row in
            if !showArchived && row.archived { return false }
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !q.isEmpty else { return true }
            return row.values.values.contains { $0.lowercased().contains(q) }
        }
        let tableActions = doc.actions(forTable: table.id)

        return Section {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("筛选\(label)…", text: $searchText)
                    .font(.subheadline)
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)

            Button {
                editorTarget = RowEditorTarget(table: table, existing: nil)
            } label: {
                Label("记一条「\(table.label)」", systemImage: "plus.circle.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.teal)
            }

            if visible.isEmpty {
                Text(searchText.isEmpty ? "还没有记录，点上方按钮快捷录入。" : "没有匹配「\(searchText)」的记录。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(visible) { row in
                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            editorTarget = RowEditorTarget(table: table, existing: row)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(primaryTitle(for: row, in: table))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(row.archived ? .secondary : .primary)
                                        .strikethrough(row.archived)
                                    Spacer()
                                    if row.archived {
                                        Text("已归档")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Image(systemName: "pencil")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                                let details = secondaryDetails(for: row, in: table)
                                if !details.isEmpty {
                                    Text(details.joined(separator: " · "))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)

                        if !row.archived && !tableActions.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(tableActions) { act in
                                        Button {
                                            actionTarget = ActionTriggerTarget(action: act, row: row, table: table)
                                        } label: {
                                            Label(act.label, systemImage: act.systemImage)
                                                .font(.caption2.weight(.semibold))
                                                .padding(.horizontal, 9)
                                                .padding(.vertical, 5)
                                                .background(Color.teal.opacity(0.12), in: Capsule())
                                                .foregroundStyle(.teal)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.vertical, 3)
                }
            }
        } header: {
            Text("\(label) · \(visible.count)")
        }
    }

    // MARK: - Helpers & Loading

    private func drillDown(value: String, doc: DesktopPersonalAppDocument) {
        searchText = value
        if activePage?.blocks.contains(where: { $0.kind == "records" }) == true {
            return
        }
        if let recordPage = doc.spec.pages.first(where: { $0.blocks.contains(where: { $0.kind == "records" }) }) {
            selectedPageID = recordPage.id
        } else {
            notice = "已选中「\(value)」（此应用暂无记录台账可下钻）"
        }
    }

    private func tileTitle(block: PersonalAppBlock, binding: WorkbenchLiveBinding) -> String {
        if let cap = binding.caption?.trimmingCharacters(in: .whitespacesAndNewlines), !cap.isEmpty {
            return cap
        }
        if !block.label.isEmpty { return block.label }
        switch binding.kind {
        case "count": return "记录总数"
        case "rank": return "分组排名"
        case "trend": return "月度趋势"
        case "bar": return "分组分布"
        case "table": return "明细表"
        default: return "核心指标"
        }
    }

    private func numericValue(for binding: WorkbenchLiveBinding, index: Int, snapshot: WorkbenchLiveSnapshot) -> Double? {
        guard let ds = snapshot.content[binding.source] else { return nil }
        if binding.kind == "count" { return Double(ds.total) }
        if binding.kind == "metric" { return ds.measures[String(index)]?.numericValue }
        return nil
    }

    private func snapshotStatusText(_ snap: WorkbenchLiveSnapshot) -> String {
        let state = snap.stale ? "显示缓存快照" : "实时数据已更新"
        guard !snap.updatedAt.isEmpty else { return state }
        let short = snap.updatedAt.count >= 16
            ? String(snap.updatedAt.prefix(16)).replacingOccurrences(of: "T", with: " ")
            : snap.updatedAt
        return "\(state) · \(short)"
    }

    private func primaryTitle(for row: PersonalAppRow, in table: PersonalAppTable) -> String {
        for field in table.fields {
            if let v = row.values[field.id]?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty {
                return v
            }
        }
        return "未填写记录"
    }

    private func secondaryDetails(for row: PersonalAppRow, in table: PersonalAppTable) -> [String] {
        var skippedPrimary = false
        var out: [String] = []
        for field in table.fields {
            guard let v = row.values[field.id]?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else { continue }
            if !skippedPrimary {
                skippedPrimary = true
                continue
            }
            out.append("\(field.label)：\(v)")
        }
        return out
    }

    private func reload(forceLive: Bool) async {
        loading = true
        defer { loading = false }
        error = nil
        do {
            let loaded = try await link.fetchPersonalApp(id: summary.id)
            doc = loaded
            if selectedPageID.isEmpty, let first = loaded.spec.pages.first {
                selectedPageID = first.id
            }
            if loaded.source != nil {
                await loadLiveData(force: forceLive)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func loadLiveData(force: Bool) async {
        guard let source = doc?.source else { return }
        loadingLive = true
        defer { loadingLive = false }
        liveError = nil
        do {
            let app: WorkbenchLiveApp
            if let existing = liveApp, existing.id == source.id, existing.revision == source.revision {
                app = existing
            } else {
                app = try await link.fetchWorkbenchLiveApp(id: source.id)
                liveApp = app
            }
            let snap = try await link.refreshWorkbenchSnapshot(
                appID: app.id,
                revision: source.revision,
                force: force
            )
            liveSnapshot = snap
        } catch {
            liveError = error.localizedDescription
        }
    }
}

// MARK: - Live Metric / Trend / Rank / Table Native Views

private func formatLiveValue(_ raw: String?, numeric: Double?, percent: Bool) -> String {
    if let n = numeric, n.isFinite {
        let fmt = NumberFormatter()
        fmt.numberStyle = .decimal
        fmt.maximumFractionDigits = percent ? 2 : 2
        fmt.minimumFractionDigits = 0
        let base = fmt.string(from: NSNumber(value: n)) ?? String(n)
        return percent ? "\(base)%" : base
    }
    if let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return percent && !raw.hasSuffix("%") ? "\(raw)%" : raw
    }
    return "—"
}

private struct LiveKpiTile: View {
    let title: String
    let binding: WorkbenchLiveBinding
    let index: Int
    let dataset: WorkbenchLiveDataset?

    private var displayValue: String {
        guard let dataset else { return "—" }
        if binding.kind == "count" {
            return NumberFormatter.localizedString(from: NSNumber(value: dataset.total), number: .decimal)
        }
        let measure = dataset.measures[String(index)]
        return formatLiveValue(measure?.value, numeric: measure?.numericValue, percent: binding.isPercentMetric)
    }

    private var subtitle: String? {
        guard let dataset else { return nil }
        if binding.kind == "count" {
            return dataset.label.isEmpty ? nil : dataset.label
        }
        if let m = dataset.measures[String(index)], m.matched > 1 {
            return "统计 \(m.matched) 条"
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(displayValue)
                .font(.title2.monospacedDigit().bold())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            if let subtitle {
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
        )
    }
}

private struct LiveGoalProgressRow: View {
    let goal: PersonalAppBlock
    let currentValue: Double?

    var body: some View {
        let target = goal.target ?? 0
        let ratio: Double? = {
            guard let cur = currentValue, target > 0 else { return nil }
            return cur / target
        }()
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(goal.label.isEmpty ? "目标" : goal.label)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if let r = ratio {
                    Text(String(format: "%.1f%%", r * 100))
                        .font(.subheadline.monospacedDigit().bold())
                        .foregroundStyle(r >= 1 ? .green : .teal)
                } else {
                    Text("暂无数据")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if !goal.text.isEmpty {
                Text(goal.text).font(.caption).foregroundStyle(.secondary)
            }
            ProgressView(value: max(0, min(1, ratio ?? 0)))
                .tint((ratio ?? 0) >= 1 ? .green : .teal)
            if let cur = currentValue, target > 0 {
                Text("当前 \(CrabChartSpec.formatNumber(cur)) / 目标 \(CrabChartSpec.formatNumber(target))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
    }
}

private struct LiveTrendChartCard: View {
    let points: [(String, Double)]
    let isPercent: Bool

    @State private var selectedIndex: Int?

    /// Check if all labels share the same `YYYY-` prefix (e.g. `2026-01` .. `2026-12`).
    private var sharedYearPrefix: String? {
        guard points.count >= 2 else { return nil }
        let prefixes = Set(points.compactMap { pt -> String? in
            let parts = pt.0.split(separator: "-")
            guard parts.count == 2, parts[0].count == 4, parts[1].count <= 2 else { return nil }
            return String(parts[0])
        })
        return prefixes.count == 1 ? prefixes.first : nil
    }

    private func shortAxisLabel(for index: Int) -> String {
        guard index >= 0, index < points.count else { return "" }
        let raw = points[index].0
        if let yr = sharedYearPrefix, raw.hasPrefix("\(yr)-") {
            let mm = raw.dropFirst(yr.count + 1)
            if let monthNum = Int(mm) {
                return "\(monthNum)月"
            }
            return String(mm)
        }
        // Shorten `YYYY-MM` to `YY/MM` when spanning multiple years
        let parts = raw.split(separator: "-")
        if parts.count == 2, parts[0].count == 4 {
            return "\(parts[0].suffix(2))/\(parts[1])"
        }
        return raw
    }

    private var sampledXIndices: [Int] {
        let n = points.count
        guard n > 0 else { return [] }
        if n <= 6 { return Array(0..<n) }
        // Pick ~5 evenly spaced ticks always including first and last
        let targetTicks = 5
        var picked: [Int] = []
        for i in 0..<targetTicks {
            let idx = Int(round(Double(i) * Double(n - 1) / Double(targetTicks - 1)))
            if picked.last != idx {
                picked.append(idx)
            }
        }
        return picked
    }

    private var highlightedPoint: (index: Int, label: String, value: Double)? {
        if let sel = selectedIndex, sel >= 0, sel < points.count {
            return (sel, points[sel].0, points[sel].1)
        }
        guard let last = points.last else { return nil }
        return (points.count - 1, last.0, last.1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let active = highlightedPoint {
                HStack(alignment: .firstTextBaseline) {
                    let prefix = selectedIndex == nil ? "最新" : "已选"
                    Text("\(prefix)（\(active.label)）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let yr = sharedYearPrefix {
                        Text("· \(yr)年")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    Spacer()
                    Text(formatLiveValue(nil, numeric: active.value, percent: isPercent))
                        .font(.headline.monospacedDigit().bold())
                        .foregroundStyle(.teal)
                }
            }
            Chart {
                ForEach(Array(points.enumerated()), id: \.offset) { idx, pt in
                    AreaMark(
                        x: .value("序号", idx),
                        y: .value("数值", pt.1)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [.teal.opacity(0.28), .teal.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.monotone)

                    LineMark(
                        x: .value("序号", idx),
                        y: .value("数值", pt.1)
                    )
                    .foregroundStyle(.teal)
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 2.2))

                    PointMark(
                        x: .value("序号", idx),
                        y: .value("数值", pt.1)
                    )
                    .foregroundStyle(selectedIndex == idx ? Color.white : Color.teal)
                    .symbolSize(selectedIndex == idx ? 52 : 24)
                }
                if let sel = selectedIndex, sel >= 0, sel < points.count {
                    RuleMark(x: .value("选中", sel))
                        .foregroundStyle(Color.teal.opacity(0.45))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
            }
            .chartXScale(domain: 0 ... max(1, points.count - 1))
            .chartXSelection(value: $selectedIndex)
            .chartYAxis {
                AxisMarks(position: .leading) { _ in
                    AxisGridLine().foregroundStyle(Color.primary.opacity(0.08))
                    AxisValueLabel().font(.caption2)
                }
            }
            .chartXAxis {
                AxisMarks(values: sampledXIndices) { value in
                    if let idx = value.as(Int.self) {
                        AxisValueLabel {
                            Text(shortAxisLabel(for: idx))
                                .font(.caption2)
                        }
                    }
                }
            }
            .frame(height: 210)
            .padding(.trailing, 6)
        }
    }
}

private struct LiveRankListCard: View {
    let items: [(label: String, numeric: Double, formatted: String)]
    let onSelect: (String) -> Void

    var body: some View {
        let maxVal = max(items.map(\.numeric).max() ?? 1, 1e-9)
        VStack(spacing: 10) {
            ForEach(Array(items.prefix(15).enumerated()), id: \.offset) { idx, item in
                Button {
                    onSelect(item.label)
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 8) {
                            Text("\(idx + 1)")
                                .font(.caption2.monospacedDigit().bold())
                                .frame(width: 20, height: 20)
                                .background(idx < 3 ? Color.teal.opacity(0.18) : Color.primary.opacity(0.07), in: Circle())
                                .foregroundStyle(idx < 3 ? .teal : .secondary)
                            Text(item.label)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer(minLength: 6)
                            Text(item.formatted)
                                .font(.subheadline.monospacedDigit().semibold)
                                .foregroundStyle(.primary)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.07))
                                Capsule()
                                    .fill(idx < 3 ? Color.teal : Color.teal.opacity(0.55))
                                    .frame(width: max(4, geo.size.width * CGFloat(max(0, item.numeric) / maxVal)))
                            }
                        }
                        .frame(height: 5)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }
}

private extension Font {
    var semibold: Font { weight(.semibold) }
}

private struct LiveDataTablePreview: View {
    let columns: [String]
    let rows: [[String: String]]
    let total: Int

    var body: some View {
        let visibleCols = Array(columns.prefix(6))
        let visibleRows = Array(rows.prefix(15))
        VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal, showsIndicators: true) {
                Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                    GridRow {
                        ForEach(visibleCols, id: \.self) { col in
                            Text(col)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(Color.primary.opacity(0.05))
                        }
                    }
                    Divider().gridCellUnsizedAxes(.horizontal)
                    ForEach(Array(visibleRows.enumerated()), id: \.offset) { idx, row in
                        GridRow {
                            ForEach(visibleCols, id: \.self) { col in
                                Text(row[col] ?? "—")
                                    .font(.caption)
                                    .lineLimit(1)
                                    .frame(maxWidth: 160, alignment: .leading)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                            }
                        }
                        if idx < visibleRows.count - 1 {
                            Divider().opacity(0.5).gridCellUnsizedAxes(.horizontal)
                        }
                    }
                }
            }
            if total > visibleRows.count {
                Text("已展示前 \(visibleRows.count) 条，共 \(total) 条记录")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Quick Row Editor Sheet

private struct PersonalAppRowEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let link: DesktopLink
    let doc: DesktopPersonalAppDocument
    let table: PersonalAppTable
    let existing: PersonalAppRow?
    let onSaved: (DesktopPersonalAppDocument) -> Void

    @State private var values: [String: String]
    @State private var archived: Bool
    @State private var saving = false
    @State private var error: String?

    init(
        link: DesktopLink,
        doc: DesktopPersonalAppDocument,
        table: PersonalAppTable,
        existing: PersonalAppRow?,
        onSaved: @escaping (DesktopPersonalAppDocument) -> Void
    ) {
        self.link = link
        self.doc = doc
        self.table = table
        self.existing = existing
        self.onSaved = onSaved
        var initial: [String: String] = [:]
        for f in table.fields {
            initial[f.id] = existing?.values[f.id] ?? ""
        }
        _values = State(initialValue: initial)
        _archived = State(initialValue: existing?.archived ?? false)
    }

    private var canSave: Bool {
        for f in table.fields where f.required {
            if (values[f.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return false
            }
        }
        return true
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(table.label) {
                    ForEach(table.fields) { field in
                        fieldRow(field)
                    }
                }
                if existing != nil {
                    Section {
                        Toggle("归档此记录", isOn: $archived)
                    }
                }
                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
            }
            .navigationTitle(existing == nil ? "新增记录" : "编辑记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "保存中…" : "保存") {
                        _Concurrency.Task { await save() }
                    }
                    .disabled(saving || !canSave)
                }
            }
        }
    }

    @ViewBuilder
    private func fieldRow(_ field: PersonalAppField) -> some View {
        let binding = Binding<String>(
            get: { values[field.id] ?? "" },
            set: { values[field.id] = $0 }
        )
        let title = field.required ? "\(field.label) *" : field.label
        switch field.type {
        case "note":
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                TextField("填写\(field.label)…", text: binding, axis: .vertical)
                    .lineLimit(3...8)
            }
        case "number":
            HStack {
                Text(title)
                Spacer()
                TextField("数字", text: binding)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
            }
        case "date":
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(title)
                    Spacer()
                    TextField("YYYY-MM-DD", text: binding)
                        .keyboardType(.numbersAndPunctuation)
                        .multilineTextAlignment(.trailing)
                }
                Button("填今天 (\(Self.todayISO()))") {
                    values[field.id] = Self.todayISO()
                }
                .font(.caption2)
                .foregroundStyle(.teal)
            }
        default:
            HStack {
                Text(title)
                Spacer()
                TextField("填写\(field.label)", text: binding)
                    .multilineTextAlignment(.trailing)
            }
        }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        error = nil
        var cleaned: [String: String] = [:]
        for f in table.fields {
            cleaned[f.id] = (values[f.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        do {
            let updated = try await link.savePersonalAppRow(
                appID: doc.id,
                revision: doc.revision,
                dataRevision: doc.dataRevision,
                table: table.id,
                rowID: existing?.id ?? "",
                values: cleaned,
                archived: archived
            )
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            onSaved(updated)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private static func todayISO() -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        return fmt.string(from: .now)
    }
}

// MARK: - Controlled Action Preview & Confirmation Sheet

private struct PersonalAppActionConfirmSheet: View {
    @Environment(\.dismiss) private var dismiss
    let link: DesktopLink
    let doc: DesktopPersonalAppDocument
    let table: PersonalAppTable
    let row: PersonalAppRow
    let action: PersonalAppAction
    let onCompleted: (String) -> Void

    @State private var dateOverride = ""
    @State private var preview: PersonalActionPreview?
    @State private var loading = true
    @State private var deciding = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if action.kind == "calendar" || action.kind == "task" {
                    Section("日期（可选覆盖）") {
                        HStack {
                            TextField("YYYY-MM-DD", text: $dateOverride)
                                .keyboardType(.numbersAndPunctuation)
                            Button("刷新预览") {
                                _Concurrency.Task { await loadPreview() }
                            }
                            .font(.caption.weight(.semibold))
                            .disabled(loading)
                        }
                    }
                }

                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }

                if loading {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("正在生成受控动作预览…")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if let preview {
                    Section("作用范围与确认内容") {
                        LabeledContent("动作类型", value: action.kindDisplayName)
                        LabeledContent("标题", value: preview.title)
                        if !preview.date.isEmpty {
                            LabeledContent("日期", value: preview.date)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("作用范围")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(preview.scope)
                                .font(.footnote)
                                .foregroundStyle(.teal)
                        }
                        if !preview.body.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("执行正文")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(preview.body)
                                    .font(.footnote)
                                    .textSelection(.enabled)
                            }
                        }
                    }

                    Section {
                        Button {
                            _Concurrency.Task { await decide(approve: true) }
                        } label: {
                            HStack {
                                if deciding { ProgressView().controlSize(.small) }
                                else { Image(systemName: "checkmark.shield.fill") }
                                Text(deciding ? "执行中…" : "确认执行「\(action.label)」")
                            }
                            .frame(maxWidth: .infinity, alignment: .center)
                        }
                        .disabled(deciding)
                        .foregroundStyle(.teal)

                        Button(role: .destructive) {
                            _Concurrency.Task { await decide(approve: false) }
                        } label: {
                            Text("拒绝此次动作")
                                .frame(maxWidth: .infinity, alignment: .center)
                        }
                        .disabled(deciding)
                    }
                }
            }
            .navigationTitle("确认受控动作")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }.disabled(deciding)
                }
            }
            .task {
                if !action.dateField.isEmpty {
                    dateOverride = row.values[action.dateField] ?? ""
                }
                await loadPreview()
            }
        }
    }

    private func loadPreview() async {
        loading = true
        defer { loading = false }
        error = nil
        do {
            preview = try await link.previewPersonalAppAction(
                appID: doc.id,
                revision: doc.revision,
                dataRevision: doc.dataRevision,
                actionID: action.id,
                rowID: row.id,
                date: dateOverride.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func decide(approve: Bool) async {
        guard let preview else { return }
        deciding = true
        defer { deciding = false }
        error = nil
        do {
            let receipt = try await link.decidePersonalAppAction(token: preview.token, approve: approve)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            let msg = approve
                ? "已执行「\(action.label)」（状态：\(receipt.status)）"
                : "已拒绝「\(action.label)」"
            onCompleted(msg)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Action Execution History Sheet

private struct PersonalAppActionHistorySheet: View {
    @Environment(\.dismiss) private var dismiss
    let link: DesktopLink
    let appID: String
    let appTitle: String
    let actions: [PersonalAppAction]

    @State private var receipts: [PersonalActionReceipt] = []
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
                if loading && receipts.isEmpty {
                    Section {
                        ProgressView("正在加载执行记录…")
                    }
                } else if receipts.isEmpty {
                    Section {
                        ContentUnavailableView(
                            "暂无动作记录",
                            systemImage: "clock.arrow.circlepath",
                            description: Text("在记录行触发并确认受控动作后，回执会显示在这里。")
                        )
                    }
                } else {
                    Section("\(appTitle) · 最近 \(receipts.count) 条") {
                        ForEach(receipts) { r in
                            let label = actions.first(where: { $0.id == r.actionId })?.label ?? r.actionId
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(label).font(.subheadline.weight(.medium))
                                    Text(r.at.prefix(19).replacingOccurrences(of: "T", with: " "))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(statusLabel(r.status))
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(statusColor(r.status).opacity(0.15), in: Capsule())
                                    .foregroundStyle(statusColor(r.status))
                            }
                        }
                    }
                }
            }
            .navigationTitle("受控动作历史")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task { await load() }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            receipts = try await link.fetchPersonalAppActionHistory(appID: appID)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func statusLabel(_ status: String) -> String {
        switch status {
        case "done": return "已完成"
        case "rejected": return "已拒绝"
        case "unknown": return "结果待核实"
        default: return status
        }
    }

    private func statusColor(_ status: String) -> Color {
        switch status {
        case "done": return .green
        case "rejected": return .secondary
        default: return .orange
        }
    }
}
