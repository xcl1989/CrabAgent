import AgentCore
import SwiftUI

/// Sheet shown when a reminder is opened. Top: facts from the device
/// (always available). Bottom: 1–3 suggestions from the assistant, with a
/// clear state when no model is configured.
struct BriefingCard: View {
    @Environment(AppModel.self) private var model
    @Environment(BriefingStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let onOpenConversation: (String) -> Void
    let onCreateReminder: (ReminderDraft) -> Void
    let onDraft: (String) -> Void
    var onOpenSettings: (() -> Void)? = nil

    private var isBasicCalendarOnly: Bool {
        if let item = store.opened?.local.item, item.kind == .event, !item.hasDetail {
            return true
        }
        return false
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let opened = store.opened { localSection(opened.local) }
                    assistantSection
                }
                .padding(20)
            }
            .navigationTitle("简报")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
            .onChange(of: store.pendingReminder?.title) { _, _ in
                if let draft = store.consumeReminder() { onCreateReminder(draft) }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func localSection(_ local: Briefing.LocalBrief) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            let kindIcon = local.item.kind == .event ? "calendar.badge.clock" : (local.item.kind == .reminder ? "bell.badge" : "flag")
            Label(local.item.kind == .event ? "日程" : local.item.kind == .reminder ? "提醒" : "事项", systemImage: kindIcon)
                .font(.caption.weight(.semibold)).foregroundStyle(.teal)
            Text(local.item.title).font(.title2.bold())
            Text(local.whenLine).font(.subheadline).foregroundStyle(.secondary)
            if let whereLine = local.whereLine, !whereLine.isEmpty {
                Label(whereLine, systemImage: "mappin.and.ellipse").font(.subheadline).foregroundStyle(.secondary)
            }
            if !local.relatedFollowUps.isEmpty {
                Divider()
                Text("近期跟进").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(local.relatedFollowUps, id: \.conversationID) { f in
                    Button { onOpenConversation(f.conversationID) } label: {
                        HStack {
                            Image(systemName: "flag").foregroundStyle(.orange)
                            Text(f.title).foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(model.isRunning)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
    }

    private var assistantSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("助手的建议").font(.headline)
                Text("会把这件事的标题和时间发给模型").font(.caption2).foregroundStyle(.tertiary)
            }
            switch store.phase {
            case .idle, .generating:
                HStack(spacing: 10) { ProgressView(); Text("正在结合你的跟进和记忆…").font(.subheadline).foregroundStyle(.secondary) }
            case .noProvider:
                if isBasicCalendarOnly {
                    Text("当前日历为「仅忙碌时段」模式，开启「本机显示详情」后助手才能结合日程标题给出准备建议。")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Text("连接模型后，助手会基于这件事和它记住的事给出建议。")
                        .font(.subheadline).foregroundStyle(.secondary)
                    if let onOpenSettings {
                        Button("去配置模型") {
                            dismiss()
                            onOpenSettings()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
                Text("上面的信息都来自本机，不需要模型。").font(.caption2).foregroundStyle(.tertiary)
            case .failed(let reason):
                Text(reason.isEmpty ? "这次没生成出来。" : "生成失败：\(reason)")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button("重试") { store.retry() }.buttonStyle(.bordered)
            case .ready:
                ForEach(store.suggestions) { s in suggestionRow(s) }
                Text("建议由 AI 生成，可能不准确。").font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }

    private func suggestionRow(_ s: Briefing.Suggestion) -> some View {
        let verdict = store.feedback[s.id]
        return HStack(alignment: .top, spacing: 12) {
            Text("•").font(.body.weight(.bold)).foregroundStyle(.teal)
            VStack(alignment: .leading, spacing: 8) {
                Text(s.text).font(.subheadline)
                HStack(spacing: 10) {
                    actionButton(for: s)
                    Spacer(minLength: 4)
                    Button { store.mark(s.id, .helpful) } label: {
                        Image(systemName: verdict == .helpful ? "hand.thumbsup.fill" : "hand.thumbsup")
                            .frame(minWidth: 28, minHeight: 28)
                    }
                    .tint(verdict == .helpful ? .teal : .secondary)
                    .accessibilityLabel("有用")

                    Button { store.mark(s.id, .notHelpful) } label: {
                        Image(systemName: verdict == .notHelpful ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                            .frame(minWidth: 28, minHeight: 28)
                    }
                    .tint(verdict == .notHelpful ? .orange : .secondary)
                    .accessibilityLabel("没用")
                }.font(.caption).buttonStyle(.bordered).controlSize(.small)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder
    private func actionButton(for s: Briefing.Suggestion) -> some View {
        switch s.action {
        case .openConversation(let id):
            Button("打开对话") { onOpenConversation(id) }
                .disabled(model.isRunning)
        case .createReminder(let title, let due):
            if let draft = ReminderDraft(title: title, due: due) {
                Button("加提醒") { onCreateReminder(draft) }
            }
        case .draft(let text):
            Button("带入草稿") { onDraft(text) }
        case nil:
            EmptyView()
        }
    }
}
