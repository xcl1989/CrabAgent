import AgentCore
import SwiftUI
import WorkStore

/// Settings → 用量统计: combines local on-device token accounting with
/// unified Mac provider Quotas (remaining-first Form A) and Monetary Balances.
struct UsageStatsView: View {
    @Environment(AppModel.self) private var model
    let initialTab: Tab

    @State private var activeTab: Tab
    @State private var records: [UsageRecord] = []
    @State private var loadedLocal = false
    @State private var range: RangeOption = .thirtyDays

    @State private var desktopQuotas: [DesktopProviderQuota] = []
    @State private var desktopQuotaErrors: [DesktopQuotaError] = []
    @State private var loadingDesktop = false
    @State private var loadedDesktop = false
    @State private var desktopError: String?

    enum Tab: String, CaseIterable, Identifiable {
        case desktop = "桌面额度与余额"
        case local = "本机用量"
        var id: Self { self }
    }

    init(initialTab: Tab = .local) {
        self.initialTab = initialTab
        _activeTab = State(initialValue: initialTab)
    }

    private var link: DesktopLink { model.desktops.activeLink ?? model.desktop }
    private var hasDesktop: Bool { (model.desktops.hasDesktop || model.desktop.isPaired) && link.config != nil }
    private var quotaItems: [DesktopProviderQuota] { desktopQuotas.filter(\.isQuota) }
    private var balanceItems: [DesktopProviderQuota] { desktopQuotas.filter(\.isBalance) }

    private enum RangeOption: String, CaseIterable, Identifiable {
        case sevenDays = "近 7 天"
        case thirtyDays = "近 30 天"
        case all = "全部"
        var id: Self { self }
        var days: Int? {
            switch self {
            case .sevenDays: return 7
            case .thirtyDays: return 30
            case .all: return nil
            }
        }
    }

    private var filteredRecords: [UsageRecord] {
        guard let days = range.days,
              let cutoffDate = Calendar.current.date(byAdding: .day, value: -days, to: .now) else {
            return records
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let cutoffKey = formatter.string(from: cutoffDate)
        return records.filter { $0.dateKey >= cutoffKey }
    }

    private var totalInput: Int { filteredRecords.reduce(0) { $0 + $1.inputTokens } }
    private var totalOutput: Int { filteredRecords.reduce(0) { $0 + $1.outputTokens } }
    private var totalReasoning: Int { filteredRecords.reduce(0) { $0 + $1.reasoningTokens } }
    private var totalRequests: Int { filteredRecords.reduce(0) { $0 + $1.requestCount } }

    var body: some View {
        List {
            if hasDesktop {
                Section {
                    Picker("视图", selection: $activeTab) {
                        ForEach(Tab.allCases) { tab in
                            Text(tab.rawValue).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    .listRowBackground(Color.clear)
                }
            }

            if hasDesktop && activeTab == .desktop {
                desktopQuotasContent
            } else {
                localUsageContent
            }
        }
        .navigationTitle(hasDesktop && activeTab == .desktop ? "桌面额度与余额" : "用量统计")
        .toolbar {
            if hasDesktop && activeTab == .desktop {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        _Concurrency.Task { await loadDesktopQuotas() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(loadingDesktop)
                    .accessibilityLabel("刷新桌面额度与余额")
                }
            }
        }
        .task {
            records = await model.usageSummary()
            loadedLocal = true
            if hasDesktop && activeTab == .desktop && !loadedDesktop {
                await loadDesktopQuotas()
            }
        }
        .onChange(of: activeTab) { _, tab in
            if tab == .desktop && hasDesktop && !loadedDesktop && !loadingDesktop {
                _Concurrency.Task { await loadDesktopQuotas() }
            }
        }
        .refreshable {
            if hasDesktop && activeTab == .desktop {
                await loadDesktopQuotas()
            } else {
                records = await model.usageSummary()
                loadedLocal = true
            }
        }
    }

    // MARK: - Mac Quotas & Balances (Separated)

    @ViewBuilder
    private var desktopQuotasContent: some View {
        if loadingDesktop && !loadedDesktop {
            Section {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("正在从桌面端查询各供应商额度与余额…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        } else if let desktopError, desktopQuotas.isEmpty {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label(desktopError, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                    Button("重试") {
                        _Concurrency.Task { await loadDesktopQuotas() }
                    }
                    .font(.caption.weight(.semibold))
                }
            }
        } else {
            if !quotaItems.isEmpty {
                Section("周期额度（剩余优先）") {
                    ForEach(quotaItems) { item in
                        DesktopQuotaCardRow(item: item)
                    }
                }
            }

            if !balanceItems.isEmpty {
                Section("账户余额") {
                    ForEach(balanceItems) { item in
                        DesktopBalanceCardRow(item: item)
                    }
                }
            }

            if quotaItems.isEmpty && balanceItems.isEmpty && loadedDesktop {
                Section {
                    ContentUnavailableView(
                        "暂无可查额度或余额",
                        systemImage: "gauge.with.dots.needle.bottom.50percent",
                        description: Text("在桌面端启用 ChatGPT、OpenCode Go、智谱 Coding Plan、DeepSeek 或 Antigravity 后，下拉即可在此查看实时额度与余额。")
                    )
                }
            }

            if !desktopQuotaErrors.isEmpty {
                Section("部分供应商查询失败") {
                    ForEach(desktopQuotaErrors) { err in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(err.displayName)
                                .font(.caption.weight(.semibold))
                            Text(err.error)
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                    }
                }
            }
        }
    }

    private func loadDesktopQuotas() async {
        guard hasDesktop else { return }
        loadingDesktop = true
        desktopError = nil
        defer {
            loadingDesktop = false
            loadedDesktop = true
        }
        do {
            let res = try await link.fetchProviderQuotas(includeACP: true)
            desktopQuotas = res.items
            desktopQuotaErrors = res.errors
        } catch let e as DesktopLinkError {
            if case .http(404, _) = e {
                desktopError = "桌面端版本较旧，尚未支持统一额度查询接口，请重启或更新桌面端服务。"
            } else {
                desktopError = e.message
            }
        } catch {
            desktopError = error.localizedDescription
        }
    }

    // MARK: - Local Usage

    @ViewBuilder
    private var localUsageContent: some View {
        Section {
            Picker("时间范围", selection: $range) {
                ForEach(RangeOption.allCases) { opt in
                    Text(opt.rawValue).tag(opt)
                }
            }
            .pickerStyle(.segmented)
            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
            .listRowBackground(Color.clear)
        }

        Section("本机累计（\(range.rawValue)）") {
            LabeledContent("总消耗", value: formatTokens(totalInput + totalOutput))
            LabeledContent("输入 / 输出", value: "\(formatTokens(totalInput)) / \(formatTokens(totalOutput))")
            if totalReasoning > 0 {
                LabeledContent("思考 Token", value: formatTokens(totalReasoning))
            }
            LabeledContent("请求次数", value: "\(totalRequests)")
        }

        if !loadedLocal {
            Section {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在加载用量记录…").font(.footnote).foregroundStyle(.secondary)
                }
            }
        } else if filteredRecords.isEmpty {
            Section {
                Text(records.isEmpty
                    ? "还没有记录到 Token 用量。使用支持回报 usage 的模型聊天后会在这里按天汇总。"
                    : "所选时间范围内暂无记录。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } else {
            Section("按天明细") {
                ForEach(filteredRecords) { rec in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(rec.modelID).font(.subheadline.weight(.semibold))
                            if !rec.providerType.isEmpty {
                                Text(rec.providerType)
                                    .font(.caption2)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(Color.secondary.opacity(0.14), in: Capsule())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(rec.dateKey).font(.caption).foregroundStyle(.secondary)
                        }
                        HStack(spacing: 10) {
                            Text("总计 \(formatTokens(rec.totalTokens))").foregroundStyle(.teal)
                            Text("入 \(formatTokens(rec.inputTokens)) · 出 \(formatTokens(rec.outputTokens))").foregroundStyle(.secondary)
                            if rec.reasoningTokens > 0 {
                                Text("思考 \(formatTokens(rec.reasoningTokens))").foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(rec.requestCount) 次").foregroundStyle(.tertiary)
                        }
                        .font(.caption)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private func formatTokens(_ n: Int) -> String {
        if n >= 1_000_000 { return String(format: "%.2fM", Double(n) / 1_000_000) }
        if n >= 1_000 { return String(format: "%.1fK", Double(n) / 1_000) }
        return "\(n)"
    }
}

// MARK: - Form A: Remaining-First Compact Quota Card

private struct DesktopQuotaCardRow: View {
    let item: DesktopProviderQuota

    private var statusColor: Color {
        switch item.status {
        case "ok": return .green
        case "warning": return .orange
        default: return .red
        }
    }

    private var groupedWindows: [(group: String, items: [DesktopQuotaWindow])] {
        let hasGroup = item.windows.contains { !$0.group.isEmpty }
        guard hasGroup else { return [("", item.windows)] }
        var order: [String] = []
        var map: [String: [DesktopQuotaWindow]] = [:]
        for w in item.windows {
            if map[w.group] == nil { order.append(w.group) }
            map[w.group, default: []].append(w)
        }
        return order.map { ($0, map[$0] ?? []) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Circle().fill(statusColor).frame(width: 8, height: 8)
                Text(item.displayName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if !item.account.isEmpty {
                    Text(item.account)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if !item.plan.isEmpty {
                    Text(item.plan)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Color.teal.opacity(0.14), in: Capsule())
                        .foregroundStyle(.teal)
                }
            }

            if let error = item.error, !error.isEmpty {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if item.windows.isEmpty {
                Text("暂无周期窗口数据")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(groupedWindows.enumerated()), id: \.offset) { gIdx, section in
                    VStack(alignment: .leading, spacing: 8) {
                        if gIdx > 0 { Divider() }
                        if !section.group.isEmpty {
                            Text(section.group)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        ForEach(section.items) { win in
                            DesktopQuotaWindowRow(window: win)
                        }
                    }
                }
            }

            if let credits = item.credits {
                Divider()
                HStack {
                    Text("额外 Credits")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(credits.unlimited ? "无限" : (credits.hasCredits ? "余额 \(credits.balance)" : "无"))
                        .font(.caption2.weight(.medium).monospacedDigit())
                        .foregroundStyle(.primary)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

private struct DesktopQuotaWindowRow: View {
    let window: DesktopQuotaWindow

    private var remaining: Double { max(0, min(100, window.remainingPercent)) }

    private var barColor: Color {
        if remaining <= 15 { return .red }
        if remaining <= 30 { return .orange }
        return .teal
    }

    private var leftNote: String {
        if let rem = window.remainingValue, let lim = window.limitValue {
            let suffix = window.unit.isEmpty ? "" : " \(window.unit)"
            return "剩余 \(rem) / \(lim)\(suffix)"
        }
        return String(format: "已用 %.1f%%", max(0, min(100, window.usedPercent)))
    }

    var body: some View {
        let countdown = window.formattedResetCountdown()
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(window.label)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "剩余 %.1f%%", remaining))
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(remaining <= 30 ? barColor : .primary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(uiColor: .tertiarySystemFill))
                    Capsule()
                        .fill(barColor)
                        .frame(width: geo.size.width * CGFloat(remaining / 100.0))
                }
            }
            .frame(height: 6)
            HStack {
                Text(leftNote)
                Spacer()
                if !countdown.isEmpty {
                    Text(countdown)
                }
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.tertiary)
        }
    }
}

// MARK: - Monetary Balance Card (DeepSeek etc.)

private struct DesktopBalanceCardRow: View {
    let item: DesktopProviderQuota

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(item.status == "ok" ? Color.green : Color.red)
                    .frame(width: 8, height: 8)
                Text(item.displayName)
                    .font(.subheadline.weight(.semibold))
                Text("· \(item.statusLabel)")
                    .font(.caption)
                    .foregroundStyle(item.status == "ok" ? Color.secondary : Color.red)
                Spacer()
                Text(item.plan.isEmpty ? "按量计费" : item.plan)
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                    .foregroundStyle(.secondary)
            }

            if item.balances.isEmpty {
                Text("暂无余额明细")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(item.balances.enumerated()), id: \.offset) { idx, b in
                    if idx > 0 { Divider() }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("\(b.currencySymbol)\(b.total)")
                                .font(.title3.weight(.bold).monospacedDigit())
                                .foregroundStyle(.primary)
                            Spacer()
                            Text(b.currencyName)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Text("充值 \(b.currencySymbol)\(b.toppedUp) · 赠送 \(b.currencySymbol)\(b.granted)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}
