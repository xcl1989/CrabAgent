import AgentCore
import SwiftUI
import WorkStore

/// Settings → 用量统计: displays locally accumulated token usage by day and
/// model (upgrade design Phase 1.5). Zero network calls; purely local accounting.
struct UsageStatsView: View {
    @Environment(AppModel.self) private var model
    @State private var records: [UsageRecord] = []

    private var totalInput: Int { records.reduce(0) { $0 + $1.inputTokens } }
    private var totalOutput: Int { records.reduce(0) { $0 + $1.outputTokens } }
    private var totalRequests: Int { records.reduce(0) { $0 + $1.requestCount } }

    var body: some View {
        List {
            Section("本机累计") {
                LabeledContent("总消耗", value: formatTokens(totalInput + totalOutput))
                LabeledContent("输入 / 输出", value: "\(formatTokens(totalInput)) / \(formatTokens(totalOutput))")
                LabeledContent("请求次数", value: "\(totalRequests)")
            }

            if records.isEmpty {
                Section {
                    Text("还没有记录到 Token 用量。使用支持回报 usage 的模型聊天后会在这里按天汇总。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                Section("按天明细") {
                    ForEach(records) { rec in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(rec.modelID).font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(rec.dateKey).font(.caption).foregroundStyle(.secondary)
                            }
                            HStack(spacing: 12) {
                                Text("总计 \(formatTokens(rec.totalTokens))").foregroundStyle(.teal)
                                Text("入 \(formatTokens(rec.inputTokens)) · 出 \(formatTokens(rec.outputTokens))").foregroundStyle(.secondary)
                                if rec.reasoningTokens > 0 {
                                    Text("思考 \(formatTokens(rec.reasoningTokens))").foregroundStyle(.secondary)
                                }
                            }
                            .font(.caption)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .navigationTitle("用量统计")
        .task { records = await model.usageSummary() }
        .refreshable { records = await model.usageSummary() }
    }

    private func formatTokens(_ n: Int) -> String {
        if n >= 1_000_000 { return String(format: "%.2fM", Double(n) / 1_000_000) }
        if n >= 1_000 { return String(format: "%.1fK", Double(n) / 1_000) }
        return "\(n)"
    }
}
