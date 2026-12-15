import AgentCore
import SwiftUI
import WorkStore

/// Settings → 用量统计: displays locally accumulated token usage by day and
/// model (upgrade design Phase 1.5). Zero network calls; purely local accounting.
struct UsageStatsView: View {
    @Environment(AppModel.self) private var model
    @State private var records: [UsageRecord] = []
    @State private var loaded = false
    @State private var range: RangeOption = .thirtyDays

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

            if !loaded {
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
        .navigationTitle("用量统计")
        .task {
            records = await model.usageSummary()
            loaded = true
        }
        .refreshable {
            records = await model.usageSummary()
            loaded = true
        }
    }

    private func formatTokens(_ n: Int) -> String {
        if n >= 1_000_000 { return String(format: "%.2fM", Double(n) / 1_000_000) }
        if n >= 1_000 { return String(format: "%.1fK", Double(n) / 1_000) }
        return "\(n)"
    }
}
