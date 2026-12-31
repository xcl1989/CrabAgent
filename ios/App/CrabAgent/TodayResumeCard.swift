import AgentCore
import SwiftUI

/// Cross-device "接着做" (Resume) card on the Today tab (aligned with
/// `docs/product-evolution-roadmap.md` R1): surfaces concrete, source-attributed
/// desktop work that needs a decision or continuation, with honest offline
/// verification timestamps and explicit dismiss ("稍后" / "不再跟进") controls.
struct TodayResumeCard: View {
    @Environment(AppModel.self) private var model
    let onOpenDesktop: () -> Void
    let onOpenTask: (DesktopLinkInbox.Pending) -> Void

    @State private var snoozedKeys: Set<String> = []
    @AppStorage("com.crabagent.ios.dismissedResumeKeys") private var dismissedKeysRaw = ""

    private struct ResumeItem: Identifiable {
        enum Kind { case approval, interruptedTask, activeTask }
        let id: String
        let kind: Kind
        let desktopName: String
        let desktopHost: String?
        let title: String
        let evidence: String
        let nextActionLabel: String
        let verifiedAt: Date?
        let isOffline: Bool
        let navTarget: DesktopLinkInbox.Pending
    }

    private var dismissedKeys: Set<String> {
        Set(dismissedKeysRaw.split(separator: ",").map(String.init))
    }

    private var items: [ResumeItem] {
        var result: [ResumeItem] = []
        let links: [(name: String, link: DesktopLink)]
        if model.desktops.hasDesktop {
            links = model.desktops.desktops.map { ($0.shortDisplayName, model.desktops.link(for: $0)) }
        } else if model.desktop.isPaired {
            links = [(model.desktop.config?.serverURL.host ?? "桌面端", model.desktop)]
        } else {
            return []
        }

        for (name, link) in links {
            let host = link.config?.serverURL.host
            let isOffline: Bool = {
                if case .reachable = link.reachability { return false }
                return true
            }()
            let verifiedAt = link.lastRefreshedAt ?? link.lastProbedAt

            // 1. Highest priority: pending decisions / approvals waiting on the user.
            for req in link.requests {
                let key = "req:\(req.requestKey)"
                if snoozedKeys.contains(key) || dismissedKeys.contains(key) { continue }
                let rawSummary = req.description ?? req.argsSummary ?? req.question ?? ""
                let subtitle = rawSummary.isEmpty ? "桌面 Agent 正在等你确认后继续执行" : rawSummary
                result.append(ResumeItem(
                    id: key,
                    kind: .approval,
                    desktopName: name,
                    desktopHost: host,
                    title: req.title.isEmpty ? "等待你的决定" : req.title,
                    evidence: subtitle,
                    nextActionLabel: "去处理",
                    verifiedAt: verifiedAt,
                    isOffline: isOffline,
                    navTarget: DesktopLinkInbox.Pending(
                        requestKey: req.requestKey,
                        taskID: req.taskID,
                        sessionID: req.sessionID,
                        desktopHost: host,
                        token: Int(Date().timeIntervalSinceReferenceDate * 1000)
                    )
                ))
            }

            // 2. Tasks waiting on user or interrupted (partial / failed) that can be resumed.
            for task in link.tasks where ["waiting_user", "partial", "failed", "in_progress"].contains(task.status) {
                let key = "task:\(task.id):\(task.status)"
                if snoozedKeys.contains(key) || dismissedKeys.contains(key) { continue }
                let isInterrupted = task.status == "partial" || task.status == "failed" || task.status == "waiting_user"
                let evidence: String
                if let warn = task.warningSummary, !warn.isEmpty {
                    evidence = warn
                } else if let sum = task.resultSummary, !sum.isEmpty {
                    evidence = sum
                } else {
                    evidence = isInterrupted ? "停留在「\(task.label)」，可继续或重试" : "桌面正在执行中"
                }
                result.append(ResumeItem(
                    id: key,
                    kind: isInterrupted ? .interruptedTask : .activeTask,
                    desktopName: name,
                    desktopHost: host,
                    title: task.title,
                    evidence: evidence,
                    nextActionLabel: isInterrupted ? "接着做" : "看进度",
                    verifiedAt: verifiedAt,
                    isOffline: isOffline,
                    navTarget: DesktopLinkInbox.Pending(
                        requestKey: nil,
                        taskID: task.id,
                        sessionID: task.sourceSession,
                        desktopHost: host,
                        token: Int(Date().timeIntervalSinceReferenceDate * 1000)
                    )
                ))
            }
        }
        return Array(result.prefix(3))
    }

    var body: some View {
        let visible = items
        if !visible.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("接着做 · 桌面动态", systemImage: "arrow.triangle.turn.up.right.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.teal)
                    Spacer()
                    Button("全部桌面", action: onOpenDesktop)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }

                VStack(spacing: 0) {
                    ForEach(Array(visible.enumerated()), id: \.element.id) { idx, item in
                        if idx > 0 { Divider().padding(.leading, 36) }
                        resumeRow(item)
                    }
                }
                .themeCard(inset: 0)
                .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            }
        }
    }

    private func resumeRow(_ item: ResumeItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: icon(for: item.kind))
                    .font(.body)
                    .foregroundStyle(color(for: item.kind))
                    .frame(width: 22)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(item.desktopName)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.07), in: Capsule())
                        if item.isOffline {
                            if let ts = item.verifiedAt {
                                HStack(spacing: 2) {
                                    Text("离线 · 核实于")
                                    Text(ts, style: .relative)
                                    Text("前")
                                }
                                .font(.caption2)
                                .foregroundStyle(.orange)
                            } else {
                                Text("当前离线")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }
                        } else if let ts = item.verifiedAt {
                            HStack(spacing: 2) {
                                Text("核实于")
                                Text(ts, style: .relative)
                                Text("前")
                            }
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                        }
                    }
                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                    Text(item.evidence)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
            }

            HStack(spacing: 8) {
                Button {
                    onOpenTask(item.navTarget)
                } label: {
                    Text(item.nextActionLabel)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(color(for: item.kind).opacity(0.15), in: Capsule())
                        .foregroundStyle(color(for: item.kind))
                }
                .buttonStyle(.plain)

                Button("稍后") {
                    withAnimation { _ = snoozedKeys.insert(item.id) }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)

                Button("不再跟进") {
                    withAnimation { dismissPermanently(item.id) }
                }
                .font(.caption)
                .foregroundStyle(.tertiary)
                .buttonStyle(.plain)

                Spacer()
            }
            .padding(.leading, 32)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private func dismissPermanently(_ key: String) {
        var set = dismissedKeys
        set.insert(key)
        dismissedKeysRaw = Array(set).suffix(80).joined(separator: ",")
    }

    private func icon(for kind: ResumeItem.Kind) -> String {
        switch kind {
        case .approval: return "hand.raised.fill"
        case .interruptedTask: return "exclamationmark.arrow.circlepath"
        case .activeTask: return "bolt.circle.fill"
        }
    }

    private func color(for kind: ResumeItem.Kind) -> Color {
        switch kind {
        case .approval: return .orange
        case .interruptedTask: return .teal
        case .activeTask: return .blue
        }
    }
}
